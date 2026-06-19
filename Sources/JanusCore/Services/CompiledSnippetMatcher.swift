import Foundation

public struct MatchResult: Equatable, Sendable {
    public var snippet: Snippet
    public var trigger: SnippetTrigger
    public var matchedText: String
    public var insertion: NormalizedInsertion

    public init(snippet: Snippet, trigger: SnippetTrigger, matchedText: String, insertion: NormalizedInsertion) {
        self.snippet = snippet
        self.trigger = trigger
        self.matchedText = matchedText
        self.insertion = insertion
    }
}

public struct CompiledSnippetMatcher: Sendable {
    private struct Entry: Sendable {
        var snippet: Snippet
        var trigger: SnippetTrigger
        var effectiveTrigger: String
    }

    private struct RegexEntry: Sendable {
        var entry: Entry
        var regex: CompiledRegex
    }

    private final class CompiledRegex: @unchecked Sendable {
        let value: NSRegularExpression

        init(_ value: NSRegularExpression) {
            self.value = value
        }
    }

    private let entries: [Entry]
    private let regexEntries: [RegexEntry]
    private let snippets: [Snippet]
    private let defaultPrefix: String

    public init(snippets: [Snippet], defaultPrefix: String) {
        var exact: [Entry] = []
        var regex: [RegexEntry] = []

        for snippet in snippets where snippet.trust == .trusted {
            for trigger in snippet.triggers {
                let value = Self.effectiveTrigger(trigger, defaultPrefix: defaultPrefix)
                let entry = Entry(snippet: snippet, trigger: trigger, effectiveTrigger: value)
                if trigger.kind == .regex {
                    if let compiled = try? NSRegularExpression(pattern: value) {
                        regex.append(RegexEntry(entry: entry, regex: CompiledRegex(compiled)))
                    }
                } else {
                    exact.append(entry)
                }
            }
        }

        self.entries = exact.sorted { $0.effectiveTrigger.count > $1.effectiveTrigger.count }
        self.regexEntries = regex
        self.snippets = snippets
        self.defaultPrefix = defaultPrefix
    }

    public func match(buffer: String, focusedApplication: FocusedApplication?) -> MatchResult? {
        for entry in entries {
            guard buffer.hasSuffix(entry.effectiveTrigger), isAllowed(entry.snippet, focusedApplication: focusedApplication) else {
                continue
            }

            if entry.trigger.wordBoundary, !hasWordBoundary(before: entry.effectiveTrigger, in: buffer) {
                continue
            }

            return MatchResult(
                snippet: entry.snippet,
                trigger: entry.trigger,
                matchedText: entry.effectiveTrigger,
                insertion: ExpansionRenderer.render(
                    snippet: entry.snippet,
                    context: ExpansionContext(focusedApplication: focusedApplication),
                    library: renderLibrary,
                    defaultPrefix: defaultPrefix
                ).normalizedInsertion
            )
        }

        for regexEntry in regexEntries where isAllowed(regexEntry.entry.snippet, focusedApplication: focusedApplication) {
            let entry = regexEntry.entry
            let range = NSRange(buffer.startIndex..<buffer.endIndex, in: buffer)
            guard let match = regexEntry.regex.value.matches(in: buffer, range: range).last,
                  match.range.location + match.range.length == range.length,
                  let swiftRange = Range(match.range, in: buffer)
            else {
                continue
            }

            return MatchResult(
                snippet: entry.snippet,
                trigger: entry.trigger,
                matchedText: String(buffer[swiftRange]),
                insertion: ExpansionRenderer.render(
                    snippet: entry.snippet,
                    context: ExpansionContext(focusedApplication: focusedApplication),
                    library: renderLibrary,
                    defaultPrefix: defaultPrefix
                ).normalizedInsertion
            )
        }

        return nil
    }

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

    private func hasWordBoundary(before trigger: String, in buffer: String) -> Bool {
        guard buffer.count > trigger.count else { return true }
        let index = buffer.index(buffer.endIndex, offsetBy: -trigger.count - 1)
        return !buffer[index].isLetter && !buffer[index].isNumber
    }

    private var renderLibrary: JanusLibrary {
        JanusLibrary(
            manifest: LibraryManifest(settings: JanusSettings(defaultPrefix: defaultPrefix)),
            snippets: snippets
        )
    }

    private func isAllowed(_ snippet: Snippet, focusedApplication: FocusedApplication?) -> Bool {
        guard snippet.trust == .trusted else { return false }
        guard !snippet.appScopes.isEmpty else { return true }
        guard let focusedApplication else { return false }

        for scope in snippet.appScopes {
            if matches(scope, focusedApplication: focusedApplication) {
                return scope.isEnabled
            }
        }

        return true
    }

    public static func scopeDenialReason(snippet: Snippet, focusedApplication: FocusedApplication?) -> String? {
        guard !snippet.appScopes.isEmpty else { return nil }
        guard let focusedApplication else {
            return "Snippet has app scopes, but no focused app context is available."
        }

        for scope in snippet.appScopes {
            guard matches(scope, focusedApplication: focusedApplication) else { continue }
            if !scope.isEnabled {
                return "Snippet is disabled for \(focusedApplication.processName)."
            }
            return nil
        }

        return nil
    }

    private static func matches(_ scope: AppScopeRule, focusedApplication: FocusedApplication) -> Bool {
        if let bundleIdentifier = scope.bundleIdentifier,
           bundleIdentifier != focusedApplication.bundleIdentifier {
            return false
        }

        if let processNameRegex = scope.processNameRegex,
           focusedApplication.processName.range(of: processNameRegex, options: .regularExpression) == nil {
            return false
        }

        if let windowTitleRegex = scope.windowTitleRegex {
            guard let windowTitle = focusedApplication.windowTitle,
                  windowTitle.range(of: windowTitleRegex, options: .regularExpression) != nil
            else {
                return false
            }
        }

        return true
    }

    private func matches(_ scope: AppScopeRule, focusedApplication: FocusedApplication) -> Bool {
        Self.matches(scope, focusedApplication: focusedApplication)
    }
}
