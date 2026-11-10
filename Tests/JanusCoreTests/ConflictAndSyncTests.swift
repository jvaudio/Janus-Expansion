import Foundation
import Testing
@testable import JanusCore

@Suite("Conflicts and sync")
struct ConflictAndSyncTests {
    @Test("disabling a duplicate removes its health conflict and leaves the other trigger usable")
    func disablingDuplicateResolvesHealth() throws {
        let trigger = SnippetTrigger(kind: .exact, value: ":tsk")
        let active = Snippet(title: "Task", triggers: [trigger], markdown: "- [ ] $|$")
        let duplicate = Snippet(title: "Duplicate", triggers: [trigger], markdown: "duplicate")
        var library = JanusLibrary(snippets: [active, duplicate])
        #expect(ConflictDetector.report(for: library).triggerConflicts.count == 1)
        #expect(ConflictResolutionService.disableSnippet(snippetID: duplicate.id, in: &library))
        #expect(ConflictDetector.report(for: library).triggerConflicts.isEmpty)
        #expect(!LibraryHealthService.issues(for: library).contains { $0.kind == .conflict })
        let match = try #require(CompiledSnippetMatcher(library: library).match(buffer: ":tsk", focusedApplication: nil))
        #expect(match.snippet.id == active.id)
        // Disabled state and resolved warnings survive saving and reopening the library.
        let reopened = try JSONDecoder().decode(JanusLibrary.self, from: JSONEncoder().encode(library))
        #expect(ConflictDetector.report(for: reopened).triggerConflicts.isEmpty)
    }

    @Test("Obsidian task requires explicit trust and preserves the checklist space and cursor")
    func obsidianTaskTrustAndRendering() throws {
        var task = Snippet(
            title: "Obsidian Task",
            triggers: [SnippetTrigger(kind: .exact, value: ":tsk")],
            appScopes: [AppScopeRule(bundleIdentifier: "md.obsidian")],
            markdown: "- [ ] $|$",
            insertionMode: .markdown,
            trust: .packageReviewRequired
        )
        let obsidian = FocusedApplication(bundleIdentifier: "md.obsidian", processName: "Obsidian")
        #expect(CompiledSnippetMatcher(snippets: [task], defaultPrefix: ":").match(buffer: ":tsk", focusedApplication: obsidian) == nil)
        task.trust = .trusted
        let matcher = CompiledSnippetMatcher(snippets: [task], defaultPrefix: ":")
        let match = try #require(matcher.match(buffer: ":tsk", focusedApplication: obsidian))
        #expect(match.insertion.text == "- [ ] ")
        #expect(match.insertion.cursorOffset == 6)
    }

    @Test("health rows keep their presentation identity across repeated reports")
    func stableHealthRows() {
        let library = JanusLibrary(snippets: [Snippet(title: "Task", triggers: [], markdown: "task")])
        let now = Date()
        let first = LibraryHealthService.issues(for: library, now: now).map(\.presentationID)
        let second = LibraryHealthService.issues(for: library, now: now).map(\.presentationID)
        #expect(first == second)
        #expect(Set(first).count == first.count)
    }

    @Test("detects trigger collisions and invalid tag colors")
    func detectsConflicts() {
        let trigger = SnippetTrigger(kind: .prefix, value: "gm", usesDefaultPrefix: true)
        let library = JanusLibrary(
            manifest: LibraryManifest(tags: [SnippetTag(name: "Bad", colorHex: "green")]),
            snippets: [
                Snippet(title: "One", triggers: [trigger], markdown: "one"),
                Snippet(title: "Two", triggers: [trigger], markdown: "two")
            ]
        )

        let report = ConflictDetector.report(for: library)

        #expect(report.triggerConflicts.count == 1)
        #expect(report.triggerConflicts.first?.trigger == ":gm")
        #expect(report.tagColorIssues.count == 1)
    }

