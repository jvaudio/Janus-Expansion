import Foundation

// MARK: - Model

/// A number, duration, amount, percentage, or date mentioned in a snippet, with the words
/// around it. "within 14 days" is `duration` with qualifier "within" and value 20 160 minutes.
public struct QuantityMention: Codable, Equatable, Hashable, Sendable {
    public enum Dimension: String, Codable, Sendable {
        case duration
        case money
        case percent
        case date
        case time
        case count
    }

    /// The words as written, for example "within 14 days".
    public var phrase: String
    public var dimension: Dimension
    /// "within", "after", "up to", or "" when nothing qualifies the number.
    public var qualifier: String
    /// Durations in minutes, money in currency units, dates as month × 100 + day, times in
    /// minutes after midnight, counts as-is.
    public var value: Double
    /// Currency or counted noun, so "$25" and "25 seats" never compare.
    public var unit: String

    public init(phrase: String, dimension: Dimension, qualifier: String, value: Double, unit: String = "") {
        self.phrase = phrase
        self.dimension = dimension
        self.qualifier = qualifier
        self.value = value
        self.unit = unit
    }

    var slotKey: String {
        "\(dimension.rawValue)|\(unit)|\(qualifier)"
    }

    var dimensionKey: String {
        "\(dimension.rawValue)|\(unit)"
    }
}

public struct QuantityMismatch: Codable, Equatable, Hashable, Sendable {
    public var first: QuantityMention
    public var second: QuantityMention

    public init(first: QuantityMention, second: QuantityMention) {
        self.first = first
        self.second = second
    }
}

public enum SimilarSnippetPairKind: String, Codable, Sendable {
    /// Different words, same meaning.
    case meaningMatch
    /// Similar wording, but a different number, duration, amount, or date.
    case inconsistent
}

/// Two snippets that say the same thing, or nearly the same thing with a different promise.
public struct SimilarSnippetPair: Codable, Equatable, Identifiable, Sendable {
    /// Stable for the pair: `similar:<lower UUID>|<higher UUID>`.
    public var id: String
    public var firstID: UUID
    public var secondID: UUID
    /// 0…1 lexical and structural similarity, with numbers masked.
    public var score: Double
    public var kind: SimilarSnippetPairKind
    public var mismatches: [QuantityMismatch]

    public init(id: String, firstID: UUID, secondID: UUID, score: Double, kind: SimilarSnippetPairKind, mismatches: [QuantityMismatch]) {
        self.id = id
        self.firstID = firstID
        self.secondID = secondID
        self.score = score
        self.kind = kind
        self.mismatches = mismatches
    }

    public var percent: Int {
        Int((score * 100).rounded())
    }

    /// Settings key recorded when the user keeps both snippets.
    public var keepBothDecisionID: String { "similar-keep:\(pairKey)" }
    /// Settings key recorded when the user marks the snippets as intentional variants.
    public var variantsDecisionID: String { "similar-variants:\(pairKey)" }

    private var pairKey: String {
        String(id.dropFirst("similar:".count))
    }
}

/// Tags and a folder proposed for one untagged snippet, accepted or skipped individually.
public struct TagFolderSuggestion: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var snippetID: UUID
    public var tagIDs: [UUID]
    /// Tags that don't exist yet; accepting creates them.
    public var newTagNames: [String]
    public var folderID: UUID?
    public var reason: String

    public init(id: String, snippetID: UUID, tagIDs: [UUID], newTagNames: [String], folderID: UUID?, reason: String) {
        self.id = id
        self.snippetID = snippetID
        self.tagIDs = tagIDs
        self.newTagNames = newTagNames
        self.folderID = folderID
        self.reason = reason
    }

    /// Settings key recorded when the user skips this suggestion.
    public var skipDecisionID: String { "tag-suggestion:\(snippetID.uuidString)" }
}

/// One run of a word-level comparison between two texts.
public struct WordDiffSegment: Equatable, Sendable {
    public enum Operation: Equatable, Sendable {
        case equal
        /// Only in the first text.
        case removed
        /// Only in the second text.
        case added
    }

    public var text: String
    public var operation: Operation

    public init(text: String, operation: Operation) {
        self.text = text
        self.operation = operation
    }
}

// MARK: - Service

/// Deterministic library maintenance: finds snippets that say the same thing in different words,
/// flags similar snippets that make different promises, and proposes tags and folders from what
/// each snippet says. Everything is lexical and structural (normalized, stemmed text, TF-IDF,
/// character trigrams, and template-field overlap) so results are explainable and repeatable.
/// Nothing here changes the library.
public enum LibrarySimilarityService {
    /// At or above this score two snippets are reported as a meaning match.
    public static let meaningMatchThreshold = 0.60
    /// At or above this score, with a differing quantity, two snippets are reported as inconsistent.
    public static let inconsistencyThreshold = 0.50

    // MARK: Pairs

