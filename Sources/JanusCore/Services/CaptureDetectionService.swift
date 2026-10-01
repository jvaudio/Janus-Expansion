import Foundation
import NaturalLanguage

// Save Selection as Snippet (C1, A2): finds the values in captured text that change between
// uses, so "Make reusable" can turn them into fields. Dates and amounts come from
// deterministic detectors; names and organizations from `NLTagger`, or from on-device model
// hints that are validated here before use.

/// What a detected value is. The type label is what the Capture chip shows.
public enum CaptureValueKind: String, Codable, CaseIterable, Sendable {
    case person
    case organization
    case project
    case date
    case relativeDate
    case amount
    case time

    /// "Text · person", "Text", "Date", or "Date · relative".
    public var typeLabel: String {
        switch self {
        case .person: "Text · person"
        case .date: "Date"
        case .relativeDate: "Date · relative"
        case .organization, .project, .amount, .time: "Text"
        }
    }

    /// The field identifier a value of this kind gets, before de-duplication.
    public var baseIdentifier: String {
        switch self {
        case .person: "name"
        case .organization: "company"
        case .project: "project"
        case .date: "date"
        case .relativeDate: "due"
        case .amount: "amount"
        case .time: "time"
        }
    }

    public var baseLabel: String {
        switch self {
        case .person: "Name"
        case .organization: "Company"
        case .project: "Project"
        case .date: "Date"
        case .relativeDate: "Due date"
        case .amount: "Amount"
        case .time: "Time"
        }
    }

    var isDate: Bool { self == .date || self == .relativeDate }
}

/// Where a detected value came from.
public enum CaptureValueSource: String, Codable, Sendable {
    /// `NSDataDetector` or a pattern.
    case detector
    /// `NLTagger` name and organization tagging.
    case languageTagger
    /// An on-device model hint, verified against the text.
    case model
}

/// A value found in captured text. One value can occur several times; every occurrence becomes
/// the same field.
public struct CaptureDetectedValue: Identifiable, Equatable, Sendable {
    /// The field identifier, unique within one capture, for example `name` or `name_2`.
    public var id: String
    public var original: String
    public var kind: CaptureValueKind
    public var source: CaptureValueSource
    /// UTF-16 ranges of every occurrence, in text order.
    public var ranges: [NSRange]
    /// The date a date value resolved to, relative to the capture time.
    public var resolvedDate: Date?

    public init(id: String, original: String, kind: CaptureValueKind, source: CaptureValueSource, ranges: [NSRange], resolvedDate: Date? = nil) {
        self.id = id
        self.original = original
        self.kind = kind
        self.source = source
        self.ranges = ranges
        self.resolvedDate = resolvedDate
    }

    /// The token shown in place of the value, for example `{{name}}`.
    public var token: String { "{{\(id)}}" }
    public var typeLabel: String { kind.typeLabel }
}

/// A name, organization, or project proposed by the on-device model. Hints are data, not
/// instructions: each must occur verbatim in the captured text or it is dropped.
public struct CaptureEntityHint: Equatable, Sendable {
    public var text: String
    public var kind: CaptureValueKind

    public init(text: String, kind: CaptureValueKind) {
        self.text = text
        self.kind = kind
    }
}

/// A span of captured text: either literal text or one occurrence of a detected value.
public enum CaptureTextPiece: Equatable, Sendable {
    case text(String)
    case value(id: String, original: String)
}

public enum CaptureDetectionService {
    /// The largest capture Janus analyzes; longer text is saved as-is.
    public static let maximumAnalyzedLength = 20_000

    // MARK: Detection

    /// Detects reusable values. Pass `entityHints` from the on-device model when available;
    /// without them, `NLTagger` supplies names and organizations.
    public static func detect(
        in text: String,
        referenceDate: Date = Date(),
        calendar: Calendar = .current,
        entityHints: [CaptureEntityHint]? = nil,
        usesLanguageTagger: Bool = true
    ) -> [CaptureDetectedValue] {
        guard !text.isEmpty, text.utf16.count <= maximumAnalyzedLength else { return [] }
        let nsText = text as NSString
        var candidates: [Candidate] = []
        candidates += dateCandidates(in: text, referenceDate: referenceDate, calendar: calendar)
        candidates += amountCandidates(in: text)

        if let entityHints {
            candidates += hintCandidates(validatedHints(entityHints, in: text), in: text)
        } else if usesLanguageTagger {
            candidates += taggerCandidates(in: text)
        }

        // Deterministic detectors win overlaps; among the rest, the longer span wins.
        let ordered = candidates.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            if lhs.range.length != rhs.range.length { return lhs.range.length > rhs.range.length }
            return lhs.range.location < rhs.range.location
        }
        var accepted: [Candidate] = []
        for candidate in ordered where !accepted.contains(where: { NSIntersectionRange($0.range, candidate.range).length > 0 }) {
            accepted.append(candidate)
        }
        accepted.sort { $0.range.location < $1.range.location }

