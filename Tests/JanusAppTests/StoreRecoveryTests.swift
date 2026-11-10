import Foundation
import JanusCore
import Testing
@testable import JanusApp

@Suite("Store recovery integration")
@MainActor
struct StoreRecoveryTests {
    @Test("startup failure and later mutations never replace the broken library; retry resumes saving")
    func preservesFailedLoad() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("library.json")
        let original = Data("{invalid library".utf8)
        try original.write(to: url)
        let store = JanusStore(libraryFileURL: url, startServices: false)
        #expect(store.libraryLoadError != nil)
        #expect(!store.library.manifest.settings.expansionEnabled)
        store.createSnippet()
        store.flushLibraryPersistence()
        #expect(try Data(contentsOf: url) == original)
        let recovered = JanusLibrary(snippets: [Snippet(title: "Recovered", triggers: [], markdown: "body")])
        try JSONEncoder().encode(recovered).write(to: url)
        store.retryLibraryLoad()
        #expect(store.libraryLoadError == nil)
        #expect(store.library.snippets.first?.title == "Recovered")
        store.library.snippets[0].title = "Edited after recovery"
        store.flushLibraryPersistence()
        #expect(try LibraryFileReader.load(from: url)?.snippets.first?.title == "Edited after recovery")
    }

    @Test("disabling a conflict updates cached health and persists the result")
    func disabledConflictRefreshes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("library.json")
        let trigger = SnippetTrigger(kind: .exact, value: ":duplicate")
        let a = Snippet(title: "One", triggers: [trigger], markdown: "one")
        let b = Snippet(title: "Two", triggers: [trigger], markdown: "two")
        let store = JanusStore(library: JanusLibrary(snippets: [a, b]), libraryFileURL: url, startServices: false)
        #expect(store.libraryHealthIssues.contains { $0.kind == .conflict })
        let repeated = store.libraryHealthIssues
        #expect(repeated == store.libraryHealthIssues)
        store.disableConflictSnippet(snippetID: b.id)
        #expect(!store.libraryHealthIssues.contains { $0.kind == .conflict })
        #expect(store.conflict(containing: a.id) == nil)
        store.flushLibraryPersistence()
        #expect(try LibraryFileReader.load(from: url)?.snippets.first { $0.id == b.id }?.trust == .disabled)
    }
}

private actor SyncGate {
    private var result: CheckedContinuation<GitHubSyncRunResult, Never>?
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var snapshot: JanusLibrary?
    private(set) var calls = 0

    func run(_ library: JanusLibrary) async -> GitHubSyncRunResult {
        calls += 1
        snapshot = library
        return await withCheckedContinuation { continuation in
            result = continuation
            startWaiters.forEach { $0.resume() }
            startWaiters = []
        }
    }

    func waitUntilStarted() async {
        if result != nil { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }

    func finish() {
        guard var library = snapshot else { return }
        library.snippets.append(Snippet(title: "Remote addition", triggers: [], markdown: "remote"))
        result?.resume(returning: GitHubSyncRunResult(library: library, timeline: []))
        result = nil
    }
}

extension StoreRecoveryTests {
    @Test("a suspended sync preserves actual store edits and deletion and rejects overlapping sync")
    func suspendedSync() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("library.json")
        let edit = Snippet(title: "Edit", triggers: [], markdown: "old")
        let remove = Snippet(title: "Remove", triggers: [], markdown: "old")
        var library = JanusLibrary(snippets: [edit, remove])
        library.manifest.settings.githubRemote = "https://github.com/example/testing"
        let store = JanusStore(library: library, libraryFileURL: url, startServices: false)
        let gate = SyncGate()
        store.syncExecutor = { library, _, _, _ in await gate.run(library) }
        store.startGitHubSync()
        await gate.waitUntilStarted()
        store.library.snippets[0].markdown = "edited while syncing"
        store.library.snippets.removeAll { $0.id == remove.id }
        store.startGitHubSync()
        #expect(await gate.calls == 1)
        await gate.finish()
        await store.waitForSyncOperation()
        #expect(store.library.snippets.first { $0.id == edit.id }?.markdown == "edited while syncing")
        #expect(!store.library.snippets.contains { $0.id == remove.id })
        #expect(store.library.snippets.contains { $0.title == "Remote addition" })
        #expect(store.library.snippetDeletions[remove.id.uuidString] != nil)
        #expect(store.syncState == .unsynced)
        store.flushLibraryPersistence()
        let saved = try #require(try LibraryFileReader.load(from: url))
        #expect(saved.snippets.first { $0.id == edit.id }?.markdown == "edited while syncing")
        #expect(saved.snippetDeletions[remove.id.uuidString] != nil)
    }
}

extension StoreRecoveryTests {
    @Test("matcher cache handles large libraries and invalidates after disabling a snippet")
    func matcherCacheInvalidation() {
        var library = JanusLibrary(snippets: (0..<10_000).map {
            Snippet(title: "Snippet \($0)", triggers: [SnippetTrigger(kind: .exact, value: ":item\($0)")], markdown: String(repeating: "text ", count: 200))
        })
        let service = ExpansionService()
        _ = service.matcher(for: library)
        let start = ContinuousClock.now
        for _ in 0..<1_000 { _ = service.matcher(for: library) }
        let elapsed = start.duration(to: .now)
        print("CACHE BENCHMARK: 1,000 cached matcher reads, 10,000 snippets: \(elapsed)")
        #expect(elapsed < .seconds(2))
        #expect(service.matcher(for: library).match(buffer: ":item9999", focusedApplication: nil) != nil)
        library.snippets[9_999].trust = .disabled
        service.libraryDidChange()
        #expect(service.matcher(for: library).match(buffer: ":item9999", focusedApplication: nil) == nil)
    }
}
