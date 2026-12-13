import Foundation
import JanusCore
import Testing
@testable import JanusApp

@MainActor
struct StoreDerivedStateTests {
    @Test func smartCollectionCombinesWithOtherFiltersAndTracksUsage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = Snippet(title: "Alpha", triggers: [], markdown: "needle")
        let b = Snippet(title: "Beta", triggers: [], markdown: "needle")
        let collection = SmartCollection(name: "Used", rule: SmartCollectionRule(conditions: [.usedAtLeast(1)]))
        var library = JanusLibrary(snippets: [b, a])
        library.manifest.smartCollections = [collection]
        let store = JanusStore(library: library, libraryFileURL: root.appendingPathComponent("library.json"), startServices: false)
        store.selectedSmartCollectionID = collection.id
        store.searchText = "needle"
        #expect(store.visibleSnippets.isEmpty)
        store.library.usageMetrics = [SnippetUsageMetric(snippetID: b.id, expansionCount: 2)]
        #expect(store.visibleSnippets.map(\.id) == [b.id])
        store.searchText = "Alpha"
        #expect(store.visibleSnippets.isEmpty)
        store.flushLibraryPersistence()
    }

    @Test func usageOnlyInvalidatesMatcherWhenPrefixesDependOnMembership() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let snippet = Snippet(title: "Item", triggers: [SnippetTrigger(kind: .exact, value: "item")], markdown: "value")
        let store = JanusStore(library: JanusLibrary(snippets: [snippet]), libraryFileURL: root.appendingPathComponent("library.json"), startServices: false)
        store.library.manifest.smartCollections = [SmartCollection(name: "Actions", rule: SmartCollectionRule(conditions: [.hasAction]), prefix: "!")]
        let matcher = store.expansionService
        _ = matcher.matcher(for: store.library)
        let builtAt = try #require(matcher.matcherBuiltAt)
        store.library.usageMetrics = [SnippetUsageMetric(snippetID: snippet.id, expansionCount: 1)]
        #expect(matcher.matcherBuiltAt == builtAt)
        #expect(matcher.matcher(for: store.library).match(buffer: "ordinary text", focusedApplication: nil) == nil)
        store.library.manifest.smartCollections = [SmartCollection(name: "Used twice", rule: SmartCollectionRule(conditions: [.usedAtLeast(2)]), prefix: "!")]
        #expect(matcher.matcher(for: store.library).match(buffer: "!item", focusedApplication: nil)?.collectionPrefix == nil)
        store.library.usageMetrics[0].expansionCount = 2
        #expect(matcher.matcherBuiltAt == nil)
        #expect(matcher.matcher(for: store.library).match(buffer: "!item", focusedApplication: nil)?.collectionPrefix == "!")
        store.flushLibraryPersistence()
    }

    @Test func delayedSavePersistsLatestLibraryOnBackgroundQueue() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let url = root.appendingPathComponent("library.json")
        let store = JanusStore(library: JanusLibrary(), libraryFileURL: url, startServices: false)
        let snippet = Snippet(title: "Delayed save", triggers: [], markdown: "Saved on the writer queue")
        store.library.snippets.append(snippet)
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline {
            if try LibraryFileReader.load(from: url)?.snippets.contains(snippet) == true { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        Issue.record("The pending library edit was never persisted")
    }

    @Test func recoveryAppliesLaunchMigrationsBeforeSaving() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let url = root.appendingPathComponent("library.json")
        try Data("{".utf8).write(to: url)
        let recovered = JanusStore(libraryFileURL: url, startServices: false)
        var legacy = JanusLibrary(snippets: [Snippet(title: "Legacy", triggers: [SnippetTrigger(kind: .prefix, value: ":legacy", usesDefaultPrefix: true)], markdown: "body")])
        legacy.manifest.schemaVersion = 1
        try JSONEncoder().encode(legacy).write(to: url)
        recovered.retryLibraryLoad()
        let launched = JanusStore(library: legacy, libraryFileURL: root.appendingPathComponent("other.json"), startServices: false)
        #expect(recovered.libraryLoadError == nil)
        #expect(recovered.library.manifest.schemaVersion == launched.library.manifest.schemaVersion)
        #expect(recovered.library.snippets.first?.triggers.first?.value == "legacy")
        #expect(recovered.library.snippets.compactMap(\.builtInKind) == launched.library.snippets.compactMap(\.builtInKind))
        #expect(try LibraryFileReader.load(from: url) == recovered.library)
    }

    @Test func semanticQueryReuseAndEligibilityChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let snippet = Snippet(title: "Long", triggers: [], markdown: String(repeating: "a long document ", count: 12_000))
        var library = JanusLibrary(snippets: [snippet])
        library.manifest.settings.onDeviceAI.semanticSearchEnabled = true
        let store = JanusStore(library: library, libraryFileURL: root.appendingPathComponent("library.json"), startServices: false)
        let card = MeaningCard(snippetID: snippet.id, fingerprint: MeaningCardBuilder.fingerprint(for: snippet), summary: "Long document", titleKeywords: [], keywords: [], concepts: [:], source: .keywords)
        try MeaningIndexStore.save([card], to: root.appendingPathComponent("SemanticIndex"))
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let index = SemanticIndexController(store: store, supportDirectory: root, defaults: defaults)
        #expect(index.currentCards().map(\.snippetID) == [snippet.id])
        let revision = store.semanticRevision
        store.library.usageMetrics = [SnippetUsageMetric(snippetID: snippet.id, expansionCount: 1)]
        #expect(store.semanticRevision == revision)
        let start = ContinuousClock.now
        for _ in 0..<500 { #expect(index.currentCards().count == 1) }
        print("500 cached Quick Insert card reads:", start.duration(to: .now))
        store.library.snippets[0].markdown += "changed"
        #expect(index.currentCards().isEmpty)
        store.library.snippets[0] = snippet
        #expect(index.currentCards().count == 1)
        let team = LibraryChannel(name: "Team", kind: .team)
        store.library.manifest.channels.append(team)
        store.library.snippets[0].channelID = team.id
        #expect(index.currentCards().isEmpty)
        store.library.manifest.settings.onDeviceAI.indexSensitiveChannels = true
        #expect(index.currentCards().count == 1)
        store.library.snippets[0].trust = .disabled
        #expect(index.currentCards().isEmpty)
        store.flushLibraryPersistence()
    }

    @Test func controllersFollowStoreLifetime() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        weak var discovery: DiscoveryServices?
        weak var index: SemanticIndexController?
        do {
            let store = JanusStore(library: JanusLibrary(), libraryFileURL: root.appendingPathComponent("library.json"), startServices: false)
            discovery = store.discoveryServices
            index = store.semanticIndex
            #expect(discovery === store.discoveryServices)
            #expect(index === store.semanticIndex)
        }
        #expect(discovery == nil)
        #expect(index == nil)
    }

    @Test func monitorRequestSurvivesFailedInstallationUntilStopped() {
        let failed = ExpansionMonitorState(hasTap: false, hasFallback: false)
        #expect(!failed.isRunning && failed.shouldRetryTap)
        let fallback = ExpansionMonitorState(hasTap: false, hasFallback: true)
        #expect(fallback.isRunning && fallback.shouldRetryTap)
        let granted = ExpansionMonitorState(hasTap: true, hasFallback: false)
        #expect(granted.isRunning && !granted.shouldRetryTap)
        #expect(!ExpansionMonitorState.stopped.shouldRetryTap)
    }
}

extension StoreDerivedStateTests {
    @Test func batchAssetLookupStillChecksTheBytes() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let data = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a7i8AAAAASUVORK5CYII="))
        let hash = SnippetAssetIntegrityPolicy.contentHash(for: data)
        let asset = SnippetAsset(contentHash: hash, mediaType: "image/png", originalFilename: "image.png", byteSize: data.count, accessibilityDescription: "")
        let file = root.appendingPathComponent("\(hash).png")
        try data.write(to: file)
        let index = SnippetAssetStore.fileIndex(in: root)
        let candidates = try #require(index[hash])
        #expect(SnippetAssetStore.data(for: asset, candidates: candidates) == data)
        try Data(repeating: 0, count: data.count).write(to: file)
        #expect(SnippetAssetStore.data(for: asset, candidates: candidates) == nil)
    }
}
