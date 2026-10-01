import Foundation
import NaturalLanguage

// Rewrite Selection (A4, A6): protected spans are detected deterministically before any model
// or translation runs, and enforced in code afterwards. The prompt alone is never trusted.

public enum ProtectedSpanKind: String, Codable, CaseIterable, Sendable {
    case placeholder
    case url
    case email
    case amount
    case date
    case name
    case organization
    case glossary

    /// The placeholder tag used while a model rewrites the text.
    var maskTag: String {
        switch self {
        case .placeholder: "FIELD"
        case .url: "URL"
        case .email: "EMAIL"
        case .amount: "AMOUNT"
        case .date: "DATE"
        case .name: "NAME"
        case .organization: "ORG"
        case .glossary: "TERM"
        }
    }

    fileprivate var priority: Int {
        switch self {
        case .placeholder: 0
        case .url: 1
        case .email: 1
        case .amount: 2
        case .date: 3
        case .name: 4
        case .organization: 4
        case .glossary: 5
        }
    }
}

/// Text that must come back from a rewrite or translation exactly as it went in.
public struct ProtectedSpan: Equatable, Hashable, Sendable {
    public var text: String
    public var kind: ProtectedSpanKind

    public init(text: String, kind: ProtectedSpanKind) {
        self.text = text
        self.kind = kind
    }
}

public enum ProtectedSpanDetector {
    /// Distinct protected spans in order of first appearance. `glossary` adds user terms;
    /// terms that look like product names and codes (Q4, API, Janus) are found automatically.
    public static func detect(
        in text: String,
        glossary: [String] = [],
        includesDates: Bool = true,
        usesLanguageTagger: Bool = true
    ) -> [ProtectedSpan] {
        guard !text.isEmpty else { return [] }
        let nsText = text as NSString
        let whole = NSRange(location: 0, length: nsText.length)
        var candidates: [(range: NSRange, kind: ProtectedSpanKind)] = []

        func addMatches(_ pattern: String, _ kind: ProtectedSpanKind, options: NSRegularExpression.Options = []) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            for match in regex.matches(in: text, range: whole) {
                var range = match.range
                // URLs and domains don't end in sentence punctuation.
                while range.length > 1, let scalar = UnicodeScalar(nsText.character(at: NSMaxRange(range) - 1)),
                      ".,;:!?)]’'\"".unicodeScalars.contains(scalar), kind == .url || kind == .email {
                    range.length -= 1
                }
                candidates.append((range, kind))
            }
        }