    public static func similarPairs(in library: JanusLibrary) -> [SimilarSnippetPair] {
        let eligible = library.snippets.filter(isEligible)
        guard eligible.count > 1 else { return [] }

        let features = eligible.map { SnippetFeatures(text: $0.markdown) }
        let corpus = Corpus(documents: features.map(\.terms))
        let vectors = features.map { corpus.vector(for: $0.terms) }
        let variantGroups = library.manifest.choiceGroups.map { Set($0.memberIDs) }

        var pairs: [SimilarSnippetPair] = []
        for (leftIndex, rightIndex) in corpus.candidatePairs() {
            let left = eligible[leftIndex]
            let right = eligible[rightIndex]
            guard features[leftIndex].exactKey != features[rightIndex].exactKey else { continue }
            if variantGroups.contains(where: { $0.contains(left.id) && $0.contains(right.id) }) { continue }

            let score = similarity(
                features[leftIndex], vectors[leftIndex],
                features[rightIndex], vectors[rightIndex]
            )
            guard score >= inconsistencyThreshold else { continue }

            let ordered = orderedPair(left, right, library: library)
            let firstFeatures = ordered.0.id == left.id ? features[leftIndex] : features[rightIndex]
            let secondFeatures = ordered.0.id == left.id ? features[rightIndex] : features[leftIndex]
            let mismatches = quantityMismatches(firstFeatures.quantities, secondFeatures.quantities)

            let kind: SimilarSnippetPairKind
            if !mismatches.isEmpty {
                kind = .inconsistent
            } else if score >= meaningMatchThreshold {
                kind = .meaningMatch
            } else {
                continue
            }
            pairs.append(SimilarSnippetPair(
                id: pairID(ordered.0.id, ordered.1.id),
                firstID: ordered.0.id,
                secondID: ordered.1.id,
                score: min(score, 0.99),
                kind: kind,
                mismatches: mismatches
            ))
        }

        return pairs.sorted { left, right in
            if left.kind != right.kind { return left.kind == .inconsistent }
            if left.score != right.score { return left.score > right.score }
            return left.id < right.id
        }
    }

    /// Similarity of two texts on their own, 0…1. Numbers are masked, so "within 14 days" and
    /// "within 30 days" read the same here; `quantityMismatches` tells them apart.
    public static func similarity(_ first: String, _ second: String) -> Double {
        let left = SnippetFeatures(text: first)
        let right = SnippetFeatures(text: second)
        let corpus = Corpus(documents: [left.terms, right.terms])
        return similarity(left, corpus.vector(for: left.terms), right, corpus.vector(for: right.terms))
    }

    public static func pairID(_ first: UUID, _ second: UUID) -> String {
        let ids = [first.uuidString, second.uuidString].sorted()
        return "similar:\(ids[0])|\(ids[1])"
    }

    static func isEligible(_ snippet: Snippet) -> Bool {
        snippet.builtInKind == nil
            && snippet.insertionMode != .action
            && snippet.action == nil
            && SimilarityText.contentLemmas(SimilarityText.plain(snippet.markdown).text).count >= 3
    }

    /// The writable (Personal) snippet first, so the other one is the "owner" to open.
    private static func orderedPair(_ left: Snippet, _ right: Snippet, library: JanusLibrary) -> (Snippet, Snippet) {
        let leftShared = isShared(left, library: library)
        let rightShared = isShared(right, library: library)
        if leftShared != rightShared {
            return leftShared ? (right, left) : (left, right)
        }
        let leftTitle = left.title.localizedLowercase
        let rightTitle = right.title.localizedLowercase
        if leftTitle != rightTitle { return leftTitle < rightTitle ? (left, right) : (right, left) }
        return left.id.uuidString < right.id.uuidString ? (left, right) : (right, left)
    }

    static func isShared(_ snippet: Snippet, library: JanusLibrary) -> Bool {
        if snippet.packageProvenance != nil { return true }
        guard let channelID = snippet.channelID else { return false }
        return channelID != LibraryChannel.personal.id
    }

    private static func similarity(
        _ left: SnippetFeatures, _ leftVector: [String: Double],
        _ right: SnippetFeatures, _ rightVector: [String: Double]
    ) -> Double {
        let cosine = cosineSimilarity(leftVector, rightVector)
        let trigram = dice(left.trigrams, right.trigrams)
        let jaccard = jaccardSimilarity(Set(left.lemmas), Set(right.lemmas))
        let structure = jaccardSimilarity(left.directives, right.directives, emptyValue: 1)
        let shorter = Double(min(left.lemmas.count, right.lemmas.count))
        let longer = Double(max(left.lemmas.count, right.lemmas.count))
        let lengthRatio = longer == 0 ? 0 : shorter / longer

        let blended = 0.50 * cosine + 0.25 * trigram + 0.15 * jaccard + 0.10 * structure
        return blended * (0.75 + 0.25 * lengthRatio)
    }

    // MARK: Quantities

    /// Numbers, durations, amounts, percentages, dates, and times mentioned in `text`.
    public static func quantities(in text: String) -> [QuantityMention] {
        QuantityExtractor.mentions(in: SimilarityText.plain(text).text)
    }

    /// Mentions that fill the same slot (same kind and qualifier) with different values.
    public static func quantityMismatches(_ first: [QuantityMention], _ second: [QuantityMention]) -> [QuantityMismatch] {
        var mismatches: [QuantityMismatch] = []
        var usedSecond = Set<Int>()

        for mention in first {
            let sameSlot = second.enumerated().filter { $0.element.slotKey == mention.slotKey }
            guard !sameSlot.isEmpty else { continue }
            if sameSlot.contains(where: { $0.element.value == mention.value }) { continue }
            if let match = sameSlot.first(where: { !usedSecond.contains($0.offset) }) {
                usedSecond.insert(match.offset)
                mismatches.append(QuantityMismatch(first: mention, second: match.element))
            }
        }

        // One mention of a kind on each side ("in 14 days" vs "within 30 days") also counts.
        let firstByDimension = Dictionary(grouping: first, by: \.dimensionKey)
        let secondByDimension = Dictionary(grouping: second, by: \.dimensionKey)
        for (key, mentions) in firstByDimension {
            guard mentions.count == 1, let others = secondByDimension[key], others.count == 1 else { continue }
            let mention = mentions[0]
            let other = others[0]
            guard mention.value != other.value,
                  !mismatches.contains(where: { $0.first == mention || $0.second == other })
            else { continue }
            mismatches.append(QuantityMismatch(first: mention, second: other))
        }
        return mismatches
    }

