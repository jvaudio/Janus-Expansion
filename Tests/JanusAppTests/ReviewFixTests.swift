import Foundation
import JanusCore
import Testing
@testable import JanusApp

struct ReviewFixTests {
    private let remote = "https://example.invalid/library"

    @discardableResult
    private func git(_ arguments: [String], in directory: URL) async throws -> String {
        let result = try await BoundedProcessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/git"), arguments: arguments, currentDirectoryURL: directory
        )
        try #require(result.exitCode == 0, "Git fixture failed: \(result.standardError)")
        return result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Git rewrites the fixture URL inside these two checkouts. Every fetch and push stays local.
    private func client(_ name: String, root: URL, bare: URL) async throws -> URL {
        let client = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: client, withIntermediateDirectories: false)
        try await git(["init", "-b", "main"], in: client)
        try await git(["config", "url.\(bare.path).insteadOf", remote], in: client)
        try await git(["remote", "add", "origin", remote], in: client)
        try await git(["config", "commit.gpgsign", "false"], in: client)
        return client
    }

    private func sync(_ library: JanusLibrary, at client: URL) async throws -> JanusLibrary {
        try await GitHubSyncService.syncWithTimeline(library: library, remoteURL: remote, branch: "main", legacyRepositoryURL: client).library
    }

    @Test func twoClientsPreserveOrganizationAndPreviewLargeLibraries() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let bare = root.appendingPathComponent("remote.git")
        try await git(["init", "--bare", "-b", "main", bare.path], in: root)
        let first = try await client("A", root: root, bare: bare)
        let second = try await client("B", root: root, bare: bare)
        let small = Snippet(title: "Small", triggers: [], markdown: "Résumé")
        var a = JanusLibrary(snippets: [small])
        _ = try await sync(a, at: first)
        let smallPreview = try await GitHubSyncService.previewWithTimeline(library: JanusLibrary(), remoteURL: remote, branch: "main", legacyRepositoryURL: second)
        #expect(smallPreview.preview.remoteSnippetCount == 1)

        let large = Snippet(title: "Large", triggers: [], markdown: String(repeating: "é", count: 600_000))
        let group = ChoiceGroup(trigger: ":pick", memberIDs: [small.id, large.id])
        let collection = SmartCollection(name: "Review", rule: SmartCollectionRule(conditions: [.reviewPending]))
        a.snippets.append(large)
        a.manifest.choiceGroups = [group]
        a.manifest.smartCollections = [collection]
        a = try await sync(a, at: first)
        let preview = try await GitHubSyncService.previewWithTimeline(library: JanusLibrary(), remoteURL: remote, branch: "main", legacyRepositoryURL: second)
        let fullBodyMatches = preview.preview.changes.first { $0.snippetID == large.id }?.remoteSnippet?.markdown == large.markdown
        #expect(fullBodyMatches)
        var b = try await sync(JanusLibrary(), at: second)
        #expect(b.manifest.choiceGroups == [group])
        #expect(b.manifest.smartCollections == [collection])

        let before = b
        b.manifest.choiceGroups[0].name = "Picker"
        b.manifest.smartCollections[0].rule = SmartCollectionRule(conditions: [.hasAction])
        SnippetDeletionService.recordChanges(from: before, in: &b)
        b = try await sync(b, at: second)
        a = try await sync(a, at: first)
        #expect(a.manifest.choiceGroups == b.manifest.choiceGroups)
        #expect(a.manifest.smartCollections == b.manifest.smartCollections)

        let prior = a
        a.manifest.choiceGroups = []
        a.manifest.smartCollections = []
        SnippetDeletionService.recordChanges(from: prior, in: &a)
        _ = try await sync(a, at: first)
        b = try await sync(b, at: second)
        #expect(b.manifest.choiceGroups.isEmpty)
        #expect(b.manifest.smartCollections.isEmpty)

        try "incomplete".write(to: second.appendingPathComponent("library.json"), atomically: true, encoding: .utf8)
        try await git(["commit", "-am", "Incomplete document"], in: second)
        try await git(["push", "origin", "main"], in: second)
        let beforeRejectedSync = try await git(["rev-parse", "main"], in: bare)
        await #expect(throws: (any Error).self) { try await sync(a, at: first) }
        #expect(try await git(["rev-parse", "main"], in: bare) == beforeRejectedSync)
    }

    @Test func failedFirstPushStaysPendingUntilRetry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let bare = root.appendingPathComponent("remote.git")
        try await git(["init", "--bare", "-b", "main", bare.path], in: root)
        let checkout = try await client("A", root: root, bare: bare)
        try await git(["config", "remote.origin.pushurl", root.appendingPathComponent("unavailable").path], in: checkout)
        var library = JanusLibrary()
        library.manifest.settings.githubRemote = remote
        await #expect(throws: GitHubSyncError.self) { try await sync(library, at: checkout) }
        #expect(try await git(["status", "--porcelain"], in: checkout).isEmpty)
        #expect(try await GitHubSyncService.hasUnsyncedChanges(library: library, legacyRepositoryURL: checkout))
        // A legacy checkout may track another remote branch that already contains HEAD.
        try await git(["update-ref", "refs/remotes/origin/work", "HEAD"], in: checkout)
        try await git(["branch", "--set-upstream-to=origin/work", "main"], in: checkout)
        #expect(try await GitHubSyncService.hasUnsyncedChanges(library: library, legacyRepositoryURL: checkout))
        try await git(["config", "--unset", "remote.origin.pushurl"], in: checkout)
        let synced = try await sync(library, at: checkout)
        #expect(try await !GitHubSyncService.hasUnsyncedChanges(library: synced, legacyRepositoryURL: checkout))
    }
}