        addMatches(#"\{\{[^{}]*\}\}"#, .placeholder)
        addMatches(#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, .email)
        addMatches(#"(?:https?://|www\.)[^\s<>"]+|\b(?:[A-Za-z0-9-]+\.)+(?:com|org|net|io|app|dev|co|ai|edu|gov|me|us|uk|de|fr|es|ca|au|info|biz|so|ly|gg|tv)(?:/[^\s<>"]*)?"#, .url, options: .caseInsensitive)
        addMatches(#"(?:[$€£¥]\s?\d[\d,]*(?:\.\d+)?(?:\s?(?:[kKmMbB]\b|million\b|billion\b))?)|(?:\b\d[\d,]*(?:\.\d+)?\s?(?:USD|EUR|GBP|JPY|CAD|AUD|%))"#, .amount)

        if includesDates, let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) {
            for match in detector.matches(in: text, range: whole) {
                for range in CaptureDetectionService.dateSubranges(of: match.range, in: nsText) {
                    let value = nsText.substring(with: range)
                    // Only concrete dates: a month or a number. "Thursday" alone may be rephrased.
                    if value.contains(where: \.isNumber) || containsMonth(value) {
                        candidates.append((range, .date))
                    }
                }
            }
        }

        var entityRanges: [NSRange] = []
        if usesLanguageTagger {
            let tagger = NLTagger(tagSchemes: [.nameType])
            tagger.string = text
            tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
                let kind: ProtectedSpanKind? = switch tag {
                case .personalName?: .name
                case .organizationName?: .organization
                default: nil
                }
                let value = String(text[range])
                if let kind, value.count >= 2, value.first?.isUppercase == true {
                    let nsRange = NSRange(range, in: text)
                    candidates.append((nsRange, kind))
                    entityRanges.append(nsRange)
                }
                return true
            }
        }

        for term in glossary.map({ $0.trimmingCharacters(in: .whitespaces) }).filter({ $0.count >= 2 }) {
            var search = whole
            while search.length > 0 {
                let found = nsText.range(of: term, options: [], range: search)
                guard found.location != NSNotFound else { break }
                candidates.append((found, .glossary))
                search = NSRange(location: NSMaxRange(found), length: nsText.length - NSMaxRange(found))
            }
        }
        for range in automaticGlossaryRanges(in: text) where !entityRanges.contains(where: { NSIntersectionRange($0, range).length > 0 }) {
            candidates.append((range, .glossary))
        }

        let ordered = candidates.sorted { lhs, rhs in
            if lhs.kind.priority != rhs.kind.priority { return lhs.kind.priority < rhs.kind.priority }
            return lhs.range.length > rhs.range.length
        }
        var accepted: [(range: NSRange, kind: ProtectedSpanKind)] = []
        for candidate in ordered where candidate.range.length > 0 && !accepted.contains(where: { NSIntersectionRange($0.range, candidate.range).length > 0 }) {
            accepted.append(candidate)
        }
        accepted.sort { $0.range.location < $1.range.location }

        var spans: [ProtectedSpan] = []
        var seen: Set<String> = []
        for candidate in accepted {
            let value = nsText.substring(with: candidate.range)
            if seen.insert(value).inserted {
                spans.append(ProtectedSpan(text: value, kind: candidate.kind))
            }
        }
        return spans
    }

    /// Terms that read like names of things rather than words: codes with letters and digits
    /// (Q4, H1B), acronyms (API), and capitalized words mid-sentence (Janus).
    static func automaticGlossaryRanges(in text: String) -> [NSRange] {
        var ranges: [NSRange] = []
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var previousEnd = text.startIndex
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let word = String(text[range])
            defer { previousEnd = range.upperBound }
            let letters = word.filter(\.isLetter)
            let digits = word.filter(\.isNumber)
            let gap = text[previousEnd..<range.lowerBound]
            let startsSentence = previousEnd == text.startIndex
                || gap.contains(where: { ".!?\n:—–•-".contains($0) })
            let isCode = !letters.isEmpty && !digits.isEmpty && word.count <= 8 && letters.allSatisfy(\.isUppercase)
            let isAcronym = letters.count >= 2 && letters.count <= 6 && digits.isEmpty && word.allSatisfy { $0.isUppercase || $0.isNumber }
                && !["I", "OK", "AM", "PM", "EOD", "COB"].contains(word)
            let lower = word.lowercased()
            let isProperWord = !startsSentence && word.count >= 3 && word.first?.isUppercase == true
                && word.dropFirst().allSatisfy({ $0.isLowercase })
                && !CaptureDetectionService.fullWeekdays.contains(lower)
                && !CaptureDetectionService.fullMonths.contains(lower)
                && !CaptureDetectionService.abbreviatedMonths.contains(lower)
                && !CaptureDetectionService.abbreviatedWeekdays.contains(lower)
            if isCode || isAcronym || isProperWord {
                ranges.append(NSRange(range, in: text))
            }
            return true
        }
        return ranges
    }

    private static func containsMonth(_ value: String) -> Bool {
        let words = Set(value.lowercased().components(separatedBy: CharacterSet.letters.inverted))
        return !words.isDisjoint(with: CaptureDetectionService.fullMonths.union(CaptureDetectionService.abbreviatedMonths))
    }
}

public enum RewriteProtectionError: Error, Equatable, LocalizedError {
    case missingProtectedSpans([String])
    case unexpectedPlaceholder(String)
    case emptyResult

    public var errorDescription: String? {
        switch self {
        case let .missingProtectedSpans(values):
            let list = values.prefix(3).map { "“\($0)”" }.joined(separator: ", ")
            return "The result changed protected text (\(list)), so nothing was replaced. Try again or pick another command."
        case .unexpectedPlaceholder:
            return "The result contained text Janus didn’t send, so it was rejected. Try again."
        case .emptyResult:
            return "The result was empty."
        }
    }
}

/// Swaps protected spans for tagged placeholders (`⟦NAME_1⟧`) before a model rewrites the
/// text, and restores them verbatim afterwards.
public struct ProtectedTextMask: Equatable, Sendable {
    public var maskedText: String
    /// Placeholder → the span it stands for.
    public var placeholders: [String: ProtectedSpan]