    // MARK: Tags and folders

    /// Proposed tags and a folder for each untagged Personal snippet, from its words and the
    /// snippets already filed under each tag or folder.
    public static func tagAndFolderSuggestions(in library: JanusLibrary) -> [TagFolderSuggestion] {
        let candidates = library.snippets.filter { snippet in
            snippet.tagIDs.isEmpty
                && snippet.builtInKind == nil
                && snippet.insertionMode != .action
                && !isShared(snippet, library: library)
        }
        guard !candidates.isEmpty else { return [] }

        let allFeatures = Dictionary(library.snippets.map {
            ($0.id, SnippetFeatures(text: $0.title + "\n" + $0.markdown))
        }, uniquingKeysWith: { first, _ in first })
        // Unigram vectors: tags group snippets by topic words, not by phrasing.
        let unigrams = allFeatures.mapValues { features in features.terms.filter { !$0.key.contains(" ") } }
        let corpus = Corpus(documents: library.snippets.compactMap { unigrams[$0.id] })
        let vectors = unigrams.mapValues { corpus.vector(for: $0) }

        /// The closest filed snippet: its cosine and how many content words it shares.
        func nearest(among ids: [UUID], to vector: [String: Double], excluding excluded: UUID) -> (score: Double, shared: Int) {
            var best = (score: 0.0, shared: 0)
            for id in ids where id != excluded {
                guard let other = vectors[id] else { continue }
                let score = cosineSimilarity(vector, other)
                if score > best.score {
                    best = (score, Set(vector.keys).intersection(other.keys).count)
                }
            }
            return best
        }

        func qualifies(_ match: (score: Double, shared: Int)) -> Bool {
            match.score >= 0.18 && match.shared >= 2
        }

        let tagMembers = Dictionary(grouping: library.snippets.flatMap { snippet in snippet.tagIDs.map { ($0, snippet.id) } }, by: \.0)
            .mapValues { $0.map(\.1) }
        let folderMembers = Dictionary(grouping: library.snippets.compactMap { snippet in snippet.folderID.map { ($0, snippet.id) } }, by: \.0)
            .mapValues { $0.map(\.1) }

        var suggestions: [TagFolderSuggestion] = []
        for snippet in candidates {
            guard let features = allFeatures[snippet.id], let vector = vectors[snippet.id], features.lemmas.count >= 2 else { continue }
            let lemmaSet = Set(features.lemmas)

            var tagScores: [(tag: SnippetTag, score: Double, word: String?)] = []
            for tag in library.manifest.tags {
                let nameLemmas = SimilarityText.contentLemmas(tag.name)
                let hit = nameLemmas.first { lemmaSet.contains($0) }
                let match = nearest(among: tagMembers[tag.id] ?? [], to: vector, excluding: snippet.id)
                let score = max(hit == nil ? 0 : 0.5, qualifies(match) ? match.score : 0)
                if score > 0 {
                    tagScores.append((tag, score, hit.map { SimilarityText.displayWord(for: $0, in: snippet.title + " " + snippet.markdown) }))
                }
            }
            tagScores.sort { $0.score > $1.score }
            let tags = Array(tagScores.prefix(2))

            var newTags: [String] = []
            var newTagEvidence: [String] = []
            if tags.isEmpty {
                for category in TagTaxonomy.categories {
                    let hits = category.keywords.filter { lemmaSet.contains($0) }
                    guard hits.count >= 2 else { continue }
                    if library.manifest.tags.contains(where: { $0.name.caseInsensitiveCompare(category.name) == .orderedSame }) { continue }
                    newTags.append(category.name)
                    newTagEvidence = hits.prefix(2).map { SimilarityText.displayWord(for: $0, in: snippet.title + " " + snippet.markdown) }
                    break
                }
            }

            var folder: (SnippetFolder, Double)?
            if snippet.folderID == nil {
                for candidate in library.manifest.folders {
                    let nameLemmas = SimilarityText.contentLemmas(candidate.name)
                    let hit = nameLemmas.contains { lemmaSet.contains($0) }
                    let match = nearest(among: folderMembers[candidate.id] ?? [], to: vector, excluding: snippet.id)
                    let score = max(hit ? 0.5 : 0, qualifies(match) ? match.score : 0)
                    if score > 0, score > (folder?.1 ?? 0) {
                        folder = (candidate, score)
                    }
                }
            }

            guard !tags.isEmpty || !newTags.isEmpty || folder != nil else { continue }

            let reason: String
            if let word = tags.first?.word {
                reason = "Mentions “\(word)”"
            } else if let tag = tags.first {
                reason = "Reads like other snippets tagged \(tag.tag.name)"
            } else if !newTagEvidence.isEmpty {
                reason = "Mentions " + newTagEvidence.map { "“\($0)”" }.joined(separator: " and ")
            } else if let folder {
                reason = "Reads like other snippets in \(folder.0.name)"
            } else {
                reason = ""
            }

            suggestions.append(TagFolderSuggestion(
                id: "tag-suggestion:\(snippet.id.uuidString)",
                snippetID: snippet.id,
                tagIDs: tags.map(\.tag.id),
                newTagNames: newTags,
                folderID: folder?.0.id,
                reason: reason
            ))
        }
        return suggestions
    }

