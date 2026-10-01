import Foundation

/// BERT uncased WordPiece tokenization, matching Hugging Face's `BertTokenizerFast` with the
/// `bert-base-uncased` vocabulary that all-MiniLM-L6-v2 uses: drop control characters, pad CJK
/// ideographs, strip accents, lowercase, split on whitespace and punctuation, then greedy
/// longest-match WordPiece.
///
/// Everything works on Unicode scalars, not `Character`s: Swift compares strings by canonical
/// equivalence, so a precomposed vocabulary entry would wrongly match its decomposed form.
public struct WordPieceTokenizer: Sendable {
    public static let maximumCharactersPerWord = 100

    public let classifierID: Int32
    public let separatorID: Int32
    public let unknownID: Int32
    private let vocabulary: [[Unicode.Scalar]: Int32]

    private static let continuationPrefix = Array("##".unicodeScalars)

    public enum LoadError: Error {
        case missingSpecialToken(String)
    }

    /// `tokens[i]` is the token with id `i`, as in a `vocab.txt` file.
    public init(tokens: [String]) throws {
        var vocabulary: [[Unicode.Scalar]: Int32] = [:]
        vocabulary.reserveCapacity(tokens.count)
        for (index, token) in tokens.enumerated() {
            vocabulary[Array(token.unicodeScalars)] = Int32(index)
        }
        func id(_ token: String) throws -> Int32 {
            guard let id = vocabulary[Array(token.unicodeScalars)] else { throw LoadError.missingSpecialToken(token) }
            return id
        }
        self.vocabulary = vocabulary
        classifierID = try id("[CLS]")
        separatorID = try id("[SEP]")
        unknownID = try id("[UNK]")
    }

    /// Reads a `vocab.txt` file: one token per line, the line number is the id.
    public init(vocabularyURL: URL) throws {
        let data = try Data(contentsOf: vocabularyURL)
        var lines = data
            .split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        if lines.last?.isEmpty == true {
            lines.removeLast()
        }
        try self.init(tokens: lines)
    }

    /// `[CLS]`, the word pieces of `text`, `[SEP]`; at most `maximumLength` ids in total.
    public func encode(_ text: String, maximumLength: Int = 256) -> [Int32] {
        let budget = max(0, maximumLength - 2)
        var ids: [Int32] = [classifierID]
        outer: for word in Self.basicTokens(text) {
            for id in wordPieces(word) {
                guard ids.count - 1 < budget else { break outer }
                ids.append(id)
            }
        }
        ids.append(separatorID)
        return ids
    }

    // MARK: Basic tokenization

    static func basicTokens(_ text: String) -> [[Unicode.Scalar]] {
        // Drop NUL, U+FFFD, and control characters; whitespace becomes a space; CJK ideographs
        // become their own words.
        var cleaned = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar.value == 0 || scalar.value == 0xFFFD || isControl(scalar) {
                continue
            }
            if isWhitespace(scalar) {
                cleaned.append(" ")
            } else if isCJKIdeograph(scalar) {
                cleaned.append(" ")
                cleaned.append(scalar)
                cleaned.append(" ")
            } else {
                cleaned.append(scalar)
            }
        }

        // Strip accents (NFD, then drop nonspacing marks), then lowercase scalar by scalar.
        var normalized: [Unicode.Scalar] = []
        for scalar in String(cleaned).decomposedStringWithCanonicalMapping.unicodeScalars
        where scalar.properties.generalCategory != .nonspacingMark {
            normalized.append(contentsOf: scalar.properties.lowercaseMapping.unicodeScalars)
        }

        var words: [[Unicode.Scalar]] = []
        var current: [Unicode.Scalar] = []
        for scalar in normalized {
            if isWhitespace(scalar) {
                if !current.isEmpty { words.append(current); current = [] }
            } else if isPunctuation(scalar) {
                if !current.isEmpty { words.append(current); current = [] }
                words.append([scalar])
            } else {
                current.append(scalar)
            }
        }
        if !current.isEmpty {
            words.append(current)
        }
        return words
    }

    /// Greedy longest-match-first; a word with any unknown piece is a single `[UNK]`.
    func wordPieces(_ word: [Unicode.Scalar]) -> [Int32] {
        guard word.count <= Self.maximumCharactersPerWord else { return [unknownID] }
        var pieces: [Int32] = []
        var start = 0
        while start < word.count {
            var end = word.count
            var match: Int32?
            while start < end {
                var key = start > 0 ? Self.continuationPrefix : []
                key.append(contentsOf: word[start..<end])
                if let id = vocabulary[key] {
                    match = id
                    break
                }
                end -= 1
            }
            guard let match else { return [unknownID] }
            pieces.append(match)
            start = end
        }
        return pieces
    }

    // MARK: Character classes

    /// Tab, newline, and carriage return count as whitespace; other Cc, Cf, Cn, Co, and Cs
    /// characters are dropped.
    static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "\t", "\n", "\r":
            return false
        default:
            switch scalar.properties.generalCategory {
            case .control, .format, .unassigned, .privateUse, .surrogate:
                return true
            default:
                return false
            }
        }
    }

    static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace
    }

    /// ASCII punctuation and symbols, plus every Unicode punctuation category.
    static func isPunctuation(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 33...47, 58...64, 91...96, 123...126:
            return true
        default:
            switch scalar.properties.generalCategory {
            case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
                 .initialPunctuation, .finalPunctuation, .otherPunctuation:
                return true
            default:
                return false
            }
        }
    }

    /// The CJK Unified Ideograph blocks BERT splits into single characters. Hiragana, katakana,
    /// and Hangul are not included.
    static func isCJKIdeograph(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x20000...0x2A6DF, 0x2A700...0x2B73F,
             0x2B740...0x2B81F, 0x2B820...0x2CEAF, 0xF900...0xFAFF, 0x2F800...0x2FA1F:
            return true
        default:
            return false
        }
    }
}
