import Foundation
import Testing
@testable import JanusCore

@Suite("Compiled snippet matcher")
struct CompiledSnippetMatcherTests {
    @Test("matches default-prefix triggers and cursor hints")
    func prefixMatch() {
        let snippet = Snippet(
            title: "Greeting",
            triggers: [SnippetTrigger(kind: .prefix, value: "gm", usesDefaultPrefix: true)],
            markdown: "Good morning $|$"
        )
        let matcher = CompiledSnippetMatcher(snippets: [snippet], defaultPrefix: ":")

        let result = matcher.match(buffer: "hello :gm", focusedApplication: nil)

        #expect(result?.matchedText == ":gm")
        #expect(result?.insertion.text == "Good morning ")
        #expect(result?.insertion.cursorOffset == 13)
    }

    @Test("does not double-prefix user-entered prefixed shortcuts")
    func avoidsDoublePrefix() {
        let trigger = SnippetTrigger(kind: .prefix, value: ":gm", usesDefaultPrefix: true)

        #expect(CompiledSnippetMatcher.effectiveTrigger(trigger, defaultPrefix: ":") == ":gm")
    }

    @Test("matches exact no-prefix triggers")
    func exactMatch() {
        let snippet = Snippet(
            title: "Task",
            triggers: [SnippetTrigger(kind: .exact, value: "- [ ] ")],
            markdown: "- [ ] $|$"
        )
        let matcher = CompiledSnippetMatcher(snippets: [snippet], defaultPrefix: ":")

        #expect(matcher.match(buffer: "- [ ] ", focusedApplication: nil)?.snippet.title == "Task")
    }

    @Test("honors disabled app scopes")
    func disabledAppScope() {
        let snippet = Snippet(
            title: "Private",
            triggers: [SnippetTrigger(kind: .prefix, value: "secret", usesDefaultPrefix: true)],
            appScopes: [AppScopeRule(bundleIdentifier: "com.apple.Terminal", isEnabled: false)],
            markdown: "hidden"
        )
        let matcher = CompiledSnippetMatcher(snippets: [snippet], defaultPrefix: ":")

        let terminal = FocusedApplication(bundleIdentifier: "com.apple.Terminal", processName: "Terminal")
        let notes = FocusedApplication(bundleIdentifier: "com.apple.Notes", processName: "Notes")

        #expect(matcher.match(buffer: ":secret", focusedApplication: terminal) == nil)
        #expect(matcher.match(buffer: ":secret", focusedApplication: notes)?.snippet.title == "Private")
    }

    @Test("evaluates app scope preview states")
    func appScopeEvaluationStates() {
        let unrestricted = Snippet(
            title: "Everywhere",
            triggers: [SnippetTrigger(kind: .prefix, value: "all", usesDefaultPrefix: true)],
            markdown: "all"
        )
        let scoped = Snippet(
            title: "Scoped",
            triggers: [SnippetTrigger(kind: .prefix, value: "scoped", usesDefaultPrefix: true)],
            appScopes: [
                AppScopeRule(bundleIdentifier: "com.apple.Notes", processNameRegex: "Notes", isEnabled: true),
                AppScopeRule(bundleIdentifier: "com.apple.Terminal", isEnabled: false)
            ],
            markdown: "scoped"
        )
        let notes = FocusedApplication(bundleIdentifier: "com.apple.Notes", processName: "Notes")
        let terminal = FocusedApplication(bundleIdentifier: "com.apple.Terminal", processName: "Terminal")
        let safari = FocusedApplication(bundleIdentifier: "com.apple.Safari", processName: "Safari")

        #expect(AppScopeEvaluationService.evaluate(snippet: unrestricted, focusedApplication: nil).status == .unrestricted)
        #expect(AppScopeEvaluationService.evaluate(snippet: scoped, focusedApplication: nil).status == .missingFocusedApplication)
        #expect(AppScopeEvaluationService.evaluate(snippet: scoped, focusedApplication: notes).status == .allowedByMatchingRule)
        #expect(AppScopeEvaluationService.evaluate(snippet: scoped, focusedApplication: terminal).status == .blockedByMatchingRule)
        #expect(AppScopeEvaluationService.evaluate(snippet: scoped, focusedApplication: safari).status == .allowedByDefaultNoMatch)
    }

    @Test("global app rules block expansion and deny conflicting rules")
    func globalAppRuleEvaluationStates() {
        let passwordManager = FocusedApplication(
            bundleIdentifier: "com.1password.1password",
            processName: "1Password"
        )
        let notes = FocusedApplication(bundleIdentifier: "com.apple.Notes", processName: "Notes")
        let rules = [
            AppRule(
                name: "Allow 1Password",
                scope: AppScopeRule(processNameRegex: "1Password", isEnabled: true)
            ),
            AppRule(
                name: "Disable password managers",
                scope: AppScopeRule(processNameRegex: "1Password|Keychain", isEnabled: false)
            )
        ]

        #expect(AppScopeEvaluationService.evaluate(appRules: [], focusedApplication: nil).status == .unrestricted)
        #expect(AppScopeEvaluationService.evaluate(appRules: rules, focusedApplication: nil).status == .missingFocusedApplication)
        #expect(AppScopeEvaluationService.evaluate(appRules: rules, focusedApplication: passwordManager).status == .blockedByMatchingRule)
        #expect(AppScopeEvaluationService.evaluate(appRules: rules, focusedApplication: notes).status == .allowedByDefaultNoMatch)
    }

    @Test("supports regex triggers")
    func regexMatch() {
        let snippet = Snippet(
            title: "Greeting Regex",
            triggers: [SnippetTrigger(kind: .regex, value: #":hello\((?<name>.*)\)"#)],
            markdown: "Hello"
        )
        let matcher = CompiledSnippetMatcher(snippets: [snippet], defaultPrefix: ":")

        #expect(matcher.match(buffer: "x :hello(Jerry)", focusedApplication: nil)?.matchedText == ":hello(Jerry)")
    }
}