    /// Untagged Personal snippets that tag suggestions consider.
    public static func untaggedSnippetCount(in library: JanusLibrary) -> Int {
        library.snippets.filter { $0.tagIDs.isEmpty && $0.builtInKind == nil && $0.insertionMode != .action && !isShared($0, library: library) }.count
    }

    // MARK: Word diff

    /// A word-level comparison of two texts. Whitespace stays attached to the word before it.
    public static func wordDiff(_ first: String, _ second: String) -> [WordDiffSegment] {
        let left = wordTokens(first)
        let right = wordTokens(second)
        guard left.count <= 1_500, right.count <= 1_500 else {
            return [WordDiffSegment(text: first, operation: .removed), WordDiffSegment(text: second, operation: .added)]
        }

        let leftKeys = left.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let rightKeys = right.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let rows = left.count + 1
        let columns = right.count + 1
        var table = [Int](repeating: 0, count: rows * columns)
        if !left.isEmpty, !right.isEmpty {
            for i in stride(from: left.count - 1, through: 0, by: -1) {
                for j in stride(from: right.count - 1, through: 0, by: -1) {
                    table[i * columns + j] = leftKeys[i] == rightKeys[j]
                        ? table[(i + 1) * columns + j + 1] + 1
                        : max(table[(i + 1) * columns + j], table[i * columns + j + 1])
                }
            }
        }

        var segments: [WordDiffSegment] = []
        func append(_ text: String, _ operation: WordDiffSegment.Operation) {
            if let last = segments.last, last.operation == operation {
                segments[segments.count - 1].text += text
            } else {
                segments.append(WordDiffSegment(text: text, operation: operation))
            }
        }
        var i = 0
        var j = 0
        while i < left.count || j < right.count {
            if i < left.count, j < right.count, leftKeys[i] == rightKeys[j] {
                append(left[i], .equal)
                i += 1
                j += 1
            } else if j < right.count, i == left.count || table[i * columns + j + 1] >= table[(i + 1) * columns + j] {
                append(right[j], .added)
                j += 1
            } else {
                append(left[i], .removed)
                i += 1
            }
        }
        return segments
    }

    private static func wordTokens(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inWhitespace = false
        for character in text {
            if character.isWhitespace {
                current.append(character)
                inWhitespace = true
            } else {
                if inWhitespace, !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    tokens.append(current)
                    current = ""
                }
                inWhitespace = false
                current.append(character)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    // MARK: Math

    static func cosineSimilarity(_ left: [String: Double], _ right: [String: Double]) -> Double {
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        let (small, large) = left.count <= right.count ? (left, right) : (right, left)
        var dot = 0.0
        for (term, weight) in small {
            if let other = large[term] { dot += weight * other }
        }
        let leftNorm = sqrt(left.values.reduce(0) { $0 + $1 * $1 })
        let rightNorm = sqrt(right.values.reduce(0) { $0 + $1 * $1 })
        guard leftNorm > 0, rightNorm > 0 else { return 0 }
        return min(1, dot / (leftNorm * rightNorm))
    }

    static func jaccardSimilarity<T: Hashable>(_ left: Set<T>, _ right: Set<T>, emptyValue: Double = 0) -> Double {
        if left.isEmpty, right.isEmpty { return emptyValue }
        let union = left.union(right).count
        return union == 0 ? emptyValue : Double(left.intersection(right).count) / Double(union)
    }

    static func dice(_ left: Set<String>, _ right: Set<String>) -> Double {
        guard !left.isEmpty || !right.isEmpty else { return 0 }
        return 2 * Double(left.intersection(right).count) / Double(left.count + right.count)
    }
}

// MARK: - Features

struct SnippetFeatures {
    /// Content lemmas in order (stop words removed, numbers masked as `#`).
    var lemmas: [String]
    /// Lemmas plus adjacent-lemma bigrams, for TF-IDF.
    var terms: [String: Double]
    var trigrams: Set<String>
    /// Template directives, like `field:name` or `date`, for structural similarity.
    var directives: Set<String>
    var quantities: [QuantityMention]
    /// Normalized unmasked text, equal only for exact duplicates.
    var exactKey: String

    init(text: String) {
        let plain = SimilarityText.plain(text)
        let lemmas = SimilarityText.contentLemmas(plain.text, maskNumbers: true)
        self.lemmas = lemmas
        var terms: [String: Double] = [:]
        for lemma in lemmas where lemma != "#" {
            terms[lemma, default: 0] += 1
        }
        for index in lemmas.indices.dropLast() {
            terms["\(lemmas[index]) \(lemmas[index + 1])", default: 0] += 0.5
        }
        self.terms = terms
        self.trigrams = SimilarityText.trigrams(lemmas.joined(separator: " "))
        self.directives = Set(plain.directives)
        self.quantities = QuantityExtractor.mentions(in: plain.text)
        self.exactKey = SimilarityText.words(plain.text).joined(separator: " ")
    }
}

/// Inverse document frequencies over the compared snippets, and candidate pairs that share
/// enough distinctive terms to be worth scoring.
struct Corpus {
    var documents: [[String: Double]]
    var documentFrequency: [String: Int] = [:]

    init(documents: [[String: Double]]) {
        self.documents = documents
        for document in documents {
            for term in document.keys {
                documentFrequency[term, default: 0] += 1
            }
        }
    }

    func vector(for terms: [String: Double]) -> [String: Double] {
        let count = Double(documents.count)
        var vector: [String: Double] = [:]
        for (term, frequency) in terms {
            let df = Double(documentFrequency[term] ?? 0)
            let idf = log((count + 1) / (df + 1)) + 1
            vector[term] = (1 + log(frequency + 1)) * idf
        }
        return vector
    }

    func candidatePairs() -> [(Int, Int)] {
        if documents.count <= 300 {
            var pairs: [(Int, Int)] = []
            for i in documents.indices {
                for j in documents.indices where j > i {
                    pairs.append((i, j))
                }
            }
            return pairs
        }

        // Large libraries: only pairs sharing at least two terms that appear in fewer than a
        // quarter of the snippets.
        let limit = max(2, documents.count / 4)
        var postings: [String: [Int]] = [:]
        for (index, document) in documents.enumerated() {
            for term in document.keys where !term.contains(" ") && (documentFrequency[term] ?? 0) <= limit {
                postings[term, default: []].append(index)
            }
        }
        var shared: [Int: Int] = [:]
        for list in postings.values where list.count > 1 {
            for a in list.indices {
                for b in list.indices where b > a {
                    shared[list[a] * documents.count + list[b], default: 0] += 1
                }
            }
        }
        return shared.filter { $0.value >= 2 }
            .map { ($0.key / documents.count, $0.key % documents.count) }
            .sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }
    }
}

// MARK: - Text normalization

enum SimilarityText {
    struct Plain {
        var text: String
        var directives: [String]
    }

