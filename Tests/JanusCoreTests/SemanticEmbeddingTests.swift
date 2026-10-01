import CoreML
import Foundation
import Testing
@testable import JanusCore

/// `Resources/SemanticSearch/` in the repository.
private let semanticSearchDirectory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("Resources/SemanticSearch", isDirectory: true)

@Suite("Semantic search: WordPiece tokenizer")
struct WordPieceTokenizerTests {
    private let tokenizer: WordPieceTokenizer

    init() throws {
        tokenizer = try WordPieceTokenizer(vocabularyURL: semanticSearchDirectory.appendingPathComponent("vocab.txt"))
    }

    /// Expected ids come from Hugging Face's `BertTokenizerFast` for all-MiniLM-L6-v2.
    static let cases: [(String, [Int32])] = [
        ("politely decline a meeting", [101, 16954, 6689, 1037, 3116, 102]),
        ("Hello, World! It's 3:45pm — Café naïve RÉSUMÉ", [101, 7592, 1010, 2088, 999, 2009, 1005, 1055, 1017, 1024, 3429, 9737, 1517, 7668, 15743, 13746, 102]),
        ("{{date:format=yyyy-MM-dd}} email@example.com https://example.com/path?x=1&y=2", [101, 1063, 1063, 3058, 1024, 4289, 1027, 1061, 2100, 2100, 2100, 1011, 3461, 1011, 20315, 1065, 1065, 10373, 1030, 2742, 1012, 4012, 16770, 1024, 1013, 1013, 2742, 1012, 4012, 1013, 4130, 1029, 1060, 1027, 1015, 1004, 1061, 1027, 1016, 102]),
        ("日本語のテキスト and 中文字符", [101, 1864, 1876, 1950, 1671, 30239, 30227, 30233, 30240, 1998, 1746, 1861, 100, 100, 102]),
        ("emoji 🎉 test 👍🏽 flags 🇺🇸", [101, 7861, 29147, 2072, 100, 3231, 100, 9245, 100, 102]),
        ("supercalifragilisticexpialidocious unbelievably", [101, 3565, 9289, 10128, 29181, 24411, 4588, 10288, 19312, 21273, 10085, 6313, 4895, 8671, 2666, 3567, 6321, 102]),
        (String(repeating: "x", count: 101) + " short", [101, 100, 2460, 102]),
        ("tab\tnewline\nreturn\r zero\u{200B}width soft\u{00AD}hyphen nbsp\u{00A0}space", [101, 21628, 2047, 4179, 2709, 5717, 9148, 11927, 2232, 3730, 10536, 8458, 2368, 1050, 5910, 2361, 2686, 102]),
        ("€5 £10 ¥20 © ® ™ ° ± × ÷", [101, 1574, 2629, 26812, 1071, 11387, 1075, 1079, 1580, 1080, 1081, 1095, 1099, 102]),
        ("İstanbul ǅemal ß straße Ελληνικά Привет", [101, 9960, 100, 1096, 2358, 27807, 1159, 29727, 29727, 24824, 16177, 18199, 29726, 14608, 1194, 16856, 10325, 25529, 15290, 22919, 102]),
        ("don't won't can’t “quoted” ‘single’ — en–dash … ellipsis", [101, 2123, 1005, 1056, 2180, 1005, 1056, 2064, 1521, 1056, 1523, 9339, 1524, 1520, 2309, 1521, 1517, 4372, 1516, 11454, 1529, 3449, 15000, 6190, 102]),
        ("   leading and trailing   ", [101, 2877, 1998, 12542, 102]),
        ("", [101, 102]),    ]

    @Test("ids match Hugging Face for accents, punctuation, CJK, emoji, and control characters")
    func parity() {
        for (text, expected) in Self.cases {
            #expect(tokenizer.encode(text) == expected, "\(text.debugDescription)")
        }
    }

    @Test("long text is cut to 256 ids, keeping [CLS] and [SEP]")
    func truncation() {
        let ids = tokenizer.encode(Array(repeating: "meeting", count: 300).joined(separator: " "))
        #expect(ids.count == 256)
        #expect(ids.first == tokenizer.classifierID)
        #expect(ids.last == tokenizer.separatorID)
        #expect(ids.dropFirst().dropLast().allSatisfy { $0 == 3116 })
        #expect(tokenizer.encode("a b c", maximumLength: 3) == [101, 1037, 102])
    }