    public init(text: String, spans: [ProtectedSpan]) {
        let nsText = text as NSString
        var occurrences: [(range: NSRange, placeholder: String)] = []
        var placeholders: [String: ProtectedSpan] = [:]
        var placeholderByText: [String: String] = [:]
        var counters: [ProtectedSpanKind: Int] = [:]
        // Longest first, so a span inside another span stays inside it. Ranges come from the
        // original text, so a span can never match inside a placeholder.
        for span in spans.sorted(by: { $0.text.utf16.count > $1.text.utf16.count }) where !span.text.isEmpty {
            var search = NSRange(location: 0, length: nsText.length)
            while search.length > 0 {
                let found = nsText.range(of: span.text, options: [], range: search)
                guard found.location != NSNotFound else { break }
                if !occurrences.contains(where: { NSIntersectionRange($0.range, found).length > 0 }) {
                    let placeholder: String
                    if let existing = placeholderByText[span.text] {
                        placeholder = existing
                    } else {
                        counters[span.kind, default: 0] += 1
                        placeholder = "⟦\(span.kind.maskTag)_\(counters[span.kind]!)⟧"
                        placeholderByText[span.text] = placeholder
                        placeholders[placeholder] = span
                    }
                    occurrences.append((found, placeholder))
                }
                search = NSRange(location: NSMaxRange(found), length: nsText.length - NSMaxRange(found))
            }
        }
        occurrences.sort { $0.range.location < $1.range.location }
        var masked = ""
        var cursor = 0
        for occurrence in occurrences {
            masked += nsText.substring(with: NSRange(location: cursor, length: occurrence.range.location - cursor))
            masked += occurrence.placeholder
            cursor = NSMaxRange(occurrence.range)
        }
        masked += nsText.substring(from: cursor)
        self.maskedText = masked
        self.placeholders = placeholders
    }

    /// Restores every placeholder. Throws when one is missing or an unknown one appears.
    public func unmask(_ output: String) throws -> String {
        let pattern = #"(?:⟦|\[\[?)\s*(FIELD|URL|EMAIL|AMOUNT|DATE|NAME|ORG|TERM)_(\d+)\s*(?:⟧|\]\]?)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return output }
        let nsOutput = output as NSString
        var result = ""
        var cursor = 0
        var restored: Set<String> = []
        for match in regex.matches(in: output, range: NSRange(location: 0, length: nsOutput.length)) {
            let tag = nsOutput.substring(with: match.range(at: 1))
            let number = nsOutput.substring(with: match.range(at: 2))
            let canonical = "⟦\(tag)_\(number)⟧"
            guard let span = placeholders[canonical] else {
                throw RewriteProtectionError.unexpectedPlaceholder(canonical)
            }
            result += nsOutput.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            result += span.text
            restored.insert(canonical)
            cursor = NSMaxRange(match.range)
        }
        result += nsOutput.substring(from: cursor)
        let missing = placeholders.keys.filter { !restored.contains($0) }.compactMap { placeholders[$0]?.text }
        if !missing.isEmpty {
            throw RewriteProtectionError.missingProtectedSpans(missing.sorted())
        }
        return result
    }
}

public enum ProtectedSpanVerifier {
    /// Spans that don't appear verbatim in `result`.
    public static func missingSpans(_ spans: [ProtectedSpan], in result: String) -> [ProtectedSpan] {
        spans.filter { !result.contains($0.text) }
    }

    /// Re-inserts protected spans that came back as near variants — different case, spacing,
    /// or number formatting ("$4800", "4.800 $") — and reports the ones still missing.
    public static func repair(_ result: String, spans: [ProtectedSpan]) -> (text: String, missing: [ProtectedSpan]) {
        var text = result
        var missing: [ProtectedSpan] = []
        for span in spans where !text.contains(span.text) {
            if let range = text.range(of: span.text, options: [.caseInsensitive, .diacriticInsensitive]) {
                text.replaceSubrange(range, with: span.text)
                continue
            }
            if let range = whitespaceInsensitiveRange(of: span.text, in: text) {
                text.replaceSubrange(range, with: span.text)
                continue
            }
            if span.kind == .amount, let range = amountVariantRange(of: span.text, in: text) {
                text.replaceSubrange(range, with: span.text)
                continue
            }
            missing.append(span)
        }
        return (text, missing)
    }