    /// Snippet text without template directives or Markdown punctuation.
    static func plain(_ markdown: String) -> Plain {
        var directives: [String] = []
        var output = ""
        var rest = markdown[...]
        while let start = rest.range(of: "{{") {
            output += rest[..<start.lowerBound]
            guard let end = rest[start.upperBound...].range(of: "}}") else {
                output += rest[start.lowerBound...]
                rest = ""
                break
            }
            let directive = rest[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespaces)
            directives.append(directiveSignature(directive))
            output += " "
            rest = rest[end.upperBound...]
        }
        output += rest
        output = output.replacingOccurrences(of: CursorHint.marker, with: " ")
        // [label](url) → label
        if let link = try? NSRegularExpression(pattern: #"\[([^\]]*)\]\([^)]*\)"#) {
            output = link.stringByReplacingMatches(in: output, range: NSRange(output.startIndex..., in: output), withTemplate: "$1")
        }
        output = String(output.map { "*_#>`~|".contains($0) ? " " : $0 })
        return Plain(text: output, directives: directives)
    }

    private static func directiveSignature(_ directive: String) -> String {
        let head = directive.split(whereSeparator: { $0 == "|" }).first.map(String.init) ?? directive
        if head.hasPrefix("#optional") || head.hasPrefix("/optional") {
            return "optional"
        }
        if let colon = head.firstIndex(of: ":") {
            let kind = head[..<colon]
            let id = head[head.index(after: colon)...].split(separator: ":").first.map(String.init) ?? ""
            switch kind {
            case "field", "choice", "multi", "check", "optional", "snippet":
                return "\(kind):\(id.lowercased())"
            default:
                return String(kind)
            }
        }
        return head.lowercased()
    }

    /// Lowercased, diacritic-folded words with contractions expanded.
    static func words(_ text: String) -> [String] {
        let folded = text
            .replacingOccurrences(of: "’", with: "'")
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var words: [String] = []
        var current = ""
        func flush() {
            guard !current.isEmpty else { return }
            words.append(contentsOf: expandContraction(current.trimmingCharacters(in: CharacterSet(charactersIn: "'"))))
            current = ""
        }
        for character in folded {
            if character.isLetter || character.isNumber || character == "'" {
                current.append(character)
            } else {
                flush()
            }
        }
        flush()
        return words.filter { !$0.isEmpty }
    }

    private static func expandContraction(_ word: String) -> [String] {
        switch word {
        case "can't", "cannot": return ["can", "not"]
        case "won't": return ["will", "not"]
        case "shan't": return ["shall", "not"]
        case "let's": return ["let", "us"]
        default: break
        }
        if word.hasSuffix("n't") { return [String(word.dropLast(3)), "not"] }
        for (suffix, expansion) in [("'re", "are"), ("'ll", "will"), ("'ve", "have"), ("'m", "am"), ("'d", "would")] where word.hasSuffix(suffix) {
            return [String(word.dropLast(suffix.count)), expansion]
        }
        if word.hasSuffix("'s") { return [String(word.dropLast(2))] }
        return [word.replacingOccurrences(of: "'", with: "")]
    }

    /// Stemmed content words, with synonyms folded together and stop words removed.
    static func contentLemmas(_ text: String, maskNumbers: Bool = false) -> [String] {
        words(text).compactMap { word in
            if word.contains(where: \.isNumber) {
                return maskNumbers ? "#" : nil
            }
            if spelledNumbers[word] != nil {
                return maskNumbers ? "#" : nil
            }
            let canonical = synonyms[word] ?? word
            guard canonical.count > 1, !stopWords.contains(canonical) else { return nil }
            return stem(canonical)
        }
    }

    /// The word in `text` whose stem is `lemma`, for readable explanations.
    static func displayWord(for lemma: String, in text: String) -> String {
        for word in words(text) where stem(synonyms[word] ?? word) == lemma {
            return word
        }
        return lemma
    }

