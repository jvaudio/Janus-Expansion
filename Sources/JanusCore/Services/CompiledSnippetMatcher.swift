import Foundation

public struct MatchResult: Equatable, Sendable {
    public var snippet: Snippet
    public var trigger: SnippetTrigger
    /// The trigger as it was typed, without the delimiter (it can differ in case from the
    /// defined trigger when the case mode ignores or propagates case).
    public var matchedText: String
    public var insertion: NormalizedInsertion
    /// The delimiter that completed an after-delimiter trigger, or nil for immediate triggers.
    public var delimiter: Character?
    /// Values of the trigger's named regex captures, keyed by group name. Pass them to the
    /// renderer as `mockedValues` so `{{name}}` and `{{field:name}}` resolve.
    public var captures: [String: String]
    /// The trigger's behavior after applying the Settings → Insertion defaults.
    public var behavior: ResolvedTriggerBehavior
    /// The typed letter case to carry into the output. `.unchanged` unless the case mode is propagate.
    public var caseStyle: TypedCaseStyle
    /// The smart collection prefix the trigger was typed with, if any.
    public var collectionPrefix: String?

    public init(
        snippet: Snippet,
        trigger: SnippetTrigger,
        matchedText: String,
        insertion: NormalizedInsertion,
        delimiter: Character? = nil,
        captures: [String: String] = [:],
        behavior: ResolvedTriggerBehavior = ResolvedTriggerBehavior(),
        caseStyle: TypedCaseStyle = .unchanged,
        collectionPrefix: String? = nil
    ) {
        self.snippet = snippet
        self.trigger = trigger
        self.matchedText = matchedText
        self.insertion = insertion
        self.delimiter = delimiter
        self.captures = captures
        self.behavior = behavior
        self.caseStyle = caseStyle
        self.collectionPrefix = collectionPrefix
    }

    /// Everything the user typed for this match, which the expansion removes: the trigger and
    /// the delimiter that completed it.
    public var typedText: String {
        matchedText + (delimiter.map { String($0) } ?? "")
    }

    /// The delimiter to type again after the expansion, when Keep the delimiter is on.
    public var delimiterToRetype: String? {
        guard behavior.keepDelimiter, let delimiter else { return nil }
        return String(delimiter)
    }
}

/// A trigger typed right after the literal bypass character, for example `\:gm`. It never
/// expands; the service may remove the bypass character so the literal trigger remains.
public struct LiteralBypassResult: Equatable, Sendable {
    public var snippet: Snippet
    public var trigger: SnippetTrigger
    public var bypassCharacter: String
    /// The trigger as typed, without the bypass character or delimiter.
    public var matchedText: String
    public var delimiter: Character?

    public init(snippet: Snippet, trigger: SnippetTrigger, bypassCharacter: String, matchedText: String, delimiter: Character? = nil) {
        self.snippet = snippet
        self.trigger = trigger
        self.bypassCharacter = bypassCharacter
        self.matchedText = matchedText
        self.delimiter = delimiter
    }

    /// The text immediately before the caret: bypass character, trigger, and delimiter.
    public var typedText: String {
        bypassCharacter + textAfterBypass
    }

    /// The text between the bypass character and the caret.
    public var textAfterBypass: String {
        matchedText + (delimiter.map { String($0) } ?? "")
    }
}

public enum MatchOutcome: Equatable, Sendable {
    case match(MatchResult)
    case literalBypass(LiteralBypassResult)
}

public struct CompiledSnippetMatcher: Sendable {
    private struct Entry: Sendable {
        var snippet: Snippet
        var trigger: SnippetTrigger
        var effectiveTrigger: String
        var behavior: ResolvedTriggerBehavior
        var collectionPrefix: String?
    }

    private struct RegexEntry: Sendable {
        var entry: Entry
        var regex: CompiledRegex
        var captureNames: [String]
        var validators: [String: CompiledRegex]
    }

    private final class CompiledRegex: @unchecked Sendable {
        let value: NSRegularExpression

        init(_ value: NSRegularExpression) {
            self.value = value
        }
    }

    /// The part of a buffer a trigger matched.
    private struct RawMatch {
        var typed: String
        /// The buffer before the typed trigger.
        var before: Substring
        var delimiter: Character?
        var captures: [String: String]
    }

    private let entries: [Entry]
    private let regexEntries: [RegexEntry]
    private let renderLibrary: JanusLibrary
    private let defaultPrefix: String

    /// A matcher with the default trigger behavior (expand immediately, exact case).
    public init(snippets: [Snippet], defaultPrefix: String) {
        self.init(snippets: snippets, defaultPrefix: defaultPrefix, insertion: .default)
    }