    /// Verifies a result, repairing what it can. Throws when a span is still missing.
    public static func enforce(_ result: String, spans: [ProtectedSpan]) throws -> String {
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw RewriteProtectionError.emptyResult }
        let repaired = repair(result, spans: spans)
        if !repaired.missing.isEmpty {
            throw RewriteProtectionError.missingProtectedSpans(repaired.missing.map(\.text))
        }
        return repaired.text
    }

    private static func whitespaceInsensitiveRange(of needle: String, in haystack: String) -> Range<String.Index>? {
        let target = needle.filter { !$0.isWhitespace }.lowercased()
        guard !target.isEmpty else { return nil }
        var index = haystack.startIndex
        while index < haystack.endIndex {
            guard !haystack[index].isWhitespace else {
                index = haystack.index(after: index)
                continue
            }
            var cursor = index
            var matched = ""
            var lastMatched = index
            while cursor < haystack.endIndex, matched.count < target.count {
                let character = haystack[cursor]
                if !character.isWhitespace {
                    matched += character.lowercased()
                    guard target.hasPrefix(matched) else { break }
                    lastMatched = haystack.index(after: cursor)
                }
                cursor = haystack.index(after: cursor)
            }
            if matched == target {
                return index..<lastMatched
            }
            index = haystack.index(after: index)
        }
        return nil
    }

    private static func amountVariantRange(of amount: String, in text: String) -> Range<String.Index>? {
        let digits = amount.filter(\.isNumber)
        guard !digits.isEmpty,
              let regex = try? NSRegularExpression(pattern: #"(?:[$€£¥]\s?)?\d(?:[\d.,\s]*\d)?(?:\s?[$€£¥])?"#)
        else { return nil }
        let nsText = text as NSString
        for match in regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            let candidate = nsText.substring(with: match.range)
            var candidateDigits = candidate.filter(\.isNumber)
            // "4.800,00" and "4,800.00" carry trailing cents the original may not have.
            if candidateDigits != digits, candidateDigits.hasSuffix("00"), String(candidateDigits.dropLast(2)) == digits {
                candidateDigits = digits
            }
            if candidateDigits == digits, let range = Range(match.range, in: text) {
                return range
            }
        }
        return nil
    }
}

// MARK: - Word diff

public enum RewriteSegmentKind: String, Codable, Sendable {
    case same
    case removed
    case added
    case protected
}

public struct RewriteSegment: Equatable, Sendable {
    public var kind: RewriteSegmentKind
    public var text: String

    public init(_ kind: RewriteSegmentKind, _ text: String) {
        self.kind = kind
        self.text = text
    }
}

/// A word-level diff: words, whitespace runs, and single punctuation marks are the units.
public enum WordDiff {
    /// Above this many token pairs the diff falls back to "all removed, all added".
    public static let maximumCells = 4_000_000

    public static func tokens(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var currentClass = -1
        func classOf(_ character: Character) -> Int {
            if character.isLetter || character.isNumber || character == "_" { return 0 }
            if character.isWhitespace { return 1 }
            return 2
        }
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            var kind = classOf(character)
            // Apostrophes inside words (we’re, don't) stay part of the word.
            if (character == "’" || character == "'"), currentClass == 0,
               index + 1 < characters.count, characters[index + 1].isLetter {
                kind = 0
            }
            if kind == currentClass, kind != 2 {
                current.append(character)
            } else {
                if !current.isEmpty { tokens.append(current) }
                current = String(character)
                currentClass = kind
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    /// `same`, `removed`, and `added` segments; removals come before additions in each change.
    public static func diff(_ original: String, _ revised: String) -> [RewriteSegment] {
        let a = tokens(original)
        let b = tokens(revised)
        guard a.count * b.count <= maximumCells else {
            return merged([RewriteSegment(.removed, original), RewriteSegment(.added, revised)].filter { !$0.text.isEmpty })
        }
        // Longest common subsequence table, filled from the end.
        let rows = a.count + 1
        let columns = b.count + 1
        var table = [Int32](repeating: 0, count: rows * columns)
        if !a.isEmpty, !b.isEmpty {
            for i in stride(from: a.count - 1, through: 0, by: -1) {
                for j in stride(from: b.count - 1, through: 0, by: -1) {
                    table[i * columns + j] = a[i] == b[j]
                        ? table[(i + 1) * columns + j + 1] + 1
                        : max(table[(i + 1) * columns + j], table[i * columns + j + 1])
                }
            }
        }
        var segments: [RewriteSegment] = []
        var i = 0
        var j = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] {
                segments.append(RewriteSegment(.same, a[i])); i += 1; j += 1
            } else if table[(i + 1) * columns + j] >= table[i * columns + j + 1] {
                segments.append(RewriteSegment(.removed, a[i])); i += 1
            } else {
                segments.append(RewriteSegment(.added, b[j])); j += 1
            }
        }
        while i < a.count { segments.append(RewriteSegment(.removed, a[i])); i += 1 }
        while j < b.count { segments.append(RewriteSegment(.added, b[j])); j += 1 }
        return cleaned(segments)
    }