    static func trigrams(_ text: String) -> Set<String> {
        let characters = Array(" \(text) ")
        guard characters.count >= 3 else { return [] }
        var result = Set<String>()
        for index in 0...(characters.count - 3) {
            result.insert(String(characters[index..<index + 3]))
        }
        return result
    }

    // MARK: Stemming

    /// A compact Porter-style stemmer. It only has to map the forms of a word to the same key.
    static func stem(_ word: String) -> String {
        if let irregular = irregulars[word] { return irregular }
        guard word.count > 3 else { return word }
        var w = word

        if w.hasSuffix("sses") {
            w.removeLast(2)
        } else if w.hasSuffix("ies"), w.count > 4 {
            w.removeLast(3)
            w += "i"
        } else if w.hasSuffix("s"), !w.hasSuffix("ss"), !w.hasSuffix("us"), !w.hasSuffix("is") {
            w.removeLast()
        }

        var removedInflection = false
        if w.hasSuffix("eed") {
            if w.count > 4 { w.removeLast() }
        } else if w.hasSuffix("ed"), hasVowel(w.dropLast(2)), w.count > 4 {
            w.removeLast(2)
            removedInflection = true
        } else if w.hasSuffix("ing"), hasVowel(w.dropLast(3)), w.count > 5 {
            w.removeLast(3)
            removedInflection = true
        }
        if removedInflection {
            if w.hasSuffix("at") || w.hasSuffix("bl") || w.hasSuffix("iz") {
                w += "e"
            } else if let last = w.last, let previous = w.dropLast().last, last == previous, !"lsz".contains(last), w.count > 3 {
                w.removeLast()
            }
        }

        if w.hasSuffix("y"), w.count > 3, hasVowel(w.dropLast()) {
            w.removeLast()
            w += "i"
        }

        for (suffix, replacement) in derivationalSuffixes where w.hasSuffix(suffix) && w.count - suffix.count >= 3 {
            w.removeLast(suffix.count)
            w += replacement
            break
        }

        if w.hasSuffix("e"), w.count > 4 {
            w.removeLast()
        }
        return w
    }

    private static func hasVowel(_ text: Substring) -> Bool {
        text.contains { "aeiouy".contains($0) }
    }

    private static let derivationalSuffixes: [(String, String)] = [
        ("ational", "ate"), ("tional", "tion"), ("ization", "ize"), ("ation", "ate"), ("fulness", "ful"),
        ("iveness", "ive"), ("ousness", "ous"), ("ously", "ous"), ("ively", "ive"), ("fully", "ful"),
        ("ement", ""), ("ment", ""), ("ness", ""), ("ably", "able"), ("ibly", "ible"), ("ally", "al"),
        ("li", "")
    ]

    private static let irregulars: [String: String] = [
        "went": "go", "gone": "go", "sent": "send", "made": "make", "got": "get", "gotten": "get",
        "gave": "give", "given": "give", "took": "take", "taken": "take", "came": "come",
        "thought": "think", "told": "tell", "said": "say", "met": "meet", "paid": "pay",
        "bought": "buy", "brought": "bring", "felt": "feel", "kept": "keep", "left": "leave",
        "found": "find", "held": "hold", "children": "child", "people": "person", "men": "man",
        "women": "woman", "ran": "run", "wrote": "write", "written": "write", "spoke": "speak",
        "spoken": "speak", "saw": "see", "seen": "see", "knew": "know", "known": "know",
        "understood": "understand", "began": "begin", "begun": "begin", "chose": "choose",
        "chosen": "choose", "sold": "sell", "built": "build", "lost": "lose", "won": "win"
    ]

    /// Common paraphrases in reusable text, folded to one word before stemming.
    static let synonyms: [String: String] = [
        "thanks": "thank", "thankful": "thank", "grateful": "thank", "appreciate": "thank", "appreciated": "thank",
        "attend": "join", "attending": "join", "joining": "join", "joined": "join",
        "meeting": "meet", "meetings": "meet", "sync": "meet",
        "postpone": "reschedule", "postponed": "reschedule", "rescheduled": "reschedule",
        "assist": "help", "assistance": "help", "support": "help",
        "buy": "purchase", "bought": "purchase", "purchased": "purchase",
        "forward": "send", "forwarded": "send", "email": "send", "emailed": "send",
        "query": "question", "inquiry": "question", "enquiry": "question", "questions": "question",
        "problem": "issue", "problems": "issue", "bug": "issue", "bugs": "issue",
        "fix": "resolve", "fixed": "resolve", "solve": "resolve", "solved": "resolve",
        "begin": "start", "commence": "start",
        "complete": "finish", "completed": "finish",
        "glad": "happy", "pleased": "happy", "delighted": "happy",
        "apologize": "sorry", "apologise": "sorry", "apologies": "sorry", "regret": "sorry",
        "asap": "soon", "shortly": "soon", "promptly": "soon",
        "invitation": "invite", "inviting": "invite", "invited": "invite",
        "availability": "available", "free": "available",
        "regards": "regard", "sincerely": "regard", "cheers": "regard",
        "hello": "hi", "hey": "hi", "dear": "hi",
        "attachment": "attach", "attached": "attach", "enclosed": "attach",
        "calendar": "schedule",
        "regrettably": "unfortunately",
        "ask": "request", "asked": "request", "requested": "request",
        "reimburse": "refund", "reimbursement": "refund", "refunds": "refund", "refunded": "refund",
        "receipt": "invoice", "bill": "invoice",
        "reply": "respond", "replied": "respond", "response": "respond", "respond": "respond"
    ]