    /// A matcher that resolves each trigger against `insertion` defaults.
    public init(snippets: [Snippet], defaultPrefix: String, insertion: InsertionSettings) {
        var library = JanusLibrary(
            manifest: LibraryManifest(settings: JanusSettings(defaultPrefix: defaultPrefix)),
            snippets: snippets
        )
        library.manifest.settings.insertion = insertion
        self.init(library: library, smartCollections: [])
    }

    /// A matcher for a whole library: Settings → Insertion defaults, and smart collection
    /// prefixes (every member also expands as prefix + trigger).
    public init(library: JanusLibrary, now: Date = Date()) {
        self.init(library: library, smartCollections: library.manifest.smartCollections, now: now)
    }

    private init(library: JanusLibrary, smartCollections: [SmartCollection], now: Date = Date()) {
        let defaultPrefix = library.manifest.settings.defaultPrefix
        let defaults = library.manifest.settings.insertion
        var exact: [Entry] = []
        var regex: [RegexEntry] = []

        for snippet in library.snippets where snippet.trust == .trusted {
            for trigger in snippet.triggers {
                let value = Self.effectiveTrigger(trigger, defaultPrefix: defaultPrefix)
                let entry = Entry(
                    snippet: snippet,
                    trigger: trigger,
                    effectiveTrigger: value,
                    behavior: trigger.resolvedBehavior(defaults: defaults)
                )
                if trigger.kind == .regex {
                    if let compiled = Self.compileRegexEntry(entry) {
                        regex.append(compiled)
                    }
                } else if !value.isEmpty {
                    exact.append(entry)
                }
            }
        }

        for collection in smartCollections {
            let prefix = collection.prefix?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !prefix.isEmpty else { continue }
            let members = SmartCollectionService.snippets(in: collection, library: library, now: now)
            for snippet in members where snippet.trust == .trusted {
                for trigger in snippet.triggers where trigger.kind != .regex {
                    let bare = Self.bareTriggerValue(trigger, defaultPrefix: defaultPrefix)
                    guard !bare.isEmpty else { continue }
                    exact.append(Entry(
                        snippet: snippet,
                        trigger: trigger,
                        effectiveTrigger: prefix + bare,
                        behavior: trigger.resolvedBehavior(defaults: defaults),
                        collectionPrefix: prefix
                    ))
                }
            }
        }

        self.entries = exact.sorted { $0.effectiveTrigger.count > $1.effectiveTrigger.count }
        self.regexEntries = regex
        self.defaultPrefix = defaultPrefix
        var renderLibrary = JanusLibrary(
            manifest: LibraryManifest(settings: JanusSettings(defaultPrefix: defaultPrefix)),
            snippets: library.snippets
        )
        renderLibrary.manifest.settings.insertion = defaults
        self.renderLibrary = renderLibrary
    }

    // MARK: Matching

    /// The snippet to expand for `buffer`, or nil. A literal bypass never expands.
    public func match(buffer: String, focusedApplication: FocusedApplication?) -> MatchResult? {
        if case let .match(result) = evaluate(buffer: buffer, focusedApplication: focusedApplication) {
            return result
        }
        return nil
    }

    /// What `buffer` does: expand a snippet, or type a trigger literally after the bypass character.
    public func evaluate(buffer: String, focusedApplication: FocusedApplication?) -> MatchOutcome? {
        for entry in entries {
            guard let raw = Self.rawLiteralMatch(entry.effectiveTrigger, behavior: entry.behavior, buffer: buffer),
                  isAllowed(entry.snippet, focusedApplication: focusedApplication)
            else {
                continue
            }
            if let outcome = outcome(for: entry, raw: raw, definedTrigger: entry.effectiveTrigger, focusedApplication: focusedApplication) {
                return outcome
            }
        }

        for regexEntry in regexEntries {
            let entry = regexEntry.entry
            guard let raw = Self.rawRegexMatch(
                regexEntry.regex.value,
                captureNames: regexEntry.captureNames,
                behavior: entry.behavior,
                buffer: buffer
            ),
            Self.capturesAreValid(raw.captures, validators: regexEntry.validators),
            isAllowed(entry.snippet, focusedApplication: focusedApplication)
            else {
                continue
            }
            if let outcome = outcome(for: entry, raw: raw, definedTrigger: nil, focusedApplication: focusedApplication) {
                return outcome
            }
        }

        return nil
    }

