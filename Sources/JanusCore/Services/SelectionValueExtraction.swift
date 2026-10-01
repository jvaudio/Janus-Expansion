import Foundation

// MARK: - Fill from Selection (A3)

/// A span of the selection, in UTF-16 units (`NSRange` coordinates).
public struct SelectionSpan: Codable, Equatable, Hashable, Sendable {
    public var location: Int
    public var length: Int

    public init(location: Int, length: Int) {
        self.location = location
        self.length = length
    }

    public init(_ range: NSRange) {
        self.init(location: range.location, length: range.length)
    }

    public var range: NSRange { NSRange(location: location, length: length) }
    public var end: Int { location + length }

    public func overlaps(_ other: SelectionSpan) -> Bool {
        location < other.end && other.location < end
    }
}

/// How a proposed value was found.
public enum SelectionExtractionMethod: String, Codable, Equatable, Sendable {
    /// `NSDataDetector` dates, links, and phone numbers.
    case detector
    /// The field's own `pattern=`, or an email, ID, or amount pattern.
    case pattern
    /// One of a dropdown's options, found as a whole word.
    case option
    /// The on-device model, validated against the selection.
    case model
}

/// One candidate value for a field, with the verbatim text in the selection that supports it.
public struct SelectionCandidate: Codable, Equatable, Hashable, Sendable {
    public var value: String
    /// The supporting text, exactly as it appears in the selection.
    public var evidence: String
    /// Where the evidence sits in the selection.
    public var evidenceSpan: SelectionSpan
    /// The part of the evidence to highlight (the value itself when it appears verbatim).
    public var highlightSpan: SelectionSpan
    public var method: SelectionExtractionMethod

    public init(
        value: String,
        evidence: String,
        evidenceSpan: SelectionSpan,
        highlightSpan: SelectionSpan? = nil,
        method: SelectionExtractionMethod
    ) {
        self.value = value
        self.evidence = evidence
        self.evidenceSpan = evidenceSpan
        self.highlightSpan = highlightSpan ?? evidenceSpan
        self.method = method
    }
}

/// Values proposed for a form from selected text. `proposals` fill fields; `choices` are
/// ambiguous fields (for example two dates) offered to the user instead of being filled.
public struct SelectionExtractionResult: Equatable, Sendable {
    public var selection: String
    public var proposals: [String: SelectionCandidate]
    public var choices: [String: [SelectionCandidate]]

    public init(selection: String, proposals: [String: SelectionCandidate] = [:], choices: [String: [SelectionCandidate]] = [:]) {
        self.selection = selection
        self.proposals = proposals
        self.choices = choices
    }

    /// Spans to highlight in the quoted selection, in order.
    public var highlightSpans: [SelectionSpan] {
        Array(Set(proposals.values.map(\.highlightSpan))).sorted { $0.location < $1.location }
    }

    /// Adds validated model proposals for fields that are still open.
    public mutating func merge(_ candidates: [String: SelectionCandidate]) {
        for (fieldID, candidate) in candidates where proposals[fieldID] == nil && choices[fieldID] == nil {
            proposals[fieldID] = candidate
        }
    }
}

/// A value the on-device model proposed, before validation.
public struct ModelFieldProposal: Equatable, Sendable {
    public var fieldID: String
    public var value: String
    public var evidence: String

    public init(fieldID: String, value: String, evidence: String) {
        self.fieldID = fieldID
        self.value = value
        self.evidence = evidence
    }
}

/// Extracts candidate field values from selected text. Deterministic detectors run first; numbers,
/// IDs, amounts, and dates are only ever copied from the selection. Model proposals (names,
/// topics) pass `validateModelProposals` before they reach a field.
public enum SelectionValueExtractor {
    /// The most characters of a selection that extraction reads.
    public static let maximumSelectionLength = 8_000
    private static let maximumChoices = 6

    // MARK: Deterministic extraction