    static let spelledNumbers: [String: Double] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20, "thirty": 30,
        "forty": 40, "fifty": 50, "sixty": 60, "ninety": 90, "hundred": 100
    ]

    static let stopWords: Set<String> = [
        "a", "an", "the", "and", "or", "but", "if", "then", "so", "to", "of", "in", "on", "at", "by", "for",
        "with", "from", "as", "is", "are", "was", "were", "be", "been", "being", "am", "i", "me", "my",
        "we", "us", "our", "ours", "you", "your", "yours", "he", "him", "his", "she", "her", "it", "its",
        "they", "them", "their", "this", "that", "these", "those", "there", "here", "will", "would",
        "shall", "should", "can", "could", "may", "might", "must", "do", "does", "did", "have", "has",
        "had", "not", "no", "just", "also", "very", "please", "all", "any", "some", "what", "which",
        "who", "whom", "how", "when", "where", "why", "into", "about", "up", "out", "over", "under",
        "again", "than", "too", "only", "own", "same", "other", "such", "each", "both", "few", "more",
        "most", "let", "get", "got", "im", "ive", "id", "youre", "were", "it's", "able", "via", "per",
        "within", "after", "before", "until", "any", "every", "there", "s", "t", "re", "ll", "ve", "d", "m"
    ]
}

// MARK: - Quantities

enum QuantityExtractor {
    private struct Token {
        var text: String
        var lower: String
        var range: Range<String.Index>
    }

    private static let durationUnits: [String: Double] = [
        "minute": 1, "minutes": 1, "min": 1, "mins": 1,
        "hour": 60, "hours": 60, "hr": 60, "hrs": 60,
        "day": 1_440, "days": 1_440,
        "week": 10_080, "weeks": 10_080, "wk": 10_080, "wks": 10_080,
        "month": 43_200, "months": 43_200,
        "year": 525_600, "years": 525_600, "yr": 525_600, "yrs": 525_600
    ]

    private static let currencyWords: [String: String] = [
        "dollar": "$", "dollars": "$", "usd": "$", "euro": "€", "euros": "€", "eur": "€",
        "pound": "£", "pounds": "£", "gbp": "£"
    ]

    private static let months: [String: Int] = [
        "jan": 1, "january": 1, "feb": 2, "february": 2, "mar": 3, "march": 3, "apr": 4, "april": 4,
        "may": 5, "jun": 6, "june": 6, "jul": 7, "july": 7, "aug": 8, "august": 8, "sep": 9, "sept": 9,
        "september": 9, "oct": 10, "october": 10, "nov": 11, "november": 11, "dec": 12, "december": 12
    ]

    private static let qualifiers: Set<String> = [
        "within", "in", "after", "before", "by", "under", "over", "for", "every", "each", "per",
        "about", "around", "than", "until", "on", "at", "from", "least", "most", "only", "extra"
    ]

    static func mentions(in text: String) -> [QuantityMention] {
        let tokens = tokenize(text)
        var mentions: [QuantityMention] = []
        var index = 0
        while index < tokens.count {
            let token = tokens[index]

            // "Sep 1" and "September 12th"
            // "may" is only a month when written "May".
            if let month = months[token.lower], index + 1 < tokens.count,
               let day = dayNumber(tokens[index + 1].lower), token.lower != "may" || token.text == "May" {
                let qualifier = qualifier(before: index, in: tokens)
                let start = qualifier.index ?? index
                mentions.append(QuantityMention(
                    phrase: String(text[tokens[start].range.lowerBound..<tokens[index + 1].range.upperBound]),
                    dimension: .date,
                    qualifier: qualifier.word,
                    value: Double(month * 100 + day)
                ))
                index += 2
                continue
            }

            guard let number = numericValue(token) else {
                index += 1
                continue
            }

            let qualifier = qualifier(before: index, in: tokens)
            let start = qualifier.index ?? index
            var end = index
            var dimension = QuantityMention.Dimension.count
            var value = number.value
            var unit = ""

            let next = index + 1 < tokens.count ? tokens[index + 1].lower : ""
            let afterNext = index + 2 < tokens.count ? tokens[index + 2].lower : ""

            if let currency = number.currency {
                dimension = .money
                unit = currency
            } else if number.isPercent || next == "percent" || next == "%" {
                dimension = .percent
                if next == "percent" { end = index + 1 }
            } else if let clock = number.clockMinutes {
                dimension = .time
                value = clock
                if next == "am" || next == "pm" {
                    value = adjusted(clock, meridiem: next)
                    end = index + 1
                }
            } else if next == "am" || next == "pm" {
                dimension = .time
                value = adjusted(number.value * 60, meridiem: next)
                end = index + 1
            } else if let factor = durationUnits[next] {
                dimension = .duration
                value = number.value * factor
                end = index + 1
            } else if ["business", "working", "calendar"].contains(next), let factor = durationUnits[afterNext] {
                dimension = .duration
                value = number.value * factor
                unit = next == "calendar" ? "" : "business"
                end = index + 2
            } else if let currency = currencyWords[next] {
                dimension = .money
                unit = currency
                end = index + 1
            } else if let month = months[next], let day = dayNumber(token.lower) {
                dimension = .date
                value = Double(month * 100 + day)
                end = index + 1
            } else if !next.isEmpty, next.first?.isLetter == true {
                unit = SimilarityText.stem(SimilarityText.synonyms[next] ?? next)
                end = index + 1
            }

            mentions.append(QuantityMention(
                phrase: String(text[tokens[start].range.lowerBound..<tokens[end].range.upperBound]),
                dimension: dimension,
                qualifier: qualifier.word,
                value: value,
                unit: unit
            ))
            index = end + 1
        }
        return mentions
    }