    @Test("renames disables and scopes conflict snippets explicitly")
    func resolvesConflictsWithSafeExplicitFixes() {
        let firstID = UUID()
        let secondID = UUID()
        let trigger = SnippetTrigger(kind: .prefix, value: "gm", usesDefaultPrefix: true)
        var library = JanusLibrary(snippets: [
            Snippet(id: firstID, title: "One", triggers: [trigger], markdown: "one"),
            Snippet(id: secondID, title: "Two", triggers: [trigger], markdown: "two")
        ])

        let renamed = ConflictResolutionService.renameConflictingTrigger(
            snippetID: secondID,
            conflictTrigger: ":gm",
            in: &library,
            now: Date(timeIntervalSince1970: 100)
        )
        let scoped = ConflictResolutionService.scopeSnippetToFocusedApp(
            snippetID: firstID,
            focusedApplication: FocusedApplication(bundleIdentifier: "com.example.app", processName: "Example App"),
            in: &library,
            now: Date(timeIntervalSince1970: 200)
        )
        let disabled = ConflictResolutionService.disableSnippet(
            snippetID: secondID,
            in: &library,
            now: Date(timeIntervalSince1970: 300)
        )

        #expect(renamed == ":gm-2")
        #expect(library.snippets.first { $0.id == secondID }?.triggers.first?.value == "gm-2")
        #expect(scoped)
        #expect(library.snippets.first { $0.id == firstID }?.appScopes.first?.bundleIdentifier == "com.example.app")
        #expect(disabled)
        #expect(library.snippets.first { $0.id == secondID }?.trust == .disabled)
    }

    @Test("keep trusted local disables package conflict participants")
    func keepTrustedLocalDisablesPackageParticipants() {
        let localID = UUID()
        let packageID = UUID()
        let trigger = SnippetTrigger(kind: .prefix, value: "gm", usesDefaultPrefix: true)
        var library = JanusLibrary(snippets: [
            Snippet(id: localID, title: "Local", triggers: [trigger], markdown: "local"),
            Snippet(
                id: packageID,
                title: "Package",
                triggers: [trigger],
                markdown: "package",
                packageProvenance: PackageProvenance(packageName: "pkg"),
                trust: .packageReviewRequired
            )
        ])
        let conflict = ConflictDetector.report(for: library).triggerConflicts[0]

        let disabledIDs = ConflictResolutionService.keepTrustedLocal(
            conflict: conflict,
            in: &library,
            now: Date(timeIntervalSince1970: 400)
        )

        #expect(disabledIDs == [packageID])
        #expect(library.snippets.first { $0.id == localID }?.trust == .trusted)
        #expect(library.snippets.first { $0.id == packageID }?.trust == .disabled)
    }

    @Test("plans item-level sync decisions")
    func plansSync() {
        let shared = UUID()
        let localOnly = UUID()
        let remoteOnly = UUID()
        let date = Date(timeIntervalSince1970: 100)

        let plan = GitHubSyncPlanner.plan(
            local: [
                SnippetRevision(id: shared, updatedAt: date.addingTimeInterval(10), checksum: "local"),
                SnippetRevision(id: localOnly, updatedAt: date, checksum: "local-only")
            ],
            remote: [
                SnippetRevision(id: shared, updatedAt: date, checksum: "remote"),
                SnippetRevision(id: remoteOnly, updatedAt: date, checksum: "remote-only")
            ]
        )

        #expect(plan.decisions.contains(.uploadLocal(shared)))
        #expect(plan.decisions.contains(.uploadLocal(localOnly)))
        #expect(plan.decisions.contains(.downloadRemote(remoteOnly)))
    }

    @Test("records sync timeline events")
    func recordsSyncTimelineEvents() throws {
        let event = GitHubSyncTimelineEvent(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000777")!,
            phase: .committed,
            status: .succeeded,
            message: "Committed sync changes.",
            command: "git commit -m \"Sync Janus library\"",
            occurredAt: Date(timeIntervalSince1970: 700)
        )

        let data = try JSONEncoder().encode(event)
        let decoded = try JSONDecoder().decode(GitHubSyncTimelineEvent.self, from: data)

        #expect(decoded == event)
        #expect(GitHubSyncTimelinePhase.allCases.contains(.pushed))
        #expect(GitHubSyncTimelineStatus.allCases.contains(.skipped))
    }

