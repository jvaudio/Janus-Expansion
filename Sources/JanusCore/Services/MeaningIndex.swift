import Foundation

// Semantic search (A1). Janus keeps a small "meaning card" per trusted snippet: a short
// description of what the snippet is for (≤ 8 words, like "decline or move a meeting"), intent
// keywords and paraphrases, and a MiniLM sentence embedding of the snippet text plus that
// description. Descriptions come from the on-device model when it is available and from a
// deterministic lemma + concept pass otherwise. Queries rank by embedding similarity, or by lemma
// and concept overlap when the embedding model is unavailable. None of this ever runs in the
// keystroke matcher path.

public enum MeaningCardSource: String, Codable, Sendable {
    /// Lemmatized title and body keywords with lexicon concepts.
    case keywords
    /// Refined by the on-device language model.
    case onDeviceModel
}

public struct MeaningCard: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID { snippetID }
    public var snippetID: UUID
    /// `MeaningCardBuilder.fingerprint(for:)` of the snippet the card describes; a card whose
    /// fingerprint no longer matches is stale and rebuilt.
    public var fingerprint: String
    /// What the snippet is for, at most eight words, for example "decline or move a meeting".
    public var summary: String
    /// Lemmas from the title (weighted higher at query time).
    public var titleKeywords: [String]
    /// Lemmas from the body and any model keywords.
    public var keywords: [String]
    /// Lexicon concept → weight.
    public var concepts: [String: Double]
    /// Lowercased intent paraphrases from the model, like "can't make it".
    public var paraphrases: [String]
    /// The model's keywords as it wrote them (sanitized), for the embedding document.
    public var modelKeywords: [String]
    public var source: MeaningCardSource
    public var createdAt: Date
    /// Sentence embedding of `MeaningCardBuilder.embeddingDocument(for:card:)`; nil until
    /// computed, and cleared whenever the description changes.
    public var embedding: MeaningEmbedding?

    public init(
        snippetID: UUID,
        fingerprint: String,
        summary: String,
        titleKeywords: [String],
        keywords: [String],
        concepts: [String: Double],
        paraphrases: [String] = [],
        modelKeywords: [String] = [],
        source: MeaningCardSource,
        createdAt: Date = Date(),
        embedding: MeaningEmbedding? = nil
    ) {
        self.snippetID = snippetID
        self.fingerprint = fingerprint
        self.summary = summary
        self.titleKeywords = titleKeywords
        self.keywords = keywords
        self.concepts = concepts
        self.paraphrases = paraphrases
        self.modelKeywords = modelKeywords
        self.source = source
        self.createdAt = createdAt
        self.embedding = embedding
    }
}

/// A unit-length sentence embedding and the model that produced it. Encoded as the model name
/// and base64 little-endian Float32 values.
public struct MeaningEmbedding: Codable, Equatable, Sendable {
    public var model: String
    public var vector: [Float]

    public init(model: String, vector: [Float]) {
        self.model = model
        self.vector = vector
    }

    /// Cosine similarity with another unit-length vector of the same size; 0 otherwise.
    public func similarity(to other: [Float]) -> Float {
        guard vector.count == other.count else { return 0 }
        var sum: Float = 0
        for index in vector.indices {
            sum += vector[index] * other[index]
        }
        return sum
    }

    private enum CodingKeys: String, CodingKey {
        case model
        case vector
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        model = try container.decode(String.self, forKey: .model)
        let data = try container.decode(Data.self, forKey: .vector)
        guard data.count % 4 == 0 else {
            throw DecodingError.dataCorruptedError(forKey: .vector, in: container, debugDescription: "Not Float32 values")
        }
        var vector: [Float] = []
        vector.reserveCapacity(data.count / 4)
        data.withUnsafeBytes { buffer in
            for offset in stride(from: 0, to: buffer.count, by: 4) {
                let bits = buffer.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
                vector.append(Float(bitPattern: UInt32(littleEndian: bits)))
            }
        }
        self.vector = vector
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(model, forKey: .model)
        var data = Data(capacity: vector.count * 4)
        for value in vector {
            withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) }
        }
        try container.encode(data, forKey: .vector)
    }
}

public enum MeaningCardBuilder {
    /// Bump when card building changes so every stored card is rebuilt.
    public static let version = 2
    public static let maximumSummaryWords = 8