    private func outcome(
        for entry: Entry,
        raw: RawMatch,
        definedTrigger: String?,
        focusedApplication: FocusedApplication?
    ) -> MatchOutcome? {
        let bypass = entry.behavior.literalBypassCharacter
        if entry.behavior.allowsLiteralBypass, !bypass.isEmpty, raw.before.hasSuffix(bypass) {
            return .literalBypass(LiteralBypassResult(
                snippet: entry.snippet,
                trigger: entry.trigger,
                bypassCharacter: bypass,
                matchedText: raw.typed,
                delimiter: raw.delimiter
            ))
        }

        if entry.trigger.wordBoundary, let previous = raw.before.last, previous.isLetter || previous.isNumber {
            return nil
        }

        let caseStyle = entry.behavior.caseMode == .propagate
            ? TypedCaseStyle.detect(typed: raw.typed, definedAs: definedTrigger)
            : .unchanged
        let rendered = ExpansionRenderer.render(
            snippet: entry.snippet,
            context: ExpansionContext(focusedApplication: focusedApplication, mockedValues: raw.captures),
            library: renderLibrary,
            defaultPrefix: defaultPrefix
        ).applying(caseStyle)

        return .match(MatchResult(
            snippet: entry.snippet,
            trigger: entry.trigger,
            matchedText: raw.typed,
            insertion: rendered.normalizedInsertion,
            delimiter: raw.delimiter,
            captures: raw.captures,
            behavior: entry.behavior,
            caseStyle: caseStyle,
            collectionPrefix: entry.collectionPrefix
        ))
    }

    /// Matches one trigger of `snippet` against `input`, ignoring trust and app scope. Used by
    /// previews and the test harness. In after-delimiter mode, input without a delimiter also
    /// matches, as if the delimiter had been typed.
    public static func matchTrigger(
        _ trigger: SnippetTrigger,
        of snippet: Snippet,
        input: String,
        defaultPrefix: String,
        insertion: InsertionSettings = .default
    ) -> MatchResult? {
        var snippet = snippet
        snippet.triggers = [trigger]
        snippet.trust = .trusted
        snippet.appScopes = []
        var library = JanusLibrary(
            manifest: LibraryManifest(settings: JanusSettings(defaultPrefix: defaultPrefix)),
            snippets: [snippet]
        )
        library.manifest.settings.insertion = insertion
        let matcher = CompiledSnippetMatcher(library: library, smartCollections: [])
        let behavior = trigger.resolvedBehavior(defaults: insertion)
        var candidates = [input]
        if behavior.expandMode == .afterDelimiter, let last = input.last, !behavior.isDelimiter(last) {
            candidates.append(input + String(Self.sampleDelimiter(for: behavior)))
        }
        for candidate in candidates {
            if case let .match(result) = matcher.evaluate(buffer: candidate, focusedApplication: nil) {
                var result = result
                if candidate != input {
                    result.delimiter = nil
                }
                return result
            }
        }
        return nil
    }

    private static func sampleDelimiter(for behavior: ResolvedTriggerBehavior) -> Character {
        for delimiter in TriggerDelimiter.allCases where behavior.delimiters.contains(delimiter) {
            switch delimiter {
            case .space: return " "
            case .tab: return "\t"
            case .return: return "\n"
            case .punctuation: return "."
            }
        }
        return " "
    }

    // MARK: Raw matching

    private static func splitDelimiter(
        _ buffer: String,
        behavior: ResolvedTriggerBehavior
    ) -> (body: Substring, delimiter: Character?)? {
        switch behavior.expandMode {
        case .immediately:
            return (buffer[...], nil)
        case .afterDelimiter:
            guard let last = buffer.last, behavior.isDelimiter(last) else { return nil }
            return (buffer.dropLast(), last)
        }
    }

    private static func rawLiteralMatch(
        _ trigger: String,
        behavior: ResolvedTriggerBehavior,
        buffer: String
    ) -> RawMatch? {
        guard let (body, delimiter) = splitDelimiter(buffer, behavior: behavior) else { return nil }
        let typed: Substring
        switch behavior.caseMode {
        case .match:
            guard body.hasSuffix(trigger) else { return nil }
            typed = body.suffix(trigger.count)
        case .ignore, .propagate:
            let tail = body.suffix(trigger.count)
            guard tail.count == trigger.count,
                  tail.compare(trigger, options: [.caseInsensitive]) == .orderedSame
            else {
                return nil
            }
            typed = tail
        }
        return RawMatch(
            typed: String(typed),
            before: body[..<typed.startIndex],
            delimiter: delimiter,
            captures: [:]
        )
    }