    /// Absorbs tiny unchanged fragments (a space, "the", a comma) caught between changes, then
    /// orders each change as removed-then-added and merges neighbours.
    static func cleaned(_ segments: [RewriteSegment]) -> [RewriteSegment] {
        var current = merged(segments)
        var changed = true
        while changed {
            changed = false
            var next: [RewriteSegment] = []
            var index = 0
            while index < current.count {
                let segment = current[index]
                if segment.kind == .same, index > 0, index < current.count - 1,
                   current[index - 1].kind != .same, current[index + 1].kind != .same {
                    let trimmed = segment.text.trimmingCharacters(in: .whitespaces)
                    let neighbours = current[index - 1].text.count + current[index + 1].text.count
                    if trimmed.isEmpty || (trimmed.count <= 3 && neighbours >= 12) {
                        next.append(RewriteSegment(.removed, segment.text))
                        next.append(RewriteSegment(.added, segment.text))
                        changed = true
                        index += 1
                        continue
                    }
                }
                next.append(segment)
                index += 1
            }
            current = merged(orderedChanges(next))
        }
        return current
    }

    private static func orderedChanges(_ segments: [RewriteSegment]) -> [RewriteSegment] {
        var result: [RewriteSegment] = []
        var removed = ""
        var added = ""
        func flush() {
            if !removed.isEmpty { result.append(RewriteSegment(.removed, removed)) }
            if !added.isEmpty { result.append(RewriteSegment(.added, added)) }
            removed = ""; added = ""
        }
        for segment in segments {
            switch segment.kind {
            case .removed: removed += segment.text
            case .added: added += segment.text
            case .same, .protected:
                flush()
                result.append(segment)
            }
        }
        flush()
        return result
    }

    static func merged(_ segments: [RewriteSegment]) -> [RewriteSegment] {
        var result: [RewriteSegment] = []
        for segment in segments where !segment.text.isEmpty {
            if let last = result.last, last.kind == segment.kind {
                result[result.count - 1].text += segment.text
            } else {
                result.append(segment)
            }
        }
        return result
    }
}

public enum RewriteDiffService {
    /// The Result well's spans: the word diff of `original` → `result`, with every protected
    /// span in the result marked `protected`.
    public static func segments(original: String, result: String, protected spans: [ProtectedSpan]) -> [RewriteSegment] {
        let diff = WordDiff.diff(original, result)
        let nsResult = result as NSString
        var protectedRanges: [NSRange] = []
        for span in spans {
            var search = NSRange(location: 0, length: nsResult.length)
            while search.length > 0 {
                let found = nsResult.range(of: span.text, options: [], range: search)
                guard found.location != NSNotFound else { break }
                if !protectedRanges.contains(where: { NSIntersectionRange($0, found).length > 0 }) {
                    protectedRanges.append(found)
                }
                search = NSRange(location: NSMaxRange(found), length: nsResult.length - NSMaxRange(found))
            }
        }
        protectedRanges.sort { $0.location < $1.location }

        var output: [RewriteSegment] = []
        var offset = 0
        for segment in diff {
            guard segment.kind != .removed else {
                output.append(segment)
                continue
            }
            let length = segment.text.utf16.count
            let segmentRange = NSRange(location: offset, length: length)
            var cursor = offset
            for range in protectedRanges {
                let overlap = NSIntersectionRange(range, segmentRange)
                guard overlap.length > 0 else { continue }
                if overlap.location > cursor {
                    output.append(RewriteSegment(segment.kind, nsResult.substring(with: NSRange(location: cursor, length: overlap.location - cursor))))
                }
                output.append(RewriteSegment(.protected, nsResult.substring(with: overlap)))
                cursor = NSMaxRange(overlap)
            }
            if cursor < NSMaxRange(segmentRange) {
                output.append(RewriteSegment(segment.kind, nsResult.substring(with: NSRange(location: cursor, length: NSMaxRange(segmentRange) - cursor))))
            }
            offset += length
        }
        return WordDiff.merged(output)
    }