    public static func extract(
        selection rawSelection: String,
        fields: [FormFieldDefinition],
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> SelectionExtractionResult {
        let selection = String(rawSelection.prefix(maximumSelectionLength))
        var result = SelectionExtractionResult(selection: selection)
        guard !selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return result }

        let dates = dateCandidates(in: selection, calendar: calendar)
        let amounts = regexCandidates(in: selection, pattern: amountPattern, options: [.caseInsensitive])
        // Spans already explained by a date or an amount can't also be an ID.
        let claimed = dates.map(\.evidenceSpan) + amounts.map(\.evidenceSpan)

        for field in fields {
            let candidates: [SelectionCandidate]
            switch field.kind {
            case .date:
                candidates = dates
            case .dropdown:
                candidates = optionCandidates(in: selection, options: field.options)
            case .singleLine, .multiLine:
                candidates = textCandidates(for: field, in: selection, amounts: amounts, claimed: claimed)
            case .multiSelect, .checkbox, .optionalSection:
                candidates = []
            }

            let distinct = uniqueByValue(candidates)
                .filter { TemplateSyntax.validationErrors($0.value, for: field, context: ExpansionContext(currentDate: referenceDate)).isEmpty || field.kind == .date }
            if distinct.count == 1 {
                result.proposals[field.id] = distinct[0]
            } else if distinct.count > 1 {
                result.choices[field.id] = Array(distinct.prefix(maximumChoices))
            }
        }

        // Several date fields and one date: which field it belongs to is ambiguous, so offer it.
        let dateFieldIDs = fields.filter { $0.kind == .date }.map(\.id)
        if dateFieldIDs.count > 1 {
            for id in dateFieldIDs {
                if let proposal = result.proposals.removeValue(forKey: id) {
                    result.choices[id] = [proposal]
                }
            }
        }

        return result
    }

    /// Fields the on-device model may fill: text fields and dropdowns the detectors left open.
    public static func modelEligibleFields(
        _ fields: [FormFieldDefinition],
        result: SelectionExtractionResult
    ) -> [FormFieldDefinition] {
        fields.filter { field in
            guard result.proposals[field.id] == nil, result.choices[field.id] == nil else { return false }
            switch field.kind {
            case .singleLine, .multiLine:
                return !isNumericField(field)
            case .dropdown:
                return !field.options.isEmpty
            default:
                return false
            }
        }
    }

    // MARK: Model validation

    /// Keeps only model proposals the selection supports: a known, eligible field; evidence that
    /// is a verbatim substring of the selection; every word of the value present in the evidence;
    /// any number in the value copied verbatim; and the field's own constraints.
    public static func validateModelProposals(
        _ proposals: [ModelFieldProposal],
        selection rawSelection: String,
        fields: [FormFieldDefinition]
    ) -> [String: SelectionCandidate] {
        let selection = String(rawSelection.prefix(maximumSelectionLength))
        let nsSelection = selection as NSString
        var accepted: [String: SelectionCandidate] = [:]

        for proposal in proposals {
            guard accepted[proposal.fieldID] == nil,
                  let field = fields.first(where: { $0.id == proposal.fieldID })
            else { continue }

            let evidence = proposal.evidence.trimmingCharacters(in: .whitespacesAndNewlines)
            var value = proposal.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !evidence.isEmpty, !value.isEmpty else { continue }

            let evidenceRange = nsSelection.range(of: evidence)
            guard evidenceRange.location != NSNotFound else { continue }

            switch field.kind {
            case .singleLine, .multiLine:
                guard !isNumericField(field) else { continue }
                if field.kind == .singleLine, value.contains(where: \.isNewline) { continue }
            case .dropdown:
                guard let option = FormValueResolver.canonicalOption(value, in: field.options) else { continue }
                value = option
            default:
                continue
            }

            guard value.count <= (field.maxLength ?? 200) else { continue }
            let evidenceWords = Set(words(in: evidence))
            guard words(in: value).allSatisfy(evidenceWords.contains) else { continue }
            if value.contains(where: \.isNumber),
               evidence.range(of: value, options: .caseInsensitive) == nil {
                continue
            }
            guard TemplateSyntax.validationErrors(value, for: field, context: ExpansionContext()).isEmpty else { continue }

            let evidenceSpan = SelectionSpan(evidenceRange)
            var highlight = evidenceSpan
            let inner = (evidence as NSString).range(of: value, options: .caseInsensitive)
            if inner.location != NSNotFound {
                highlight = SelectionSpan(location: evidenceRange.location + inner.location, length: inner.length)
            }
            accepted[field.id] = SelectionCandidate(
                value: value,
                evidence: evidence,
                evidenceSpan: evidenceSpan,
                highlightSpan: highlight,
                method: .model
            )
        }
        return accepted
    }