    /// A stable content fingerprint (FNV-1a over title, body, and triggers). `Hasher` is seeded
    /// per process, so it cannot be persisted.
    public static func fingerprint(for snippet: Snippet) -> String {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        func mix(_ text: String) {
            for byte in text.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x0000_0100_0000_01B3
            }
            hash ^= 0x1F
            hash = hash &* 0x0000_0100_0000_01B3
        }
        mix("v\(version)")
        mix(snippet.title)
        mix(snippet.markdown)
        for trigger in snippet.triggers {
            mix(trigger.value)
        }
        return String(hash, radix: 16)
    }

    /// Snippets from team channels, or with a field marked `sensitive`, are only indexed when
    /// Settings → AI → "Index sensitive channels for search" is on.
    public static func isSensitive(_ snippet: Snippet, library: JanusLibrary) -> Bool {
        let channelID = LibraryChannelService.channelID(for: snippet)
        if library.manifest.channels.first(where: { $0.id == channelID })?.kind == .team {
            return true
        }
        return TemplateParser.formFields(in: snippet.markdown).contains(where: \.isSensitive)
    }

    /// Only trusted, non-action snippets get a meaning card.
    public static func isIndexable(_ snippet: Snippet, library: JanusLibrary, includeSensitive: Bool) -> Bool {
        guard snippet.trust == .trusted, snippet.insertionMode != .action else { return false }
        return includeSensitive || !isSensitive(snippet, library: library)
    }

    public static func deterministicCard(for snippet: Snippet, now: Date = Date()) -> MeaningCard {
        let title = TextLemmatizer.analyze(snippet.title, maxCharacters: 240)
        let body = TextLemmatizer.analyze(snippet.markdown, maxCharacters: 4_000)

        var concepts: [String: Double] = [:]
        for (concept, hits) in SemanticLexicon.concepts(in: title) {
            concepts[concept, default: 0] += hits * 3
        }
        for (concept, hits) in SemanticLexicon.concepts(in: body) {
            concepts[concept, default: 0] += min(hits, 3)
        }

        let titleKeywords = title.terms.filter { $0.count >= 2 }
        var keywords: [String] = []
        var seen = Set(titleKeywords)
        for term in body.terms where term.count >= 2 && seen.insert(term).inserted {
            keywords.append(term)
            if keywords.count >= 80 { break }
        }

        return MeaningCard(
            snippetID: snippet.id,
            fingerprint: fingerprint(for: snippet),
            summary: SemanticLexicon.gloss(for: concepts) ?? fallbackSummary(title: snippet.title),
            titleKeywords: titleKeywords,
            keywords: keywords,
            concepts: concepts,
            source: .keywords,
            createdAt: now
        )
    }

    /// Merges a model description and keywords into `card`. Returns nil when the description
    /// fails validation; the keyword card stays in place then.
    public static func refinedCard(
        _ card: MeaningCard,
        description: String,
        keywords rawKeywords: [String],
        now: Date = Date()
    ) -> MeaningCard? {
        guard let summary = sanitizedDescription(description) else { return nil }
        let keywords = sanitizedKeywords(rawKeywords)

        var refined = card
        refined.summary = summary
        refined.source = .onDeviceModel
        refined.createdAt = now
        refined.paraphrases = keywords.filter { $0.contains(" ") }
        refined.modelKeywords = keywords
        // The embedding described the old card.
        refined.embedding = nil

        let extra = TextLemmatizer.analyze(([summary] + keywords).joined(separator: ". "), maxCharacters: 1_000)
        var seen = Set(refined.titleKeywords + refined.keywords)
        for term in extra.terms where seen.insert(term).inserted {
            refined.keywords.append(term)
        }
        for (concept, hits) in SemanticLexicon.concepts(in: extra) {
            refined.concepts[concept, default: 0] += min(hits, 2) * 2
        }
        return refined
    }

    /// One line, no template syntax or links, at most eight words and 64 characters.
    public static func sanitizedDescription(_ raw: String) -> String? {
        var text = raw
            .replacingOccurrences(of: #"[\r\n\t]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’`*.:;!"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty,
              !text.contains("{{"),
              !text.contains("://"),
              text.range(of: #"[<>\\]"#, options: .regularExpression) == nil
        else { return nil }

        for prefix in ["means:", "related:", "description:"] where text.lowercased().hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        let words = text.split(separator: " ").prefix(maximumSummaryWords)
        text = words.joined(separator: " ")
        if text.count > 64 {
            text = String(text.prefix(64)).trimmingCharacters(in: .whitespaces)
        }
        guard let first = text.first, first.isLetter || first.isNumber else { return nil }
        // Descriptions read as phrases ("decline or move a meeting"); keep acronyms like "PR".
        if text.count > 1, let second = text.dropFirst().first, second.isLowercase {
            text = first.lowercased() + text.dropFirst()
        }
        return text
    }

    /// At most ten short keywords or phrases of letters, digits, spaces, apostrophes, and hyphens.
    public static func sanitizedKeywords(_ raw: [String]) -> [String] {
        var result: [String] = []
        for value in raw {
            let keyword = value
                .lowercased()
                .replacingOccurrences(of: "\u{2019}", with: "'")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”`*.,;:!"))
            guard !keyword.isEmpty,
                  keyword.count <= 32,
                  keyword.split(separator: " ").count <= 4,
                  keyword.range(of: #"^[\p{L}\p{N}' \-]+$"#, options: .regularExpression) != nil,
                  !result.contains(keyword)
            else { continue }
            result.append(keyword)
            if result.count == 10 { break }
        }
        return result
    }

    /// The text a card's embedding is computed from: the title and body without template tags,
    /// then the model's description and keywords when the card has them. Retrieval benchmarks
    /// put the description last; leading with it ranked worse.
    public static func embeddingDocument(for snippet: Snippet, card: MeaningCard) -> String {
        let body = snippet.markdown.replacingOccurrences(of: #"\{\{[^}]*\}\}"#, with: " ", options: .regularExpression)
        var text = "\(snippet.title). \(body)"
        if card.source == .onDeviceModel {
            text += " Purpose: \(card.summary)."
            if !card.modelKeywords.isEmpty {
                text += " Keywords: \(card.modelKeywords.joined(separator: ", "))."
            }
        }
        let collapsed = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return String(collapsed.prefix(2_000))
    }

    static func fallbackSummary(title: String) -> String {
        let words = title
            .split(whereSeparator: { $0.isWhitespace })
            .prefix(maximumSummaryWords)
            .joined(separator: " ")
        let trimmed = words.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "untitled snippet" : trimmed.lowercased()
    }
}

// MARK: - Search

public enum MeaningMatchStrength: String, Codable, Sendable {
    /// Most of the query's intent matches: "Means: …".
    case means
    /// Part of the query matches: "Related: …".
    case related
}

public struct MeaningHit: Equatable, Sendable {
    public var snippetID: UUID
    public var score: Double
    public var coverage: Double
    public var strength: MeaningMatchStrength
    /// "Means: decline or move a meeting" or "Related: meeting follow-up".
    public var reason: String

    public init(snippetID: UUID, score: Double, coverage: Double, strength: MeaningMatchStrength, reason: String) {
        self.snippetID = snippetID
        self.score = score
        self.coverage = coverage
        self.strength = strength
        self.reason = reason
    }
}

/// A query analyzed once and matched against many cards.
public struct MeaningQuery: Equatable, Sendable {
    public var text: String
    public var concepts: Set<String>
    /// Content terms not explained by a concept, like "obsidian" or "invoice123".
    public var freeTerms: [[String]]
    public var normalized: String

    public var isEmpty: Bool {
        concepts.isEmpty && freeTerms.isEmpty
    }

    /// Stable across wording: "politely decline a meeting" and "decline meeting" share a key,
    /// so a dismissed result stays dismissed for both. A query of only short or common words
    /// (embedding search still answers those) falls back to its normalized text.
    public var dismissalKey: String {
        let conceptKeys = concepts.sorted().map { "c:\($0)" }
        let termKeys = freeTerms.compactMap(\.first).sorted().map { "t:\($0)" }
        let key = (conceptKeys + termKeys).joined(separator: "|")
        guard key.isEmpty else { return key }
        let text = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "" : "q:\(text)"
    }
}

public enum MeaningSearch {
    public static let minimumScore = 1.0

    /// A matched concept's weight: intents count more than topics, and a concept in the title
    /// (card weight 3 or more) more than one only mentioned in the body.
    static func contribution(of concept: String, weight: Double) -> Double {
        let isIntent = SemanticLexicon.intentConcepts.contains(concept)
        if weight >= 3 {
            return isIntent ? 4 : 3
        }
        return isIntent ? 2.5 : 1.5
    }

    public static func prepare(_ text: String) -> MeaningQuery {
        let analysis = TextLemmatizer.analyze(text, maxCharacters: 300)
        let concepts = Set(SemanticLexicon.concepts(in: analysis).keys)
        let covered = SemanticLexicon.conceptTerms(in: analysis)
        let freeTerms = analysis.wordForms.filter { forms in
            !forms.contains(where: covered.contains) && (forms.first?.count ?? 0) >= 3
        }
        return MeaningQuery(text: text, concepts: concepts, freeTerms: freeTerms, normalized: analysis.normalized)
    }

    /// Cards that match `query`, best first. Callers filter by trust and scope before calling.
    public static func search(_ query: MeaningQuery, cards: [MeaningCard], limit: Int = 6) -> [MeaningHit] {
        guard !query.isEmpty, limit > 0 else { return [] }
        let units = Double(query.concepts.count + query.freeTerms.count)
        let paddedQuery = " \(query.normalized) "

        let weighted = cards.compactMap { card -> (hit: MeaningHit, weight: Double)? in
            var score = 0.0
            var matchedUnits = 0.0
            // How central the matched concepts are to the card; breaks score ties.
            let centrality = query.concepts.reduce(0.0) { $0 + (card.concepts[$1] ?? 0) }

            for concept in query.concepts {
                if let weight = card.concepts[concept], weight > 0 {
                    score += contribution(of: concept, weight: weight)
                    matchedUnits += 1
                } else if let weight = SemanticLexicon.relatedConcepts[concept]?
                    .compactMap({ card.concepts[$0] })
                    .max(), weight > 0 {
                    score += contribution(of: concept, weight: weight) / 2
                    matchedUnits += 0.5
                }
            }

            let titleTerms = Set(card.titleKeywords)
            let bodyTerms = Set(card.keywords)
            let paraphraseWords = Set(card.paraphrases.flatMap { $0.split(separator: " ").map(String.init) })
            for forms in query.freeTerms {
                if forms.contains(where: titleTerms.contains) {
                    score += 1.5
                    matchedUnits += 1
                } else if forms.contains(where: bodyTerms.contains) || forms.contains(where: paraphraseWords.contains) {
                    score += 1
                    matchedUnits += 1
                }
            }

            for phrase in card.paraphrases where phrase.contains(" ") && paddedQuery.contains(" \(phrase) ") {
                score += 2
            }

            guard score >= minimumScore else { return nil }
            let coverage = units > 0 ? min(1, matchedUnits / units) : 0
            let strength: MeaningMatchStrength = coverage >= 0.75 && score >= 2.5 ? .means : .related
            let label = strength == .means ? "Means" : "Related"
            let hit = MeaningHit(
                snippetID: card.snippetID,
                score: score,
                coverage: coverage,
                strength: strength,
                reason: "\(label): \(card.summary)"
            )
            return (hit, centrality)
        }

        // Keep results close to the best one; a stray body word should not pad the list.
        let cutoff = max(minimumScore, (weighted.map(\.hit.score).max() ?? 0) * 0.4)
        return weighted
            .filter { $0.hit.score >= cutoff }
            .sorted { lhs, rhs in
                if lhs.hit.score != rhs.hit.score { return lhs.hit.score > rhs.hit.score }
                if lhs.hit.coverage != rhs.hit.coverage { return lhs.hit.coverage > rhs.hit.coverage }
                if lhs.weight != rhs.weight { return lhs.weight > rhs.weight }
                return lhs.hit.snippetID.uuidString < rhs.hit.snippetID.uuidString
            }
            .prefix(limit)
            .map(\.hit)
    }
}

/// Ranks meaning cards by sentence-embedding similarity to the query. Thresholds come from a
/// retrieval benchmark of 60 natural-language queries over 183 snippets (all-MiniLM-L6-v2 over
/// text plus on-device descriptions: 83% top-1, 92% top-3, against 63% / 73% for lemma overlap).
public enum MeaningEmbeddingSearch {
    /// Below this, a result is noise. Keeps 83% of true matches; one of eight unrelated
    /// queries still shows a result.
    public static let minimumSimilarity: Float = 0.30
    /// Only results this close to the best one are shown (about two results per query instead
    /// of three, losing no true matches).
    public static let relativeMargin: Float = 0.15
    /// "Means: …" at or above this, "Related: …" below; a true match's median is about 0.45.
    public static let meansSimilarity: Float = 0.45
    /// Shorter queries embed poorly; lemma search answers them instead.
    public static let minimumQueryLength = 3

    /// Cards embedded by `query.model` that match, best first.
    public static func search(_ query: MeaningEmbedding, cards: [MeaningCard], limit: Int = 6) -> [MeaningHit] {
        guard limit > 0 else { return [] }
        let scored = cards.compactMap { card -> (card: MeaningCard, similarity: Float)? in
            guard let embedding = card.embedding, embedding.model == query.model else { return nil }
            let similarity = embedding.similarity(to: query.vector)
            return similarity >= minimumSimilarity ? (card, similarity) : nil
        }
        guard let best = scored.map(\.similarity).max() else { return [] }
        return scored
            .filter { $0.similarity >= best - relativeMargin }
            .sorted { lhs, rhs in
                if lhs.similarity != rhs.similarity { return lhs.similarity > rhs.similarity }
                return lhs.card.snippetID.uuidString < rhs.card.snippetID.uuidString
            }
            .prefix(limit)
            .map { card, similarity in
                let strength: MeaningMatchStrength = similarity >= meansSimilarity ? .means : .related
                return MeaningHit(
                    snippetID: card.snippetID,
                    score: Double(similarity),
                    coverage: Double(similarity),
                    strength: strength,
                    reason: "\(strength == .means ? "Means" : "Related"): \(card.summary)"
                )
            }
    }
}

// MARK: - Persistence

/// The on-disk meaning index: `index.json` in a directory the app owns
/// (`~/Library/Application Support/Janus/SemanticIndex/`). Rebuildable and removable.
public enum MeaningIndexStore {
    public static let fileName = "index.json"

    private struct IndexFile: Codable {
        var version: Int
        var cards: [MeaningCard]
    }

    /// Cards on disk, or an empty index when the file is missing, unreadable, or from another
    /// card version.
    public static func load(from directory: URL) -> [UUID: MeaningCard] {
        let url = directory.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder.meaningIndex.decode(IndexFile.self, from: data),
              file.version == MeaningCardBuilder.version
        else { return [:] }
        return Dictionary(file.cards.map { ($0.snippetID, $0) }, uniquingKeysWith: { _, last in last })
    }

    public static func save(_ cards: [MeaningCard], to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = IndexFile(
            version: MeaningCardBuilder.version,
            cards: cards.sorted { $0.snippetID.uuidString < $1.snippetID.uuidString }
        )
        let data = try JSONEncoder.meaningIndex.encode(file)
        try data.write(to: directory.appendingPathComponent(fileName), options: [.atomic])
    }

    public static func delete(at directory: URL) throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }

    /// Keeps cards that still describe an indexable snippet with the same content, and reports
    /// which snippets need a new card.
    public static func reconcile(
        cards: [UUID: MeaningCard],
        library: JanusLibrary,
        includeSensitive: Bool
    ) -> (kept: [UUID: MeaningCard], stale: [Snippet]) {
        var kept: [UUID: MeaningCard] = [:]
        var stale: [Snippet] = []
        for snippet in library.snippets where MeaningCardBuilder.isIndexable(snippet, library: library, includeSensitive: includeSensitive) {
            if let card = cards[snippet.id], card.fingerprint == MeaningCardBuilder.fingerprint(for: snippet) {
                kept[snippet.id] = card
            } else {
                stale.append(snippet)
            }
        }
        return (kept, stale)
    }
}

/// Meaning results the user dismissed, per query intent. Stored beside the index but kept when
/// the index is deleted.
public struct SemanticDismissals: Codable, Equatable, Sendable {
    public var snippetIDsByQuery: [String: [UUID]]

    public init(snippetIDsByQuery: [String: [UUID]] = [:]) {
        self.snippetIDsByQuery = snippetIDsByQuery
    }

    public func isDismissed(_ snippetID: UUID, for query: MeaningQuery) -> Bool {
        snippetIDsByQuery[query.dismissalKey]?.contains(snippetID) == true
    }

    public mutating func dismiss(_ snippetID: UUID, for query: MeaningQuery) {
        let key = query.dismissalKey
        guard !key.isEmpty else { return }
        var ids = snippetIDsByQuery[key] ?? []
        if !ids.contains(snippetID) {
            ids.append(snippetID)
        }
        snippetIDsByQuery[key] = ids
    }

    /// Drops dismissals for snippets that no longer exist.
    public mutating func prune(keeping snippetIDs: Set<UUID>) {
        snippetIDsByQuery = snippetIDsByQuery.compactMapValues { ids in
            let kept = ids.filter(snippetIDs.contains)
            return kept.isEmpty ? nil : kept
        }
    }
}

private extension JSONEncoder {
    static var meaningIndex: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var meaningIndex: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