    /// How many protected spans the result kept (each distinct span counted once).
    public static func protectedCount(_ spans: [ProtectedSpan], in result: String) -> Int {
        spans.filter { result.contains($0.text) }.count
    }
}

// MARK: - Style profiles

/// Builds a style profile's short description from example texts the user chose. It reads
/// only those examples, only when asked; nothing is learned or stored beyond the description.
public enum StyleProfileAnalyzer {
    public static func describe(_ examples: [String]) -> String {
        let texts = examples.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !texts.isEmpty else { return "neutral" }
        let joined = texts.joined(separator: "\n\n")
        let lower = joined.lowercased()

        let sentences = max(1, texts.map(SelectionTextStatistics.sentenceCount).reduce(0, +))
        let words = joined.split(whereSeparator: { $0.isWhitespace }).count
        let averageSentence = Double(words) / Double(sentences)

        let exclamations = joined.filter { $0 == "!" }.count
        let friendlyMarkers = ["thanks", "thank you", "hope", "cheers", "appreciate", "great", "happy to", "glad", "hi ", "hey "]
            .reduce(0) { $0 + lower.components(separatedBy: $1).count - 1 }
        let formalMarkers = ["dear ", "sincerely", "regards", "kindly", "please find", "i am writing", "furthermore", "accordingly"]
            .reduce(0) { $0 + lower.components(separatedBy: $1).count - 1 }
        let contractions = (try? NSRegularExpression(pattern: #"\b\w+['’](s|re|ll|ve|d|m|t)\b"#, options: .caseInsensitive))?
            .numberOfMatches(in: joined, range: NSRange(joined.startIndex..., in: joined)) ?? 0
        let bullets = joined.components(separatedBy: .newlines).filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("•") || $0.trimmingCharacters(in: .whitespaces).hasPrefix("- ") }.count

        var traits: [String] = []
        if friendlyMarkers + exclamations >= max(1, texts.count / 2) { traits.append("friendly") }
        if formalMarkers >= max(1, texts.count / 2) { traits.append("formal") }
        if averageSentence <= 14 { traits.append("concise") } else if averageSentence >= 24 { traits.append("detailed") }
        if contractions >= texts.count, !traits.contains("formal") { traits.append("conversational") }
        if bullets >= texts.count { traits.append("structured") }
        if traits.isEmpty { traits.append("neutral") }
        return traits.prefix(3).joined(separator: ", ")
    }

    /// "From 4 examples · friendly, concise".
    public static func summary(for profile: StyleProfile) -> String {
        let count = profile.exampleSnippetIDs.count
        return "From \(count) example\(count == 1 ? "" : "s") · \(profile.styleDescription)"
    }
}

// MARK: - Writing command instructions

extension WritingCommandKind {
    /// The instruction the on-device model receives, or nil for translation.
    public var modelInstruction: String? {
        switch self {
        case .shorter:
            "Make it shorter and tighter. Keep every fact, request, and date."
        case .clearer:
            "Make it clearer and easier to read without changing its meaning."
        case .moreDiplomatic:
            "Make it more diplomatic and considerate while keeping the same request."
        case .fixGrammar:
            "Fix grammar, spelling, and punctuation only. Change as little as possible."
        case .notesToBullets:
            "Turn these notes into a concise list with one “• ” bullet per point."
        case .bulletsToEmail:
            "Turn these bullet points into a short, friendly email paragraph."
        case let .custom(instruction):
            instruction
        case .translate:
            nil
        }
    }

    /// Protected dates stay verbatim in rewrites; translations may localize them.
    public var protectsDates: Bool {
        !isTranslation
    }

    /// The target language of a translation command.
    public var translationTarget: String? {
        if case let .translate(languageIdentifier) = self { return languageIdentifier }
        return nil
    }
}