    @Test("previews remote trust changes before sync")
    func previewsRemoteTrustChanges() {
        let id = UUID()
        let local = JanusLibrary(snippets: [
            Snippet(
                id: id,
                title: "Local Text",
                triggers: [SnippetTrigger(kind: .prefix, value: "safe", usesDefaultPrefix: true)],
                markdown: "safe",
                updatedAt: Date(timeIntervalSince1970: 100)
            )
        ])
        let remote = JanusLibrary(snippets: [
            Snippet(
                id: id,
                title: "Remote Action",
                triggers: [SnippetTrigger(kind: .prefix, value: "safe", usesDefaultPrefix: true)],
                markdown: "danger",
                insertionMode: .action,
                packageProvenance: PackageProvenance(packageName: "remote"),
                trust: .trusted,
                action: ActionDefinition(kind: .shell, source: "date", requestedCapabilities: [.shell]),
                updatedAt: Date(timeIntervalSince1970: 200)
            )
        ])

        let preview = GitHubSyncPlanner.preview(
            local: local,
            remote: remote,
            remoteURL: "https://github.com/example/snippets.git",
            branch: "team"
        )

        #expect(preview.branch == "team")
        #expect(preview.downloadCount == 1)
        #expect(preview.reviewRequiredCount == 1)
        #expect(preview.changes.first?.requiresReview == true)
        #expect(preview.changes.first?.reviewReasons.contains("Remote change introduces action execution.") == true)
        #expect(preview.changes.first?.reviewReasons.contains("Remote change comes from package provenance.") == true)
    }

    @Test("previews remote dynamic regex and app scope changes before sync")
    func previewsRemoteDynamicRegexAndScopeChanges() {
        let id = UUID()
        let local = JanusLibrary(snippets: [
            Snippet(
                id: id,
                title: "Local Text",
                triggers: [SnippetTrigger(kind: .prefix, value: "safe", usesDefaultPrefix: true)],
                markdown: "safe",
                updatedAt: Date(timeIntervalSince1970: 100)
            )
        ])
        let remote = JanusLibrary(snippets: [
            Snippet(
                id: id,
                title: "Remote Dynamic",
                triggers: [SnippetTrigger(kind: .regex, value: #"safe-\d+"#)],
                appScopes: [AppScopeRule(bundleIdentifier: "com.example.app")],
                markdown: "{{clipboard}}",
                updatedAt: Date(timeIntervalSince1970: 200)
            )
        ])

        let preview = GitHubSyncPlanner.preview(
            local: local,
            remote: remote,
            remoteURL: "https://github.com/example/snippets.git",
            branch: "team"
        )

        #expect(preview.downloadCount == 1)
        #expect(preview.reviewRequiredCount == 1)
        #expect(preview.changes.first?.reviewReasons.contains("Remote change introduces or changes dynamic template content.") == true)
        #expect(preview.changes.first?.reviewReasons.contains("Remote change modifies regex trigger usage.") == true)
        #expect(preview.changes.first?.reviewReasons.contains("Remote change modifies app scope.") == true)
    }

    @Test("previews same timestamp changes as blocking conflicts")
    func previewsSyncConflicts() {
        let id = UUID()
        let date = Date(timeIntervalSince1970: 300)
        let local = JanusLibrary(snippets: [
            Snippet(
                id: id,
                title: "Local",
                triggers: [SnippetTrigger(kind: .prefix, value: "dupe", usesDefaultPrefix: true)],
                markdown: "local",
                updatedAt: date
            )
        ])
        let remote = JanusLibrary(snippets: [
            Snippet(
                id: id,
                title: "Remote",
                triggers: [SnippetTrigger(kind: .prefix, value: "dupe", usesDefaultPrefix: true)],
                markdown: "remote",
                updatedAt: date
            )
        ])

        let preview = GitHubSyncPlanner.preview(
            local: local,
            remote: remote,
            remoteURL: "https://github.com/example/snippets.git",
            branch: "main"
        )

        #expect(preview.conflictCount == 1)
        #expect(preview.hasBlockingConflicts)
        #expect(preview.warnings.count == 1)
        #expect(preview.changes.first?.kind == .conflict)
    }

    @Test("resolves sync conflict by accepting unsafe remote as review required")
    func resolvesSyncConflictByAcceptingRemoteForReview() throws {
        let id = UUID()
        let date = Date(timeIntervalSince1970: 400)
        let localSnippet = Snippet(
            id: id,
            title: "Local",
            triggers: [SnippetTrigger(kind: .prefix, value: "safe", usesDefaultPrefix: true)],
            markdown: "local",
            trust: .trusted,
            updatedAt: date
        )
        let remoteSnippet = Snippet(
            id: id,
            title: "Remote Action",
            triggers: [SnippetTrigger(kind: .prefix, value: "safe", usesDefaultPrefix: true)],
            markdown: "remote",
            insertionMode: .action,
            packageProvenance: PackageProvenance(packageName: "remote"),
            trust: .trusted,
            action: ActionDefinition(kind: .shell, source: "date", requestedCapabilities: [.shell]),
            updatedAt: date
        )
        let local = JanusLibrary(snippets: [localSnippet])
        let remote = JanusLibrary(snippets: [remoteSnippet])
        let preview = GitHubSyncPlanner.preview(local: local, remote: remote, remoteURL: "https://github.com/example/snippets.git", branch: "main")
        let change = try #require(preview.changes.first)

        let result = try #require(GitHubSyncConflictResolutionService.resolve(
            change: change,
            resolution: GitHubSyncConflictResolution(
                snippetID: id,
                choice: .acceptRemoteReviewRequired,
                resolvedAt: Date(timeIntervalSince1970: 500)
            ),
            in: local
        ))

        #expect(result.library.snippets.first?.title == "Remote Action")
        #expect(result.library.snippets.first?.trust == .packageReviewRequired)
        #expect(result.previewChange.kind == .downloadRemote)
        #expect(result.previewChange.requiresReview)
        #expect(result.previewChange.reviewReasons.contains("Remote change introduces action execution."))
        #expect(result.timelineEvent.message.contains("Accepted remote"))
    }