    @Test("a vocabulary without special tokens is rejected")
    func missingSpecialTokens() {
        #expect(throws: WordPieceTokenizer.LoadError.self) {
            try WordPieceTokenizer(tokens: ["[PAD]", "hello"])
        }
    }
}

@Suite("Semantic search: MiniLM model")
struct SentenceEmbeddingModelTests {
    private let model: SentenceEmbeddingModel

    init() throws {
        model = try SentenceEmbeddingModel(directory: semanticSearchDirectory, computeUnits: .cpuOnly)
    }

    @Test("the bundled model is found and embeds to a unit-length 384-vector matching PyTorch")
    func embedding() throws {
        #expect(SentenceEmbeddingModel.isInstalled(in: semanticSearchDirectory))
        let vector = try model.embed("politely decline a meeting")
        #expect(vector.count == SentenceEmbeddingModel.dimension)
        let norm = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        #expect(abs(norm - 1) < 0.001)
        // sentence-transformers' first eight values for the same text.
        let reference: [Float] = [0.0247, 0.0906, 0.0402, 0.0568, -0.0431, -0.0699, 0.072, -0.0357]
        for (value, expected) in zip(vector, reference) {
            #expect(abs(value - expected) < 0.01)
        }
    }

    @Test("a query is closest to the snippet that means the same thing")
    func similarity() throws {
        let query = MeaningEmbedding(model: SentenceEmbeddingModel.identifier, vector: try model.embed("politely decline a meeting"))
        let decline = try model.embed("Decline meeting. Thanks for the invite. Unfortunately I can't make it, could we find another time?")
        let invoice = try model.embed("Invoice reminder. Just a friendly reminder that invoice is due on Friday.")
        // PyTorch: 0.733 and 0.164.
        #expect(abs(query.similarity(to: decline) - 0.733) < 0.03)
        #expect(abs(query.similarity(to: invoice) - 0.164) < 0.03)
    }
}

@Suite("Semantic search: embedding ranking")
struct MeaningEmbeddingSearchTests {
    private let model = SentenceEmbeddingModel.identifier

    /// A unit vector at `similarity` to the unit x-axis.
    private func vector(_ similarity: Float) -> [Float] {
        [similarity, (1 - similarity * similarity).squareRoot(), 0]
    }

    private func card(_ title: String, similarity: Float?, model: String? = nil, summary: String? = nil) -> (Snippet, MeaningCard) {
        let snippet = Snippet(title: title, triggers: [], markdown: "\(title) body")
        var card = MeaningCardBuilder.deterministicCard(for: snippet)
        if let summary {
            card.summary = summary
        }
        if let similarity {
            card.embedding = MeaningEmbedding(model: model ?? self.model, vector: vector(similarity))
        }
        return (snippet, card)
    }

    private var query: MeaningEmbedding {
        MeaningEmbedding(model: model, vector: [1, 0, 0])
    }

    @Test("results rank by similarity, above the floor and near the best, with Means or Related")
    func ranking() {
        let strong = card("Strong", similarity: 0.62, summary: "decline or move a meeting")
        let close = card("Close", similarity: 0.50)
        // Below 0.62 − 0.15: shown only when nothing better matches.
        let related = card("Related", similarity: 0.40)
        let floor = card("Floor", similarity: 0.29)
        let otherModel = card("Other model", similarity: 0.9, model: "another-model")

        let hits = MeaningEmbeddingSearch.search(query, cards: [related.1, floor.1, strong.1, otherModel.1, close.1])
        #expect(hits.map(\.snippetID) == [strong.0.id, close.0.id])
        #expect(hits[0].reason == "Means: decline or move a meeting")
        #expect(hits[0].strength == .means)
        #expect(abs(hits[0].score - 0.62) < 0.0001)

        let weak = MeaningEmbeddingSearch.search(query, cards: [related.1, floor.1])
        #expect(weak.map(\.snippetID) == [related.0.id])
        #expect(weak[0].strength == .related)
        #expect(weak[0].reason.hasPrefix("Related: "))

        #expect(MeaningEmbeddingSearch.search(query, cards: [floor.1, otherModel.1]).isEmpty)
        #expect(MeaningEmbeddingSearch.search(query, cards: [strong.1], limit: 0).isEmpty)
    }