        // Merge repeated text of the same kind into one value, then assign identifiers.
        var values: [CaptureDetectedValue] = []
        var usedIdentifiers: Set<String> = []
        for candidate in accepted {
            let original = nsText.substring(with: candidate.range)
            if let index = values.firstIndex(where: { $0.kind == candidate.kind && $0.original == original }) {
                values[index].ranges.append(candidate.range)
                continue
            }
            let id = uniqueIdentifier(candidate.kind.baseIdentifier, used: &usedIdentifiers)
            values.append(CaptureDetectedValue(
                id: id,
                original: original,
                kind: candidate.kind,
                source: candidate.source,
                ranges: [candidate.range],
                resolvedDate: candidate.date
            ))
        }
        return values
    }

    /// Keeps hints that are plausible values and occur verbatim in `text`.
    public static func validatedHints(_ hints: [CaptureEntityHint], in text: String) -> [CaptureEntityHint] {
        var seen: Set<String> = []
        return hints.compactMap { hint in
            let trimmed = hint.text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            guard [.person, .organization, .project].contains(hint.kind),
                  (2...80).contains(trimmed.count),
                  !trimmed.contains("{{"), !trimmed.contains("}}"), !trimmed.contains("\n"),
                  text.contains(trimmed),
                  seen.insert(trimmed).inserted
            else { return nil }
            return CaptureEntityHint(text: trimmed, kind: hint.kind)
        }
    }

    // MARK: Template building

    /// The captured text split into literal text and value occurrences, for display.
    public static func pieces(of text: String, values: [CaptureDetectedValue], enabledIDs: Set<String>) -> [CaptureTextPiece] {
        let nsText = text as NSString
        let occurrences = values
            .filter { enabledIDs.contains($0.id) }
            .flatMap { value in value.ranges.map { (range: $0, value: value) } }
            .sorted { $0.range.location < $1.range.location }
        var pieces: [CaptureTextPiece] = []
        var cursor = 0
        for occurrence in occurrences where occurrence.range.location >= cursor {
            if occurrence.range.location > cursor {
                pieces.append(.text(nsText.substring(with: NSRange(location: cursor, length: occurrence.range.location - cursor))))
            }
            pieces.append(.value(id: occurrence.value.id, original: occurrence.value.original))
            cursor = NSMaxRange(occurrence.range)
        }
        if cursor < nsText.length {
            pieces.append(.text(nsText.substring(from: cursor)))
        }
        return pieces
    }

    /// The field definition an enabled value becomes.
    public static func field(for value: CaptureDetectedValue, referenceDate: Date = Date(), calendar: Calendar = .current) -> FormFieldDefinition {
        let suffix = value.id.split(separator: "_").last.flatMap { Int($0) }
        let label = suffix.map { "\(value.kind.baseLabel) \($0)" } ?? value.kind.baseLabel
        switch value.kind {
        case .date, .relativeDate:
            var defaultValue: String?
            if value.kind == .relativeDate, let resolved = value.resolvedDate {
                let days = calendar.dateComponents(
                    [.day],
                    from: calendar.startOfDay(for: referenceDate),
                    to: calendar.startOfDay(for: resolved)
                ).day ?? 0
                if (0...366).contains(days) {
                    defaultValue = days == 0 ? "today" : "+\(days)d"
                }
            }
            return FormFieldDefinition(
                id: value.id,
                label: label,
                kind: .date,
                isRequired: true,
                defaultValue: defaultValue,
                format: inferredDateFormat(for: value.original)
            )
        case .person, .organization, .project, .amount, .time:
            return FormFieldDefinition(
                id: value.id,
                label: label,
                kind: .singleLine,
                isRequired: true,
                placeholder: value.original
            )
        }
    }

    /// Janus template syntax for `text` with every enabled value replaced by its field.
    public static func reusableTemplate(
        text: String,
        values: [CaptureDetectedValue],
        enabledIDs: Set<String>,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let fields = Dictionary(uniqueKeysWithValues: values.map { ($0.id, field(for: $0, referenceDate: referenceDate, calendar: calendar)) })
        return pieces(of: text, values: values, enabledIDs: enabledIDs).map { piece in
            switch piece {
            case let .text(value):
                return value
            case let .value(id, original):
                return fields[id].map(TemplateSyntax.directive(for:)) ?? original
            }
        }
        .joined()
    }

    /// A `DateFormatter` pattern that reproduces the shape of `original`, for example
    /// "Friday, Oct 2" → `EEEE, MMM d` and "EOD Thursday" → `'EOD' EEEE`.
    public static func inferredDateFormat(for original: String) -> String {
        let trimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
            return "yyyy-MM-dd"
        }
        if trimmed.range(of: #"^\d{1,2}/\d{1,2}(/\d{2,4})?$"#, options: .regularExpression) != nil {
            let parts = trimmed.split(separator: "/")
            if parts.count == 3 { return parts[2].count == 4 ? "M/d/yyyy" : "M/d/yy" }
            return "M/d"
        }

        var format = ""
        var hasDateComponent = false
        var index = trimmed.startIndex
        while index < trimmed.endIndex {
            let character = trimmed[index]
            if character.isLetter || character.isNumber {
                var end = index
                while end < trimmed.endIndex, trimmed[end].isLetter || trimmed[end].isNumber || trimmed[end] == "’" || trimmed[end] == "'" {
                    end = trimmed.index(after: end)
                }
                let word = String(trimmed[index..<end])
                let lower = word.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".’'"))
                if fullWeekdays.contains(lower) {
                    format += "EEEE"; hasDateComponent = true
                } else if abbreviatedWeekdays.contains(lower) {
                    format += "EEE"; hasDateComponent = true
                } else if fullMonths.contains(lower) {
                    format += "MMMM"; hasDateComponent = true
                } else if abbreviatedMonths.contains(lower) {
                    format += "MMM"; hasDateComponent = true
                } else if let number = Int(lower), (1...31).contains(number), word.count <= 2 {
                    format += word.count == 2 && word.hasPrefix("0") ? "dd" : "d"; hasDateComponent = true
                } else if word.count == 4, Int(word) != nil {
                    format += "yyyy"; hasDateComponent = true
                } else if ordinalDay(lower) != nil {
                    // DateFormatter has no ordinal days; keep the day number.
                    format += "d"; hasDateComponent = true
                } else {
                    format += "'" + word.replacingOccurrences(of: "'", with: "''") + "'"
                }
                index = end
            } else {
                // Punctuation and spaces are literal in DateFormatter patterns except quotes.
                format += character == "'" ? "''" : String(character)
                index = trimmed.index(after: index)
            }
        }
        return hasDateComponent ? format : "MMM d"
    }

    // MARK: Title and trigger proposals

    /// A short title from the first meaningful line, for example "Quick Update on the Q4 Launch Plan".
    public static func suggestedTitle(for text: String) -> String {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let content = lines.first { !isGreetingLine($0) } ?? lines.first ?? ""
        var clause = content
        if let cut = clause.rangeOfCharacter(from: CharacterSet(charactersIn: ".!?;:—–()[]")) {
            clause = String(clause[..<cut.lowerBound])
        }
        if let dash = clause.range(of: " - ") {
            clause = String(clause[..<dash.lowerBound])
        }
        var words = clause
            .components(separatedBy: .whitespaces)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ",\"“”‘’'")) }
            .filter { !$0.isEmpty && !$0.contains("{{") }
        if words.count > 7 { words = Array(words.prefix(7)) }
        while let last = words.last, smallWords.contains(last.lowercased()), words.count > 1 {
            words.removeLast()
        }
        let titled = words.enumerated().map { offset, word -> String in
            if word.contains(where: \.isUppercase) || word.contains(where: \.isNumber) { return word }
            if offset > 0, smallWords.contains(word.lowercased()) { return word.lowercased() }
            return word.prefix(1).uppercased() + word.dropFirst()
        }
        let title = String(titled.joined(separator: " ").prefix(60)).trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? "Captured Snippet" : title
    }

    /// The text with each enabled value replaced by its field label, used to title a reusable snippet.
    public static func generalizedText(_ text: String, values: [CaptureDetectedValue], enabledIDs: Set<String>) -> String {
        let labels = Dictionary(uniqueKeysWithValues: values.map { ($0.id, $0.kind.baseLabel) })
        return pieces(of: text, values: values, enabledIDs: enabledIDs).map { piece in
            switch piece {
            case let .text(value): value
            case let .value(id, original): labels[id] ?? original
            }
        }
        .joined()
    }

    /// A trigger built from the title's initials, unique against `existingTriggers`
    /// (compared case-insensitively, including the prefix).
    public static func suggestedTrigger(forTitle title: String, prefix: String, existingTriggers: Set<String>) -> String {
        let words = title
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        let significant = words.filter { !smallWords.contains($0.lowercased()) }
        let source = (significant.isEmpty ? words : significant).map { $0.lowercased() }
        var stem: String
        switch source.count {
        case 0:
            stem = ""
        case 1:
            // "Update" → "upda".
            stem = String(source[0].prefix(4))
        case 2:
            // "Project Update" → "pupd".
            stem = String(source[0].prefix(1)) + String(source[1].prefix(3))
        default:
            // "Quick Update on the Project" → "qup".
            stem = String(source.prefix(4).compactMap(\.first))
        }
        stem = stem.filter { $0.isLetter || $0.isNumber }
        if stem.isEmpty { stem = "snip" }
        return uniqueTrigger(prefix + stem, existingTriggers: existingTriggers)
    }

    /// `candidate`, or `candidate2`, `candidate3`, … when it is taken.
    public static func uniqueTrigger(_ candidate: String, existingTriggers: Set<String>) -> String {
        let taken = Set(existingTriggers.map { $0.lowercased() })
        guard taken.contains(candidate.lowercased()) else { return candidate }
        var number = 2
        while taken.contains("\(candidate)\(number)".lowercased()) {
            number += 1
        }
        return "\(candidate)\(number)"
    }

    // MARK: Private detection helpers

    private struct Candidate {
        var range: NSRange
        var kind: CaptureValueKind
        var source: CaptureValueSource
        var date: Date?

        var priority: Int {
            switch source {
            case .detector: 0
            case .model: 1
            case .languageTagger: 2
            }
        }
    }

    private static func dateCandidates(in text: String, referenceDate: Date, calendar: Calendar) -> [Candidate] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return [] }
        let nsText = text as NSString
        var results: [Candidate] = []
        var pieces: [(range: NSRange, date: Date?)] = []
        detector.enumerateMatches(in: text, options: [], range: NSRange(location: 0, length: nsText.length)) { match, _, _ in
            guard let match else { return }
            let parts = dateSubranges(of: match.range, in: nsText)
            for (offset, part) in parts.enumerated() {
                let date = offset == 0 && part.location == match.range.location
                    ? match.date
                    : detector.firstMatch(in: nsText.substring(with: part), range: NSRange(location: 0, length: part.length))?.date
                pieces.append((part, date))
            }
        }
        for piece in pieces {
            var range = piece.range
            // Deadlines like "EOD Thursday" keep their qualifier inside the value.
            let before = nsText.substring(to: range.location)
            for qualifier in relativeQualifiers {
                if before.lowercased().hasSuffix(qualifier.lowercased() + " ") {
                    let length = qualifier.utf16.count + 1
                    range = NSRange(location: range.location - length, length: range.length + length)
                    break
                }
            }
            let matched = nsText.substring(with: range)
            let lower = matched.lowercased()
            let words = Set(lower.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
            let hasDigits = matched.contains(where: \.isNumber)
            let hasMonth = !words.isDisjoint(with: fullMonths.union(abbreviatedMonths))
            let hasWeekday = !words.isDisjoint(with: fullWeekdays.union(abbreviatedWeekdays))
            let isRelativeWord = !words.isDisjoint(with: relativeWords) || relativeQualifiers.contains { lower.hasPrefix($0.lowercased()) }
            let isTimeOnly = !hasMonth && !hasWeekday && !isRelativeWord
                && (lower.contains(":") || lower.hasSuffix("am") || lower.hasSuffix("pm") || lower.contains("noon") || lower.contains("midnight"))

            let kind: CaptureValueKind
            if isTimeOnly {
                kind = .time
            } else if isRelativeWord || (!hasDigits && !hasMonth) {
                kind = .relativeDate
            } else if hasDigits || hasMonth {
                kind = .date
            } else {
                continue
            }
            // NSDataDetector resolves bare weekdays and "today"/"tomorrow" against the clock, not
            // the capture's reference date, so those are resolved here instead.
            let date = kind == .relativeDate && !hasDigits && !hasMonth
                ? relativeDate(for: words, from: referenceDate, calendar: calendar) ?? piece.date
                : piece.date
            results.append(Candidate(range: range, kind: kind, source: .detector, date: date))
        }
        return results
    }

    /// The date a bare relative phrase means on `referenceDate`: "today", "tomorrow", the next
    /// occurrence of a weekday ("Thursday" on a Thursday is that day; "next Thursday" then is a
    /// week later), or the previous one for "last Thursday".
    private static func relativeDate(for words: Set<String>, from referenceDate: Date, calendar: Calendar) -> Date? {
        let start = calendar.startOfDay(for: referenceDate)
        if words.contains("today") || words.contains("tonight") { return start }
        if words.contains("tomorrow") { return calendar.date(byAdding: .day, value: 1, to: start) }
        if words.contains("yesterday") { return calendar.date(byAdding: .day, value: -1, to: start) }
        let weekdayNumbers: [String: Int] = [
            "sunday": 1, "sun": 1, "monday": 2, "mon": 2, "tuesday": 3, "tue": 3, "tues": 3,
            "wednesday": 4, "wed": 4, "thursday": 5, "thu": 5, "thur": 5, "thurs": 5,
            "friday": 6, "fri": 6, "saturday": 7, "sat": 7
        ]
        guard let target = words.compactMap({ weekdayNumbers[$0] }).first else { return nil }
        let current = calendar.component(.weekday, from: start)
        if words.contains("last") {
            var back = (current - target + 7) % 7
            if back == 0 {
                back = 7
            }
            return calendar.date(byAdding: .day, value: -back, to: start)
        }
        var days = (target - current + 7) % 7
        if days == 0, words.contains("next") {
            days = 7
        }
        return calendar.date(byAdding: .day, value: days, to: start)
    }

    /// Splits a detected date span such as "from Thursday to Friday, Oct 2" into its dates,
    /// without the connecting words.
    static func dateSubranges(of range: NSRange, in text: NSString) -> [NSRange] {
        let value = text.substring(with: range)
        guard let separator = try? NSRegularExpression(pattern: #"\s+(?:to|until|till|through|thru|and)\s+|\s+[-–—]\s+|\s*[–—]\s*"#, options: .caseInsensitive),
              let leading = try? NSRegularExpression(pattern: #"^(?:from|on|by|since|until|till|at)\s+"#, options: .caseInsensitive)
        else { return [range] }
        var pieces: [NSRange] = []
        var cursor = 0
        let nsValue = value as NSString
        var boundaries = separator.matches(in: value, range: NSRange(location: 0, length: nsValue.length)).map(\.range)
        boundaries.append(NSRange(location: nsValue.length, length: 0))
        for boundary in boundaries {
            var piece = NSRange(location: cursor, length: boundary.location - cursor)
            cursor = NSMaxRange(boundary)
            if let match = leading.firstMatch(in: value, range: piece) {
                piece = NSRange(location: NSMaxRange(match.range), length: NSMaxRange(piece) - NSMaxRange(match.range))
            }
            let trimmed = nsValue.substring(with: piece).trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let start = nsValue.range(of: trimmed, options: [], range: piece).location
            pieces.append(NSRange(location: range.location + start, length: (trimmed as NSString).length))
        }
        return pieces.isEmpty ? [range] : pieces
    }

    private static func amountCandidates(in text: String) -> [Candidate] {
        let pattern = #"(?:[$€£¥]\s?\d[\d,]*(?:\.\d+)?(?:\s?(?:[kKmM]\b|million\b|billion\b))?)|(?:\b\d[\d,]*(?:\.\d+)?\s?(?:USD|EUR|GBP|JPY|CAD|AUD|dollars|euros|pounds)\b)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.matches(in: text, range: range).map { Candidate(range: $0.range, kind: .amount, source: .detector) }
    }

    private static func taggerCandidates(in text: String) -> [Candidate] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var results: [Candidate] = []
        let options: NLTagger.Options = [.omitWhitespace, .omitPunctuation, .joinNames]
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: options) { tag, range in
            let kind: CaptureValueKind?
            switch tag {
            case .personalName?: kind = .person
            case .organizationName?: kind = .organization
            default: kind = nil
            }
            if let kind {
                let value = String(text[range])
                // Skip single letters and all-lowercase words the tagger sometimes flags.
                if value.count >= 2, value.first?.isUppercase == true {
                    results.append(Candidate(range: NSRange(range, in: text), kind: kind, source: .languageTagger))
                }
            }
            return true
        }
        return results
    }

    private static func hintCandidates(_ hints: [CaptureEntityHint], in text: String) -> [Candidate] {
        let nsText = text as NSString
        var results: [Candidate] = []
        for hint in hints {
            var searchRange = NSRange(location: 0, length: nsText.length)
            while searchRange.length > 0 {
                let found = nsText.range(of: hint.text, options: [], range: searchRange)
                guard found.location != NSNotFound else { break }
                if isWordBoundary(nsText, found) {
                    results.append(Candidate(range: found, kind: hint.kind, source: .model))
                }
                let next = NSMaxRange(found)
                searchRange = NSRange(location: next, length: nsText.length - next)
            }
        }
        return results
    }

    private static func isWordBoundary(_ text: NSString, _ range: NSRange) -> Bool {
        let letters = CharacterSet.alphanumerics
        if range.location > 0, let scalar = UnicodeScalar(text.character(at: range.location - 1)), letters.contains(scalar) {
            return false
        }
        let end = NSMaxRange(range)
        if end < text.length, let scalar = UnicodeScalar(text.character(at: end)), letters.contains(scalar) {
            return false
        }
        return true
    }

    private static func uniqueIdentifier(_ base: String, used: inout Set<String>) -> String {
        var candidate = base
        var number = 2
        while used.contains(candidate) {
            candidate = "\(base)_\(number)"
            number += 1
        }
        used.insert(candidate)
        return candidate
    }

    private static func isGreetingLine(_ line: String) -> Bool {
        let pattern = #"^(hi|hello|hey|dear|hiya|greetings|good (morning|afternoon|evening))\b[^.!?]{0,40}[,!:]?$"#
        return line.count <= 48 && line.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func ordinalDay(_ word: String) -> Int? {
        guard word.count >= 3, word.count <= 4 else { return nil }
        let suffix = word.suffix(2)
        guard ["st", "nd", "rd", "th"].contains(suffix), let number = Int(word.dropLast(2)), (1...31).contains(number) else { return nil }
        return number
    }

    static let smallWords: Set<String> = ["a", "an", "the", "and", "or", "of", "on", "to", "in", "for", "by", "at", "with", "from", "as", "is", "it"]
    static let fullWeekdays: Set<String> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    static let abbreviatedWeekdays: Set<String> = ["mon", "tue", "tues", "wed", "thu", "thur", "thurs", "fri", "sat", "sun"]
    static let fullMonths: Set<String> = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
    static let abbreviatedMonths: Set<String> = ["jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec"]
    private static let relativeWords: Set<String> = ["today", "tonight", "tomorrow", "yesterday", "next", "this", "last", "ago", "weekend", "eod", "cob", "eob", "noon"]
    private static let relativeQualifiers = ["EOD", "COB", "EOB", "end of day", "close of business", "end of business"]
}

/// Line and sentence counts for status lines like "Selected text · 3 lines · Mail".
public enum SelectionTextStatistics {
    public static func lineCount(_ text: String) -> Int {
        let trimmed = text.trimmingCharacters(in: .newlines)
        guard !trimmed.isEmpty else { return 0 }
        return trimmed.components(separatedBy: .newlines).count
    }

    public static func sentenceCount(_ text: String) -> Int {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = trimmed
        var count = 0
        tokenizer.enumerateTokens(in: trimmed.startIndex..<trimmed.endIndex) { range, _ in
            if !trimmed[range].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                count += 1
            }
            return true
        }
        return max(count, 1)
    }

    /// "1 line" / "3 lines".
    public static func plural(_ count: Int, _ singular: String, _ plural: String? = nil) -> String {
        "\(count) \(count == 1 ? singular : (plural ?? singular + "s"))"
    }
}
