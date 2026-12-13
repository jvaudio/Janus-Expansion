import Combine
import Foundation
import JanusCore

/// Keeps the on-device meaning index (A1) in step with the library: keyword cards right away,
/// then, in the background, MiniLM sentence embeddings and (when Apple Intelligence is available)
/// on-device model descriptions, re-embedding each card once it is described.
/// Persisted under `~/Library/Application Support/Janus/SemanticIndex/`; rebuildable and
/// removable from Settings → AI. Never touched by the keystroke matcher.
@MainActor
final class SemanticIndexController: ObservableObject {
    enum Phase: Equatable {
        case idle
        case building(done: Int, total: Int)
    }

    @Published private(set) var cards: [UUID: MeaningCard] = [:] {
        didSet { validatedCards = nil }
    }
    private var validatedCards: (revision: Int, cards: [MeaningCard])?
    @Published private(set) var dismissals = SemanticDismissals()
    @Published private(set) var phase: Phase = .idle {
        didSet { store?.objectWillChange.send() }
    }
    /// False after the index is deleted, until the next search rebuilds it.
    @Published private(set) var isBuilt = false
    /// True once the embedding model has loaded; Quick Insert re-ranks when it flips.
    @Published private(set) var isEmbeddingModelReady = false

    private weak var store: JanusStore?
    private var libraryObservation: AnyCancellable?
    private var buildTask: Task<Void, Never>?
    /// Embeds cards and asks the on-device model for descriptions, one snippet at a time.
    private var enrichTask: Task<Void, Never>?
    private var saveWorkItem: DispatchWorkItem?
    /// Fingerprints the model already failed on this session, so they are not retried in a loop.
    private var modelAttempts = Set<String>()
    /// Embedding documents that failed to embed this session.
    private var embeddingAttempts = Set<String>()
    private var embedder: SentenceEmbeddingModel?
    private var embedderLoad: Task<SentenceEmbeddingModel?, Never>?
    private var embedderUnavailable = false
    /// Recent query embeddings; Quick Insert recomputes on every keystroke and card change.
    @Published private(set) var queryEmbeddingRevision = 0
    private lazy var queryScheduler = QueryEmbeddingScheduler(
        embed: { [weak self] query in
            guard let model = await self?.loadEmbedder() else { return nil }
            return await Task.detached(priority: .userInitiated) { try? model.embed(query) }.value
        },
        didChange: { [weak self] in self?.queryEmbeddingRevision &+= 1 }
    )
    private var refinedSinceSave = 0

    private let directory: URL
    private let dismissalsURL: URL
    private let defaults: UserDefaults

    init(store: JanusStore, supportDirectory: URL = SemanticIndexController.supportDirectory,
         defaults: UserDefaults = .standard) {
        self.directory = supportDirectory.appendingPathComponent("SemanticIndex", isDirectory: true)
        self.dismissalsURL = supportDirectory.appendingPathComponent("QuickInsertDismissals.json")
        self.defaults = defaults
        self.store = store
        cards = MeaningIndexStore.load(from: directory).mapValues { card in
            var card = card
            if card.embedding?.model != SentenceEmbeddingModel.identifier {
                card.embedding = nil
            }
            return card
        }
        isBuilt = !defaults.bool(forKey: Self.deletedDefaultsKey)
        dismissals = Self.loadDismissals(from: dismissalsURL)
    }