    // MARK: Detectors

    private static func dateCandidates(in selection: String, calendar: Calendar) -> [SelectionCandidate] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return [] }
        let nsSelection = selection as NSString
        return detector.matches(in: selection, range: NSRange(location: 0, length: nsSelection.length)).compactMap { match in
            guard let date = match.date else { return nil }
            let text = nsSelection.substring(with: match.range)
            // A bare time ("at 3pm") names no day.
            guard namesADay(text) else { return nil }
            return SelectionCandidate(
                value: TemplateSyntax.isoDateString(date, calendar: calendar),
                evidence: text,
                evidenceSpan: SelectionSpan(match.range),
                method: .detector
            )
        }
    }

    private static func namesADay(_ text: String) -> Bool {
        let lowered = text.lowercased()
        let dayWords = [
            "today", "tomorrow", "yesterday", "tonight",
            "mon", "tue", "wed", "thu", "fri", "sat", "sun",
            "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"
        ]
        if dayWords.contains(where: { lowered.contains($0) }) { return true }
        return lowered.range(of: #"\d{1,4}\s*[/.\-]\s*\d{1,2}"#, options: .regularExpression) != nil
    }

    private static func optionCandidates(in selection: String, options: [String]) -> [SelectionCandidate] {
        options.compactMap { option in
            let trimmed = option.trimmingCharacters(in: .whitespaces)
            guard trimmed.count >= 3 else { return nil }
            let pattern = #"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: trimmed) + #"(?![\p{L}\p{N}])"#
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
            let nsSelection = selection as NSString
            let matches = regex.matches(in: selection, range: NSRange(location: 0, length: nsSelection.length))
            guard let first = matches.first else { return nil }
            return SelectionCandidate(
                value: option,
                evidence: nsSelection.substring(with: first.range),
                evidenceSpan: SelectionSpan(first.range),
                method: .option
            )
        }
    }

    private static func textCandidates(
        for field: FormFieldDefinition,
        in selection: String,
        amounts: [SelectionCandidate],
        claimed: [SelectionSpan]
    ) -> [SelectionCandidate] {
        if let pattern = field.pattern, !pattern.isEmpty, let candidates = patternCandidates(in: selection, pattern: pattern, field: field) {
            return candidates
        }

        let words = Set(fieldWords(field))
        if !words.isDisjoint(with: ["email", "mail", "e-mail"]) {
            return regexCandidates(in: selection, pattern: #"[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}"#, options: [.caseInsensitive])
        }
        if !words.isDisjoint(with: ["url", "link", "website", "site", "web"]) {
            return detectorCandidates(in: selection, types: .link) { match in
                match.url.map { $0.scheme?.lowercased() != "mailto" } ?? false
            }
        }
        if !words.isDisjoint(with: ["phone", "tel", "telephone", "mobile", "cell", "fax"]) {
            return detectorCandidates(in: selection, types: .phoneNumber) { _ in true }
        }
        if !words.isDisjoint(with: amountWords) {
            return amounts
        }
        if !words.isDisjoint(with: identifierWords) {
            return regexCandidates(in: selection, pattern: identifierPattern, options: [])
                .filter { candidate in !claimed.contains { $0.overlaps(candidate.evidenceSpan) } }
        }
        if !words.isDisjoint(with: quantityWords) {
            return regexCandidates(in: selection, pattern: #"(?<![\w.])\d+(?:\.\d+)?(?![\w.])"#, options: [])
                .filter { candidate in !claimed.contains { $0.overlaps(candidate.evidenceSpan) } }
        }
        return []
    }

    /// Matches of the field's own `pattern=`. Nil when the pattern can't be used for searching
    /// (invalid, or it matches empty text such as `.*`).
    private static func patternCandidates(in selection: String, pattern: String, field: FormFieldDefinition) -> [SelectionCandidate]? {
        guard let regex = try? NSRegularExpression(pattern: "(?:\(pattern))"),
              regex.firstMatch(in: "", range: NSRange(location: 0, length: 0)) == nil
        else { return nil }
        let limit = min(field.maxLength ?? 120, 120)
        return regexCandidates(in: selection, regex: regex).filter { $0.value.count <= limit }
    }

    private static func regexCandidates(in selection: String, pattern: String, options: NSRegularExpression.Options) -> [SelectionCandidate] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        return regexCandidates(in: selection, regex: regex)
    }

    private static func regexCandidates(in selection: String, regex: NSRegularExpression) -> [SelectionCandidate] {
        let nsSelection = selection as NSString
        return regex.matches(in: selection, range: NSRange(location: 0, length: nsSelection.length)).compactMap { match in
            guard match.range.length > 0 else { return nil }
            let text = nsSelection.substring(with: match.range)
            return SelectionCandidate(value: text, evidence: text, evidenceSpan: SelectionSpan(match.range), method: .pattern)
        }
    }

    private static func detectorCandidates(
        in selection: String,
        types: NSTextCheckingResult.CheckingType,
        accept: (NSTextCheckingResult) -> Bool
    ) -> [SelectionCandidate] {
        guard let detector = try? NSDataDetector(types: types.rawValue) else { return [] }
        let nsSelection = selection as NSString
        return detector.matches(in: selection, range: NSRange(location: 0, length: nsSelection.length)).compactMap { match in
            guard accept(match) else { return nil }
            let text = nsSelection.substring(with: match.range)
            return SelectionCandidate(value: text, evidence: text, evidenceSpan: SelectionSpan(match.range), method: .detector)
        }
    }

    private static func uniqueByValue(_ candidates: [SelectionCandidate]) -> [SelectionCandidate] {
        var seen: Set<String> = []
        return candidates.filter { seen.insert($0.value.lowercased()).inserted }
    }

    // MARK: Field vocabulary

    private static let amountPattern = #"(?:[$€£¥]\s?\d[\d,]*(?:\.\d+)?|\d[\d,]*(?:\.\d+)?\s?(?:USD|EUR|GBP|CAD|AUD|JPY|dollars?|euros?)\b)"#
    private static let identifierPattern = #"(?<![\w\-#])(?:[A-Z][A-Z0-9]{1,9}-\d{1,10}|#\d{2,10}|[A-Z]{2,6}\d{3,12}|\d{3,12})(?![\w\-])"#
    private static let amountWords: Set<String> = ["amount", "price", "cost", "total", "fee", "budget", "payment", "sum", "salary", "balance", "due"]
    private static let identifierWords: Set<String> = ["id", "number", "no", "ticket", "order", "invoice", "reference", "ref", "case", "po", "tracking", "account", "issue", "bug", "pr", "confirmation", "booking", "sku"]
    private static let quantityWords: Set<String> = ["qty", "quantity", "count", "hours", "minutes", "days", "percent", "seats", "units"]

    /// Whether a field holds numbers or IDs, which only deterministic detectors may fill.
    public static func isNumericField(_ field: FormFieldDefinition) -> Bool {
        let words = Set(fieldWords(field))
        return !words.isDisjoint(with: amountWords)
            || !words.isDisjoint(with: identifierWords)
            || !words.isDisjoint(with: quantityWords)
            || !words.isDisjoint(with: ["phone", "tel", "telephone", "mobile", "cell", "fax", "email", "url", "link", "website"])
    }

    private static func fieldWords(_ field: FormFieldDefinition) -> [String] {
        words(in: TemplateSyntax.humanizedLabel(for: field.id) + " " + field.label)
    }

    private static func words(in text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }
}

// MARK: - Evidence excerpt

/// One piece of the quoted selection in the extraction banner.
public struct EvidenceExcerptSegment: Equatable, Sendable {
    public var text: String
    public var isEvidence: Bool

    public init(text: String, isEvidence: Bool) {
        self.text = text
        self.isEvidence = isEvidence
    }
}

public enum EvidenceExcerpt {
    /// The selection around the highlighted spans, as the banner quotes it: whitespace collapsed,
    /// distant parts joined with " … ", and "…" where the quote starts or ends mid-selection.
    public static func segments(
        selection: String,
        highlights: [SelectionSpan],
        context: Int = 60,
        maximumLength: Int = 280
    ) -> [EvidenceExcerptSegment] {
        let nsSelection = selection as NSString
        let length = nsSelection.length
        let spans = highlights
            .filter { $0.location >= 0 && $0.length > 0 && $0.end <= length }
            .sorted { $0.location < $1.location }

        guard !spans.isEmpty else {
            let collapsed = collapse(selection)
            guard collapsed.count > maximumLength else { return [EvidenceExcerptSegment(text: collapsed, isEvidence: false)] }
            let cut = String(collapsed.prefix(maximumLength))
            let trimmed = cut.range(of: " ", options: .backwards).map { String(cut[..<$0.lowerBound]) } ?? cut
            return [EvidenceExcerptSegment(text: trimmed + "…", isEvidence: false)]
        }

        // Windows of context around each highlight, merged when they touch.
        var windows: [(start: Int, end: Int)] = []
        for span in spans {
            let start = snapStart(max(0, span.location - context), in: nsSelection, limit: span.location)
            let end = snapEnd(min(length, span.end + context), in: nsSelection, limit: span.end)
            if let last = windows.last, start <= last.end {
                windows[windows.count - 1].end = max(last.end, end)
            } else {
                windows.append((start, end))
            }
        }

        var segments: [EvidenceExcerptSegment] = []
        func appendText(_ text: String, evidence: Bool) {
            guard !text.isEmpty else { return }
            if let last = segments.last, last.isEvidence == evidence {
                segments[segments.count - 1].text += text
            } else {
                segments.append(EvidenceExcerptSegment(text: text, isEvidence: evidence))
            }
        }

        if windows[0].start > 0 { appendText("…", evidence: false) }
        for (index, window) in windows.enumerated() {
            if index > 0 { appendText(" … ", evidence: false) }
            var cursor = window.start
            for span in spans where span.location >= window.start && span.end <= window.end {
                guard span.location >= cursor else { continue }
                appendText(collapse(nsSelection.substring(with: NSRange(location: cursor, length: span.location - cursor))), evidence: false)
                appendText(collapse(nsSelection.substring(with: span.range)), evidence: true)
                cursor = span.end
            }
            appendText(collapse(nsSelection.substring(with: NSRange(location: cursor, length: window.end - cursor))), evidence: false)
        }
        if let last = windows.last, last.end < length { appendText("…", evidence: false) }

        // Trim the outer whitespace the windows leave behind.
        if var first = segments.first, !first.isEvidence {
            first.text = String(first.text.drop { $0 == " " })
            segments[0] = first
        }
        if var last = segments.last, !last.isEvidence {
            while last.text.last == " " { last.text.removeLast() }
            segments[segments.count - 1] = last
        }
        return segments.filter { !$0.text.isEmpty }
    }

    private static func collapse(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    /// Moves a window start forward to a word boundary, unless that would pass `limit`.
    private static func snapStart(_ start: Int, in text: NSString, limit: Int) -> Int {
        guard start > 0 else { return 0 }
        var index = start
        while index < limit, index - start < 20 {
            if isSpace(text.character(at: index - 1)) { return index }
            index += 1
        }
        return start
    }

    /// Moves a window end back to a word boundary, unless that would pass `limit`.
    private static func snapEnd(_ end: Int, in text: NSString, limit: Int) -> Int {
        guard end < text.length else { return text.length }
        var index = end
        while index > limit, end - index < 20 {
            if isSpace(text.character(at: index)) { return index }
            index -= 1
        }
        return end
    }

    private static func isSpace(_ unit: unichar) -> Bool {
        unit == 0x20 || unit == 0x0A || unit == 0x0D || unit == 0x09
    }
}