    private static func qualifier(before index: Int, in tokens: [Token]) -> (word: String, index: Int?) {
        guard index > 0 else { return ("", nil) }
        let previous = tokens[index - 1].lower
        if (previous == "to" || previous == "least" || previous == "most"), index > 1 {
            let before = tokens[index - 2].lower
            if before == "up" || before == "at" { return ("\(before) \(previous)", index - 2) }
        }
        if qualifiers.contains(previous) { return (previous, index - 1) }
        return ("", nil)
    }

    private static func dayNumber(_ text: String) -> Int? {
        let digits = text.prefix { $0.isNumber }
        guard !digits.isEmpty, let day = Int(digits), (1...31).contains(day) else { return nil }
        let rest = text.dropFirst(digits.count)
        return rest.isEmpty || ["st", "nd", "rd", "th"].contains(String(rest)) ? day : nil
    }

    private struct NumericValue {
        var value: Double
        var currency: String?
        var isPercent: Bool
        var clockMinutes: Double?
    }

    private static func numericValue(_ token: Token) -> NumericValue? {
        if let spelled = SimilarityText.spelledNumbers[token.lower] {
            return NumericValue(value: spelled, currency: nil, isPercent: false, clockMinutes: nil)
        }
        var text = token.lower
        var currency: String?
        if let first = text.first, "$€£".contains(first) {
            currency = String(first)
            text.removeFirst()
        }
        guard let first = text.first, first.isNumber else { return nil }
        var isPercent = false
        if text.hasSuffix("%") {
            isPercent = true
            text.removeLast()
        }
        if text.contains(":") {
            let parts = text.split(separator: ":")
            let minutesPart = parts.count == 2 ? parts[1].prefix { $0.isNumber } : ""
            if parts.count == 2, let hours = Double(parts[0]), let minutes = Double(minutesPart) {
                var clock = hours * 60 + minutes
                let suffix = parts[1].dropFirst(minutesPart.count)
                if suffix == "am" || suffix == "pm" { clock = adjusted(clock, meridiem: String(suffix)) }
                return NumericValue(value: clock, currency: nil, isPercent: false, clockMinutes: clock)
            }
            return nil
        }
        for suffix in ["am", "pm"] where text.hasSuffix(suffix) {
            if let hours = Double(text.dropLast(2)) {
                let clock = adjusted(hours * 60, meridiem: suffix)
                return NumericValue(value: clock, currency: nil, isPercent: false, clockMinutes: clock)
            }
        }
        for suffix in ["st", "nd", "rd", "th", "k"] where text.hasSuffix(suffix) {
            let base = text.dropLast(suffix.count)
            if let value = Double(base.replacingOccurrences(of: ",", with: "")) {
                return NumericValue(value: suffix == "k" ? value * 1_000 : value, currency: currency, isPercent: isPercent, clockMinutes: nil)
            }
        }
        guard let value = Double(text.replacingOccurrences(of: ",", with: "")) else { return nil }
        return NumericValue(value: value, currency: currency, isPercent: isPercent, clockMinutes: nil)
    }

    private static func adjusted(_ minutes: Double, meridiem: String) -> Double {
        let hours = Int(minutes) / 60
        let rest = minutes - Double(hours * 60)
        if meridiem == "pm", hours < 12 { return Double((hours + 12) * 60) + rest }
        if meridiem == "am", hours == 12 { return rest }
        return minutes
    }

    private static func tokenize(_ text: String) -> [Token] {
        guard let regex = try? NSRegularExpression(pattern: #"[$€£]?\d+(?:[.,:]\d+)*(?:%|st|nd|rd|th|am|pm|k)?|[\p{L}]+(?:['’][\p{L}]+)?|%"#) else { return [] }
        let nsRange = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: nsRange).compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            let value = String(text[range])
            return Token(text: value, lower: value.lowercased(), range: range)
        }
    }
}

// MARK: - Tag taxonomy

/// A small built-in vocabulary for proposing a first tag when the library has none that fit.
enum TagTaxonomy {
    struct Category {
        var name: String
        var keywords: Set<String>
    }

    static let categories: [Category] = [
        Category(name: "Scheduling", keywords: stems(["meet", "schedule", "reschedule", "available", "invite", "call", "week", "tomorrow", "monday", "tuesday", "wednesday", "thursday", "friday"])),
        Category(name: "Support", keywords: stems(["refund", "order", "ticket", "issue", "help", "return", "account", "resolve", "customer"])),
        Category(name: "Billing", keywords: stems(["invoice", "payment", "pay", "charge", "price", "billing", "subscription", "plan"])),
        Category(name: "Greetings", keywords: stems(["hi", "morning", "afternoon", "evening", "thank", "welcome", "regard"])),
        Category(name: "Code", keywords: stems(["function", "return", "const", "var", "import", "console", "log", "class", "def", "print", "null"])),
        Category(name: "Links", keywords: stems(["http", "https", "www", "com", "link", "url"]))
    ]

    private static func stems(_ words: [String]) -> Set<String> {
        Set(words.map { SimilarityText.stem(SimilarityText.synonyms[$0] ?? $0) })
    }
}
