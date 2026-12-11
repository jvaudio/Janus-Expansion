import Foundation
import JanusCore
import Testing
@testable import JanusApp

struct SyncBoundaryTests {
    @Test func separateDestinationsHaveSeparateCheckouts() async throws {
        let legacy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let first = try await GitHubSyncService.repository(for: "https://example.org/one", branch: "main", legacy: legacy)
        let second = try await GitHubSyncService.repository(for: "https://example.org/two", branch: "main", legacy: legacy)
        let branch = try await GitHubSyncService.repository(for: "https://example.org/one", branch: "work", legacy: legacy)
        #expect(Set([first, second, branch]).count == 3)
    }

    @Test func pendingLegacyHistoryStaysWithItsConfiguredRemoteAndBranch() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let remote = "https://example.org/original"
        for arguments in [["init"], ["symbolic-ref", "HEAD", "refs/heads/main"], ["remote", "add", "origin", remote]] {
            let result = try await BoundedProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/usr/bin/git"), arguments: arguments, currentDirectoryURL: root
            )
            try #require(result.exitCode == 0)
        }
        let original = try await GitHubSyncService.repository(for: remote, branch: "main", legacy: root)
        let changed = try await GitHubSyncService.repository(for: remote, branch: "other", legacy: root)
        let elsewhere = try await GitHubSyncService.repository(for: "https://example.org/new", branch: "main", legacy: root)
        #expect(original == root)
        #expect(changed != root)
        #expect(elsewhere != root)
    }

    @Test func checkoutEntriesMustHaveTheExpectedType() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let entry = root.appendingPathComponent("entry")
        try GitHubSyncService.requireType(.typeDirectory, at: entry)
        try files.createSymbolicLink(at: entry, withDestinationURL: root.appendingPathComponent("absent"))
        #expect(throws: GitHubSyncError.self) { try GitHubSyncService.requireType(.typeDirectory, at: entry) }
    }

    @MainActor @Test func rollbackRequiresFreshLocalApproval() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let package = PackageRecord(name: "Example", source: .espansoHub(name: "example"), trust: .trusted)
        let snippet = Snippet(title: "Example", triggers: [], markdown: "example",
                              packageProvenance: PackageProvenance(packageID: package.id, packageName: package.name))
        let snapshot = PackageRollbackSnapshot(package: package, snippets: [snippet])
        var library = JanusLibrary(snippets: [snippet])
        library.manifest.packages = [package]
        library.manifest.packageRollbackSnapshots = [snapshot]
        library.manifest.actionPermissionGrants = [ActionPermissionGrant(snippetID: snippet.id, capabilities: [.shell])]
        let store = JanusStore(library: library, libraryFileURL: root.appendingPathComponent("library.json"), startServices: false)
        store.rollbackPackage(snapshotID: snapshot.id)
        #expect(store.library.snippets.first { $0.id == snippet.id }?.trust == .packageReviewRequired)
        #expect(store.library.manifest.actionPermissionGrants.isEmpty)
        store.flushLibraryPersistence()
    }
}
