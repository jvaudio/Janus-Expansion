import Foundation
import Testing
@testable import JanusCore

@Suite("Conflicts and sync")
struct ConflictAndSyncTests {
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
}