    /// Set when the user deletes the index; the next search clears it and rebuilds.
    private static let deletedDefaultsKey = "janus.semanticIndex.deleted"

    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Janus", isDirectory: true)
    }

    /// `Contents/Resources/SemanticSearch/` in the app bundle.
    static var embeddingModelDirectory: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("SemanticSearch", isDirectory: true)
    }

    // MARK: Lifecycle

    /// Starts following the library. Safe to call more than once.
    func start() {
        guard libraryObservation == nil, let store else { return }
        libraryObservation = store.$semanticRevision
            .debounce(for: .seconds(1.2), scheduler: RunLoop.main)
            .sink { [weak self, weak store] _ in
                guard let store else { return }
                self?.refresh(library: store.library)
            }
    }

    private var settings: OnDeviceAISettings {
        store?.library.manifest.settings.onDeviceAI ?? .default
    }

    var statusText: String {
        guard settings.semanticSearchEnabled else { return "Off" }
        switch phase {
        case let .building(done, total):
            return "Building index · \(done) of \(total)"
        case .idle:
            guard isBuilt else { return "Not built · rebuilds on next search" }
            let count = cards.count
            return "Index ready · \(count) \(count == 1 ? "snippet" : "snippets")"
        }
    }

    /// Cards that describe the library as it is now, for Quick Insert. Empty when semantic search
    /// is off. Starts a rebuild when the index was deleted.
    func currentCards() -> [MeaningCard] {
        guard let store else { return [] }
        let library = store.library
        let ai = library.manifest.settings.onDeviceAI
        guard ai.semanticSearchEnabled else { return [] }
        if !isBuilt, buildTask == nil {
            refresh(library: library, force: true)
        }
        if let validatedCards, validatedCards.revision == store.semanticRevision { return validatedCards.cards }
        let current: [MeaningCard] = library.snippets.compactMap { snippet in
            guard let card = cards[snippet.id],
                  card.fingerprint == MeaningCardBuilder.fingerprint(for: snippet),
                  MeaningCardBuilder.isIndexable(snippet, library: library, includeSensitive: ai.indexSensitiveChannels)
            else { return nil }
            return card
        }
        validatedCards = (store.semanticRevision, current)
        return current
    }

    func rebuild() {
        cancelWork()
        cards = [:]
        modelAttempts = []
        embeddingAttempts = []
        try? MeaningIndexStore.delete(at: directory)
        guard let store else { return }
        refresh(library: store.library, force: true)
    }

    func delete() {
        cancelWork()
        cards = [:]
        modelAttempts = []
        embeddingAttempts = []
        isBuilt = false
        defaults.set(true, forKey: Self.deletedDefaultsKey)
        try? MeaningIndexStore.delete(at: directory)
        store?.objectWillChange.send()
    }

    // MARK: Dismissals

    func dismiss(_ snippetID: UUID, for query: MeaningQuery) {
        dismissals.dismiss(snippetID, for: query)
        saveDismissals()
    }

    private static func loadDismissals(from url: URL) -> SemanticDismissals {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(SemanticDismissals.self, from: data)
        else { return SemanticDismissals() }
        return decoded
    }

    private func saveDismissals() {
        let value = dismissals
        let url = dismissalsURL
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(value) {
                try? data.write(to: url, options: [.atomic])
            }
        }
    }

    // MARK: Embeddings

    /// The query's MiniLM embedding for Quick Insert, or nil while the model loads (Quick Insert
    /// falls back to lemma overlap and re-ranks when `isEmbeddingModelReady` flips) or when it is
    /// unavailable. Embedding a short query takes a few milliseconds.
    func queryEmbedding(for text: String) -> MeaningEmbedding? {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard settings.semanticSearchEnabled,
              query.count >= MeaningEmbeddingSearch.minimumQueryLength
        else {
            queryScheduler.cancel()
            return nil
        }
        return queryScheduler.value(for: query).map {
            MeaningEmbedding(model: SentenceEmbeddingModel.identifier, vector: $0)
        }
    }

    /// Loads the bundled model off the main actor, once.
    private func loadEmbedder() async -> SentenceEmbeddingModel? {
        if let embedder { return embedder }
        if embedderUnavailable { return nil }
        if let embedderLoad { return await embedderLoad.value }
        let directory = Self.embeddingModelDirectory
        let load = Task.detached(priority: .utility) { () -> SentenceEmbeddingModel? in
            guard let directory, SentenceEmbeddingModel.isInstalled(in: directory) else { return nil }
            return try? SentenceEmbeddingModel(directory: directory)
        }
        embedderLoad = load
        let model = await load.value
        embedderLoad = nil
        embedder = model
        embedderUnavailable = model == nil
        isEmbeddingModelReady = model != nil
        return model
    }

    // MARK: Building

    private func cancelWork() {
        queryScheduler.cancel(clearCache: true)
        saveWorkItem?.cancel()
        saveWorkItem = nil
        buildTask?.cancel()
        buildTask = nil
        enrichTask?.cancel()
        enrichTask = nil
        phase = .idle
    }

    /// Reconciles the index with `library`: drops cards for removed, edited, untrusted, or
    /// (unless allowed) sensitive snippets, and builds keyword cards for the rest.
    func refresh(library: JanusLibrary, force: Bool = false) {
        let ai = library.manifest.settings.onDeviceAI
        guard ai.semanticSearchEnabled else {
            cancelWork()
            return
        }
        // A deleted index stays deleted until the next search asks for it.
        guard isBuilt || force else { return }
        if force {
            defaults.removeObject(forKey: Self.deletedDefaultsKey)
        }

        let (kept, stale) = MeaningIndexStore.reconcile(cards: cards, library: library, includeSensitive: ai.indexSensitiveChannels)
        let pruned = kept.count != cards.count
        var prunedDismissals = dismissals
        prunedDismissals.prune(keeping: Set(library.snippets.map(\.id)))
        if prunedDismissals != dismissals {
            dismissals = prunedDismissals
            saveDismissals()
        }

        guard !stale.isEmpty else {
            if pruned || !isBuilt {
                cards = kept
                isBuilt = true
                scheduleSave()
            }
            startEnrichment()
            return
        }

        buildTask?.cancel()
        enrichTask?.cancel()
        enrichTask = nil
        let total = stale.count
        phase = .building(done: 0, total: total)
        buildTask = Task { [weak self] in
            var built: [MeaningCard] = []
            built.reserveCapacity(total)
            // Keyword cards are cheap, but NaturalLanguage tagging still runs off the main actor.
            for chunkStart in stride(from: 0, to: total, by: 25) {
                let chunk = Array(stale[chunkStart..<min(chunkStart + 25, total)])
                let cardsForChunk = await Task.detached(priority: .utility) {
                    chunk.map { MeaningCardBuilder.deterministicCard(for: $0) }
                }.value
                guard !Task.isCancelled else { return }
                built += cardsForChunk
                self?.phase = .building(done: built.count, total: total)
            }
            guard let self, !Task.isCancelled else { return }
            var next = kept
            for card in built {
                next[card.snippetID] = card
            }
            self.cards = next
            self.isBuilt = true
            self.phase = .idle
            self.buildTask = nil
            self.scheduleSave()
            self.startEnrichment()
        }
    }

    /// Embeds every card that lacks an embedding, then replaces keyword cards with on-device
    /// model descriptions one snippet at a time, embedding each as it lands. Loops until neither
    /// has work left, so snippets added meanwhile are picked up.
    private func startEnrichment() {
        guard enrichTask == nil, settings.semanticSearchEnabled else { return }
        // Keyword cards already answer searches, so this runs quietly: the status keeps saying
        // the index is ready while results improve.
        enrichTask = Task { [weak self] in
            let embedder = await self?.loadEmbedder()
            var changed = false
            while !Task.isCancelled {
                guard let self, self.settings.semanticSearchEnabled else { break }
                var didWork = false
                if let embedder {
                    didWork = await self.embedPendingCards(using: embedder)
                }
                if await self.refineNextCard(embedder: embedder) {
                    didWork = true
                }
                guard didWork else { break }
                changed = true
            }
            guard let self, !Task.isCancelled else { return }
            self.enrichTask = nil
            if changed {
                self.scheduleSave()
            }
        }
    }

    /// Embeds cards without an embedding, 25 at a time. Returns false when there was nothing to do.
    private func embedPendingCards(using embedder: SentenceEmbeddingModel) async -> Bool {
        guard let library = store?.library else { return false }
        let snippets = Dictionary(library.snippets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let work: [(id: UUID, document: String)] = cards.values.compactMap { card in
            guard card.embedding == nil,
                  let snippet = snippets[card.snippetID],
                  card.fingerprint == MeaningCardBuilder.fingerprint(for: snippet)
            else { return nil }
            let document = MeaningCardBuilder.embeddingDocument(for: snippet, card: card)
            return embeddingAttempts.contains(document) ? nil : (card.snippetID, document)
        }
        guard !work.isEmpty else { return false }

        for chunkStart in stride(from: 0, to: work.count, by: 25) {
            let chunk = Array(work[chunkStart..<min(chunkStart + 25, work.count)])
            let vectors = await Task.detached(priority: .utility) {
                chunk.map { item in (item.id, item.document, try? embedder.embed(item.document)) }
            }.value
            guard !Task.isCancelled, let library = store?.library else { return false }
            let current = Dictionary(library.snippets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var next = cards
            for (id, document, vector) in vectors {
                embeddingAttempts.insert(document)
                guard let vector else { continue }
                storeEmbedding(vector, document: document, snippet: current[id], in: &next)
            }
            cards = next
        }
        scheduleSave()
        return true
    }

    /// Sets the embedding when the card still describes the same text; the snippet or its
    /// description may have changed while the model ran.
    private func storeEmbedding(_ vector: [Float], document: String, snippet: Snippet?, in cards: inout [UUID: MeaningCard]) {
        guard let snippet,
              var card = cards[snippet.id],
              card.fingerprint == MeaningCardBuilder.fingerprint(for: snippet),
              MeaningCardBuilder.embeddingDocument(for: snippet, card: card) == document
        else { return }
        card.embedding = MeaningEmbedding(model: SentenceEmbeddingModel.identifier, vector: vector)
        cards[snippet.id] = card
    }

    /// Asks the on-device model to describe one keyword card. Returns false when no card is
    /// waiting or Apple Intelligence is unavailable.
    private func refineNextCard(embedder: SentenceEmbeddingModel?) async -> Bool {
        guard AppleFoundationModelMeaningCardService.isAvailable,
              let library = store?.library,
              let snippet = library.snippets.first(where: { snippet in
                  guard let card = cards[snippet.id], card.source == .keywords else { return false }
                  let fingerprint = MeaningCardBuilder.fingerprint(for: snippet)
                  return card.fingerprint == fingerprint && !modelAttempts.contains(fingerprint)
              })
        else { return false }

        let fingerprint = MeaningCardBuilder.fingerprint(for: snippet)
        modelAttempts.insert(fingerprint)
        let output = await AppleFoundationModelMeaningCardService.describe(title: snippet.title, body: snippet.markdown)
        guard !Task.isCancelled,
              let output,
              let card = cards[snippet.id],
              card.fingerprint == fingerprint,
              let refined = MeaningCardBuilder.refinedCard(card, description: output.summary, keywords: output.keywords)
        else { return true }

        let document = MeaningCardBuilder.embeddingDocument(for: snippet, card: refined)
        var vector: [Float]?
        if let embedder {
            vector = await Task.detached(priority: .utility) { try? embedder.embed(document) }.value
        }
        // The snippet may have changed while the models were working.
        guard !Task.isCancelled,
              let current = store?.library.snippets.first(where: { $0.id == snippet.id }),
              MeaningCardBuilder.fingerprint(for: current) == fingerprint,
              cards[snippet.id]?.fingerprint == fingerprint
        else { return true }
        var next = cards
        next[snippet.id] = refined
        if let vector {
            storeEmbedding(vector, document: document, snippet: current, in: &next)
        }
        cards = next
        refinedSinceSave += 1
        if refinedSinceSave >= 10 {
            refinedSinceSave = 0
            scheduleSave()
        }
        return true
    }

    private func scheduleSave() {
        saveWorkItem?.cancel()
        let snapshot = Array(cards.values)
        let directory = self.directory
        let item = DispatchWorkItem {
            try? MeaningIndexStore.save(snapshot, to: directory)
        }
        saveWorkItem = item
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5, execute: item)
    }
}