    private static func rawRegexMatch(
        _ regex: NSRegularExpression,
        captureNames: [String],
        behavior: ResolvedTriggerBehavior,
        buffer: String
    ) -> RawMatch? {
        guard let (body, delimiter) = splitDelimiter(buffer, behavior: behavior) else { return nil }
        let text = String(body)
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.matches(in: text, range: range).last,
              match.range.length > 0,
              match.range.location + match.range.length == range.length,
              let swiftRange = Range(match.range, in: text)
        else {
            return nil
        }

        var captures: [String: String] = [:]
        for name in captureNames {
            let captureRange = match.range(withName: name)
            guard captureRange.location != NSNotFound, let value = Range(captureRange, in: text) else { continue }
            captures[name] = String(text[value])
        }

        let typed = String(text[swiftRange])
        let beforeCount = text.distance(from: text.startIndex, to: swiftRange.lowerBound)
        return RawMatch(
            typed: typed,
            before: body.prefix(beforeCount),
            delimiter: delimiter,
            captures: captures
        )
    }

    private static func capturesAreValid(_ captures: [String: String], validators: [String: CompiledRegex]) -> Bool {
        for (name, validator) in validators {
            guard let value = captures[name], fullyMatches(value, regex: validator.value) else {
                return false
            }
        }
        return true
    }

    private static func compileRegexEntry(_ entry: Entry) -> RegexEntry? {
        let options: NSRegularExpression.Options = entry.behavior.caseMode == .match ? [] : [.caseInsensitive]
        guard let compiled = try? NSRegularExpression(pattern: entry.effectiveTrigger, options: options) else {
            return nil
        }
        var names = RegexTriggerSyntax.captureNames(in: entry.effectiveTrigger)
        for capture in entry.trigger.captures where !names.contains(capture.name) {
            names.append(capture.name)
        }
        var validators: [String: CompiledRegex] = [:]
        for capture in entry.trigger.captures {
            guard let pattern = capture.validationPattern, !pattern.isEmpty else { continue }
            guard let validator = wholeValueRegex(pattern) else {
                // An invalid validation pattern can never be satisfied.
                return nil
            }
            validators[capture.name] = CompiledRegex(validator)
        }
        return RegexEntry(entry: entry, regex: CompiledRegex(compiled), captureNames: names, validators: validators)
    }

    /// True when `pattern` matches the whole of `value`.
    public static func fullyMatches(_ value: String, pattern: String) -> Bool {
        guard let regex = wholeValueRegex(pattern) else { return false }
        return fullyMatches(value, regex: regex)
    }

    /// `pattern` anchored to the whole value.
    private static func wholeValueRegex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: "\\A(?:" + pattern + ")\\z")
    }

    private static func fullyMatches(_ value: String, regex: NSRegularExpression) -> Bool {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.firstMatch(in: value, range: range) != nil
    }

    // MARK: Trigger text

    public static func effectiveTrigger(_ trigger: SnippetTrigger, defaultPrefix: String) -> String {
        switch trigger.kind {
        case .prefix:
            if trigger.usesDefaultPrefix {
                return trigger.value.hasPrefix(defaultPrefix)
                    ? trigger.value
                    : defaultPrefix + trigger.value
            }
            return trigger.value
        case .exact, .regex:
            return trigger.value
        }
    }

    /// The trigger as its keycap shows it: regex triggers use their short form,
    /// for example `:ticket(…)`.
    public static func displayTrigger(_ trigger: SnippetTrigger, defaultPrefix: String) -> String {
        switch trigger.kind {
        case .regex:
            return RegexTriggerSyntax.displayForm(of: trigger.value)
        case .prefix, .exact:
            return effectiveTrigger(trigger, defaultPrefix: defaultPrefix)
        }
    }

    /// The trigger value without the default prefix, which smart collection prefixes precede.
    public static func bareTriggerValue(_ trigger: SnippetTrigger, defaultPrefix: String) -> String {
        if trigger.kind == .prefix, trigger.usesDefaultPrefix, !defaultPrefix.isEmpty, trigger.value.hasPrefix(defaultPrefix) {
            return String(trigger.value.dropFirst(defaultPrefix.count))
        }
        return trigger.value
    }

    private func isAllowed(_ snippet: Snippet, focusedApplication: FocusedApplication?) -> Bool {
        guard snippet.trust == .trusted else { return false }
        return AppScopeEvaluationService.evaluate(
            snippet: snippet,
            focusedApplication: focusedApplication
        ).isAllowed
    }

    public static func scopeDenialReason(snippet: Snippet, focusedApplication: FocusedApplication?) -> String? {
        let evaluation = AppScopeEvaluationService.evaluate(
            snippet: snippet,
            focusedApplication: focusedApplication
        )
        return evaluation.isAllowed ? nil : evaluation.message
    }
}