    @Test("Quick Insert ranks by embedding and falls back to lemma overlap for cards still waiting")
    func quickInsert() {
        let scheduling = Snippet(title: "Scheduling Response", triggers: [], markdown: "Thanks for the invite — that time doesn't work for me. Could we try another time?")
        let recap = Snippet(title: "Recap", triggers: [], markdown: "Here is what we covered.")
        let library = JanusLibrary(snippets: [scheduling, recap])
        var schedulingCard = MeaningCardBuilder.deterministicCard(for: scheduling)
        let recapCard = MeaningCardBuilder.deterministicCard(for: recap)
        schedulingCard.embedding = MeaningEmbedding(model: model, vector: vector(0.55))

        // The embedded card ranks by similarity; the recap card has no embedding yet.
        let request = QuickInsertRequest(query: "can't make it", meaningCards: [schedulingCard, recapCard], queryEmbedding: query)
        let sections = QuickInsertSearchService.sections(for: request, library: library)
        #expect(sections.map(\.title) == ["Related by meaning"])
        #expect(sections[0].rows.map(\.snippetID) == [scheduling.id])
        #expect(sections[0].rows[0].reason == "Means: decline or move a meeting")

        // Without an embedding for the card, lemma overlap still answers.
        let lexical = QuickInsertSearchService.sections(
            for: QuickInsertRequest(query: "decline a meeting", meaningCards: [MeaningCardBuilder.deterministicCard(for: scheduling)], queryEmbedding: query),
            library: library
        )
        #expect(lexical.first?.rows.map(\.snippetID) == [scheduling.id])

        // Queries shorter than three characters skip the embedding.
        let short = QuickInsertSearchService.sections(
            for: QuickInsertRequest(query: "zz", meaningCards: [schedulingCard], queryEmbedding: query),
            library: library
        )
        #expect(short.map(\.title) == [QuickInsertSearchService.emptyStateTitle])
    }

    @Test("embeddings round-trip through the index file as packed floats")
    func persistence() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("janus-embedding-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let (snippet, unpacked) = card("Packed", similarity: nil)
        var card = unpacked
        card.embedding = MeaningEmbedding(model: model, vector: [0.25, -0.5, 1e-7, .pi])
        try MeaningIndexStore.save([card], to: directory)
        #expect(MeaningIndexStore.load(from: directory)[snippet.id]?.embedding == card.embedding)

        let json = try String(contentsOf: directory.appendingPathComponent(MeaningIndexStore.fileName), encoding: .utf8)
        #expect(json.contains("\"model\":\"\(model)\""))
        #expect(!json.contains("0.25"))
    }

    @Test("describing a card clears its embedding and keeps the model keywords for the next one")
    func refinement() throws {
        var (snippet, card) = card("Scheduling Response", similarity: 0.5)
        snippet.markdown = "Thanks for the {{name}} invite — that time doesn't work."
        let keywordDocument = MeaningCardBuilder.embeddingDocument(for: snippet, card: card)
        #expect(keywordDocument == "Scheduling Response. Thanks for the invite — that time doesn't work.")

        let refined = try #require(MeaningCardBuilder.refinedCard(card, description: "Decline or move a meeting", keywords: ["reschedule", "can't make it"]))
        #expect(refined.embedding == nil)
        #expect(refined.modelKeywords == ["reschedule", "can't make it"])
        #expect(MeaningCardBuilder.embeddingDocument(for: snippet, card: refined)
            == "Scheduling Response. Thanks for the invite — that time doesn't work. Purpose: decline or move a meeting. Keywords: reschedule, can't make it.")
    }

    @Test("a query of only short words can still be dismissed")
    func dismissalKeyFallback() {
        let query = MeaningSearch.prepare("zq xv")
        #expect(query.isEmpty)
        #expect(query.dismissalKey == "q:zq xv")
        #expect(MeaningSearch.prepare("politely decline a meeting").dismissalKey.hasPrefix("c:"))
    }
}