    @Test("resolves sync conflict by duplicating remote and keeping local")
    func resolvesSyncConflictByDuplicatingRemote() throws {
        let id = UUID()
        let date = Date(timeIntervalSince1970: 450)
        let local = JanusLibrary(snippets: [
            Snippet(
                id: id,
                title: "Local",
                triggers: [SnippetTrigger(kind: .prefix, value: "same", usesDefaultPrefix: true)],
                markdown: "local",
                updatedAt: date
            )
        ])
        let remote = JanusLibrary(snippets: [
            Snippet(
                id: id,
                title: "Remote",
                triggers: [SnippetTrigger(kind: .prefix, value: "same", usesDefaultPrefix: true)],
                markdown: "{{clipboard}}",
                updatedAt: date
            )
        ])
        let preview = GitHubSyncPlanner.preview(local: local, remote: remote, remoteURL: "https://github.com/example/snippets.git", branch: "main")
        let change = try #require(preview.changes.first)

        let result = try #require(GitHubSyncConflictResolutionService.resolve(
            change: change,
            resolution: GitHubSyncConflictResolution(
                snippetID: id,
                choice: .duplicateRemote,
                resolvedAt: Date(timeIntervalSince1970: 550)
            ),
            in: local
        ))

        #expect(result.library.snippets.count == 2)
        #expect(result.library.snippets.contains { $0.id == id && $0.title == "Local" })
        #expect(result.library.snippets.contains { $0.id != id && $0.title == "Remote (Remote)" && $0.trust == .packageReviewRequired })
        #expect(result.previewChange.kind == .uploadLocal)
        #expect(result.previewChange.requiresReview)
    }

    @Test("resolves sync conflict by manually merging content")
    func resolvesSyncConflictByManualMerge() throws {
        let id = UUID()
        let date = Date(timeIntervalSince1970: 460)
        let local = JanusLibrary(snippets: [
            Snippet(id: id, title: "Local", triggers: [], markdown: "local", updatedAt: date)
        ])
        let remote = JanusLibrary(snippets: [
            Snippet(id: id, title: "Remote", triggers: [], markdown: "remote", updatedAt: date)
        ])
        let preview = GitHubSyncPlanner.preview(local: local, remote: remote, remoteURL: "https://github.com/example/snippets.git", branch: "main")
        let change = try #require(preview.changes.first)

        let result = try #require(GitHubSyncConflictResolutionService.resolve(
            change: change,
            resolution: GitHubSyncConflictResolution(
                snippetID: id,
                choice: .manualMerge,
                mergedTitle: "Merged",
                mergedMarkdown: "local\nremote",
                resolvedAt: Date(timeIntervalSince1970: 560)
            ),
            in: local
        ))

        #expect(result.library.snippets.first?.title == "Merged")
        #expect(result.library.snippets.first?.markdown == "local\nremote")
        #expect(result.previewChange.kind == .uploadLocal)
        #expect(!result.previewChange.requiresReview)
    }
}
