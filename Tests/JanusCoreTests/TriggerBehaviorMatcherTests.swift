import Foundation
import Testing
@testable import JanusCore

@Suite("Trigger behavior matching")
struct TriggerBehaviorMatcherTests {
    private func greeting(
        caseMode: TriggerCaseMode? = nil,
        expandMode: TriggerExpandMode? = nil,
        keepDelimiter: Bool? = nil,
        wholeWord: Bool = false,
        allowsLiteralBypass: Bool = true,
        markdown: String = "good morning Jerry"
    ) -> Snippet {
        Snippet(
            title: "Good Morning",
            triggers: [SnippetTrigger(
                kind: .prefix,
                value: "gm",
                usesDefaultPrefix: true,
                wordBoundary: wholeWord,
                expandMode: expandMode,
                caseMode: caseMode,
                keepDelimiter: keepDelimiter,
                allowsLiteralBypass: allowsLiteralBypass
            )],
            markdown: markdown
        )
    }

    private func matcher(_ snippets: [Snippet], insertion: InsertionSettings = .default) -> CompiledSnippetMatcher {
        CompiledSnippetMatcher(snippets: snippets, defaultPrefix: ":", insertion: insertion)
    }

    // MARK: Letter case

    @Test("match mode only expands the exact letter case")
    func exactCase() {
        let matcher = matcher([greeting(caseMode: .match)])

        #expect(matcher.match(buffer: ":gm", focusedApplication: nil)?.insertion.text == "good morning Jerry")
        #expect(matcher.match(buffer: ":GM", focusedApplication: nil) == nil)
        #expect(matcher.match(buffer: ":Gm", focusedApplication: nil) == nil)
    }

    @Test("ignore mode expands any letter case without changing the output")
    func ignoreCase() {
        let matcher = matcher([greeting(caseMode: .ignore)])
        let result = matcher.match(buffer: "hi :GM", focusedApplication: nil)

        #expect(result?.matchedText == ":GM")
        #expect(result?.caseStyle == .unchanged)
        #expect(result?.insertion.text == "good morning Jerry")
    }

    @Test("propagate mode carries the typed case into the output")
    func propagateCase() {
        let matcher = matcher([greeting(caseMode: .propagate)])

        #expect(matcher.match(buffer: ":gm", focusedApplication: nil)?.insertion.text == "good morning Jerry")
        let capitalized = matcher.match(buffer: ":Gm", focusedApplication: nil)
        #expect(capitalized?.caseStyle == .capitalized)
        #expect(capitalized?.insertion.text == "Good morning Jerry")
        let shouted = matcher.match(buffer: ":GM", focusedApplication: nil)
        #expect(shouted?.caseStyle == .uppercased)
        #expect(shouted?.insertion.text == "GOOD MORNING JERRY")
        #expect(shouted?.matchedText == ":GM")
    }

    @Test("propagated case keeps the cursor hint in place")
    func propagateKeepsCursor() {
        let snippet = greeting(caseMode: .propagate, markdown: "hello $|$ world")
        let result = matcher([snippet]).match(buffer: ":GM", focusedApplication: nil)

        #expect(result?.insertion.text == "HELLO  WORLD")
        #expect(result?.insertion.cursorOffset == 6)
    }

    @Test("triggers inherit the Settings → Insertion letter case")
    func inheritsDefaultCase() {
        var defaults = InsertionSettings()
        defaults.caseMode = .propagate
        let inherited = matcher([greeting()], insertion: defaults)
        let overridden = matcher([greeting(caseMode: .match)], insertion: defaults)

        #expect(inherited.match(buffer: ":GM", focusedApplication: nil)?.insertion.text == "GOOD MORNING JERRY")
        #expect(overridden.match(buffer: ":GM", focusedApplication: nil) == nil)
    }

    @Test("legacy propagateCase is applied by the matcher")
    func legacyPropagateFlag() {
        let snippet = Snippet(
            title: "Legacy",
            triggers: [SnippetTrigger(kind: .prefix, value: "gm", usesDefaultPrefix: true, propagateCase: true)],
            markdown: "good morning"
        )
        #expect(matcher([snippet]).match(buffer: ":Gm", focusedApplication: nil)?.insertion.text == "Good morning")
    }

    @Test("typed case detection")
    func caseDetection() {
        #expect(TypedCaseStyle.detect(typed: ":gm", definedAs: ":gm") == .unchanged)
        #expect(TypedCaseStyle.detect(typed: ":Gm", definedAs: ":gm") == .capitalized)
        #expect(TypedCaseStyle.detect(typed: ":GM", definedAs: ":gm") == .uppercased)
        #expect(TypedCaseStyle.detect(typed: ":gM", definedAs: ":gm") == .unchanged)
        // One letter in uppercase capitalizes rather than shouting.
        #expect(TypedCaseStyle.detect(typed: ":G", definedAs: ":g") == .capitalized)
        #expect(TypedCaseStyle.detect(typed: ":42", definedAs: ":42") == .unchanged)
        // A trigger defined in capitals and typed as defined changes nothing.
        #expect(TypedCaseStyle.detect(typed: "ASAP", definedAs: "ASAP") == .unchanged)
        #expect(TypedCaseStyle.capitalized.apply(to: "— hello") == "— Hello")
    }

    @Test("case styles drop rich representations only when the text changes")
    func caseStyleOnRenderedInsertion() {
        let rendered = RenderedInsertion(text: "hello", markdown: "**hello**", html: "<b>hello</b>")

        #expect(rendered.applying(.unchanged) == rendered)
        let upper = rendered.applying(.uppercased)
        #expect(upper.text == "HELLO")
        #expect(upper.html == nil)
        #expect(upper.markdown == nil)
        let digits = RenderedInsertion(text: "42", html: "<b>42</b>")
        #expect(digits.applying(.uppercased).html == "<b>42</b>")
    }

    // MARK: Delimiters

    @Test("after-delimiter triggers wait for a delimiter and report it")
    func afterDelimiter() {
        let matcher = matcher([greeting(expandMode: .afterDelimiter)])

        #expect(matcher.match(buffer: ":gm", focusedApplication: nil) == nil)
        let spaced = matcher.match(buffer: "hi :gm ", focusedApplication: nil)
        #expect(spaced?.matchedText == ":gm")
        #expect(spaced?.delimiter == " ")
        #expect(spaced?.typedText == ":gm ")
        #expect(spaced?.delimiterToRetype == nil)
        #expect(matcher.match(buffer: ":gm\t", focusedApplication: nil)?.delimiter == "\t")
        #expect(matcher.match(buffer: ":gm\r", focusedApplication: nil)?.delimiter == "\r")
        #expect(matcher.match(buffer: ":gmx ", focusedApplication: nil) == nil)
        // Punctuation is off by default.
        #expect(matcher.match(buffer: ":gm.", focusedApplication: nil) == nil)
    }

    @Test("the delimiter set comes from Settings → Insertion")
    func delimiterSet() {
        var defaults = InsertionSettings()
        defaults.expandMode = .afterDelimiter
        defaults.delimiters = [.punctuation]
        let matcher = matcher([greeting()], insertion: defaults)

        #expect(matcher.match(buffer: ":gm.", focusedApplication: nil)?.delimiter == ".")
        #expect(matcher.match(buffer: ":gm,", focusedApplication: nil)?.delimiter == ",")
        #expect(matcher.match(buffer: ":gm ", focusedApplication: nil) == nil)
    }

    @Test("keep the delimiter retypes it after the expansion")
    func keepDelimiter() {
        var defaults = InsertionSettings()
        defaults.keepDelimiter = true
        let inherited = matcher([greeting(expandMode: .afterDelimiter)], insertion: defaults)
        let overridden = matcher([greeting(expandMode: .afterDelimiter, keepDelimiter: false)], insertion: defaults)

        #expect(inherited.match(buffer: ":gm ", focusedApplication: nil)?.delimiterToRetype == " ")
        #expect(overridden.match(buffer: ":gm ", focusedApplication: nil)?.delimiterToRetype == nil)
    }

    @Test("immediate triggers keep expanding as soon as they are typed")
    func immediateUnchanged() {
        let result = matcher([greeting()]).match(buffer: ":gm", focusedApplication: nil)
        #expect(result?.delimiter == nil)
        #expect(result?.typedText == ":gm")
    }

    // MARK: Literal bypass and whole words

    @Test("the literal bypass character stops a trigger from expanding")
    func literalBypass() {
        let matcher = matcher([greeting()])
        let outcome = matcher.evaluate(buffer: "type \\:gm", focusedApplication: nil)

        #expect(matcher.match(buffer: "type \\:gm", focusedApplication: nil) == nil)
        guard case let .literalBypass(bypass) = outcome else {
            Issue.record("Expected a literal bypass")
            return
        }
        #expect(bypass.bypassCharacter == "\\")
        #expect(bypass.typedText == "\\:gm")
        #expect(bypass.textAfterBypass == ":gm")
    }

    @Test("literal bypass honors the trigger switch, custom characters, and delimiters")
    func literalBypassOptions() {
        #expect(matcher([greeting(allowsLiteralBypass: false)]).match(buffer: "\\:gm", focusedApplication: nil) != nil)

        var custom = InsertionSettings()
        custom.literalBypassCharacter = "!"
        let customMatcher = matcher([greeting()], insertion: custom)
        #expect(customMatcher.match(buffer: "\\:gm", focusedApplication: nil) != nil)
        #expect(customMatcher.match(buffer: "!:gm", focusedApplication: nil) == nil)

        let delimited = matcher([greeting(expandMode: .afterDelimiter)]).evaluate(buffer: "\\:gm ", focusedApplication: nil)
        guard case let .literalBypass(bypass) = delimited else {
            Issue.record("Expected a literal bypass")
            return
        }
        #expect(bypass.delimiter == " ")
        #expect(bypass.textAfterBypass == ":gm ")
    }

    @Test("whole words only won't expand inside a longer word")
    func wholeWords() {
        let snippet = Snippet(
            title: "Thanks",
            triggers: [SnippetTrigger(kind: .exact, value: "ty", wordBoundary: true)],
            markdown: "thank you"
        )
        let matcher = matcher([snippet])

        #expect(matcher.match(buffer: "pretty", focusedApplication: nil) == nil)
        #expect(matcher.match(buffer: "ok ty", focusedApplication: nil)?.insertion.text == "thank you")
        #expect(matcher.match(buffer: "ty", focusedApplication: nil) != nil)
    }

    // MARK: Regex captures

    private var ticket: Snippet {
        Snippet(
            title: "Ticket Link",
            triggers: [SnippetTrigger(kind: .regex, value: #":ticket\((?<id>\d+)\)"#)],
            markdown: "https://support.janus.app/t/{{id}}"
        )
    }

    @Test("regex named captures render into the template")
    func regexCaptures() {
        let result = matcher([ticket]).match(buffer: "see :ticket(4821)", focusedApplication: nil)

        #expect(result?.matchedText == ":ticket(4821)")
        #expect(result?.captures == ["id": "4821"])
        #expect(result?.insertion.text == "https://support.janus.app/t/4821")
    }

    @Test("captured values must pass their validation pattern")
    func regexValidation() {
        var snippet = ticket
        snippet.triggers[0].captures = [TriggerCapture(name: "id", validationPattern: #"\d{4}"#)]
        let matcher = matcher([snippet])

        #expect(matcher.match(buffer: ":ticket(12)", focusedApplication: nil) == nil)
        #expect(matcher.match(buffer: ":ticket(12345)", focusedApplication: nil) == nil)
        #expect(matcher.match(buffer: ":ticket(1234)", focusedApplication: nil)?.captures["id"] == "1234")

        snippet.triggers[0].captures = [TriggerCapture(name: "id", validationPattern: "(")]
        #expect(self.matcher([snippet]).match(buffer: ":ticket(1234)", focusedApplication: nil) == nil)
    }

    @Test("regex triggers honor case modes and delimiters")
    func regexBehavior() {
        var snippet = ticket
        snippet.triggers[0].caseMode = .ignore
        snippet.triggers[0].expandMode = .afterDelimiter
        let matcher = matcher([snippet])

        #expect(matcher.match(buffer: ":TICKET(7)", focusedApplication: nil) == nil)
        let result = matcher.match(buffer: ":TICKET(7) ", focusedApplication: nil)
        #expect(result?.captures["id"] == "7")
        #expect(result?.delimiter == " ")
        #expect(result?.matchedText == ":TICKET(7)")
    }

    @Test("regex triggers show a short form and a capture note")
    func regexDisplay() {
        let trigger = ticket.triggers[0]

        #expect(RegexTriggerSyntax.displayForm(of: trigger.value) == ":ticket(…)")
        #expect(CompiledSnippetMatcher.displayTrigger(trigger, defaultPrefix: ":") == ":ticket(…)")
        #expect(RegexTriggerSyntax.captureNames(in: trigger.value) == ["id"])
        #expect(RegexTriggerSyntax.example(for: trigger.value) == ":ticket(4821)")
        #expect(RegexTriggerSyntax.note(for: trigger) == #"Captures (?<id>\d+) → {{id}} · type :ticket(4821)"#)
        #expect(RegexTriggerSyntax.exampleCaptures(for: trigger) == ["id": "4821"])
        #expect(RegexTriggerSyntax.exampleCaptures(for: SnippetTrigger(kind: .prefix, value: "gm")).isEmpty)

        #expect(RegexTriggerSyntax.displayForm(of: #":hello\((?<name>.*)\)"#) == ":hello(…)")
        #expect(RegexTriggerSyntax.example(for: #":hello\((?<name>.*)\)"#) == ":hello(text)")
        #expect(RegexTriggerSyntax.displayForm(of: ":ticket-99-[0-9]+") == ":ticket-99-…")
        #expect(RegexTriggerSyntax.example(for: ":ticket-99-[0-9]+") == ":ticket-99-4821")
        #expect(RegexTriggerSyntax.displayForm(of: "^:d{2}$") == ":dd")
    }

    @Test("capture notes omit the example when one can't be generated")
    func regexNoteFallbacks() {
        let backreference = SnippetTrigger(kind: .regex, value: #":(?<word>\w+)-\k<word>"#)
        #expect(RegexTriggerSyntax.note(for: backreference) == #"Captures (?<word>\w+) → {{word}}"#)

        let plain = SnippetTrigger(kind: .regex, value: ":ticket-[0-9]+")
        #expect(RegexTriggerSyntax.note(for: plain) == "Regular expression")

        var validated = SnippetTrigger(kind: .regex, value: #":id\((?<id>\d+)\)"#)
        validated.captures = [TriggerCapture(name: "id", validationPattern: "9+")]
        #expect(RegexTriggerSyntax.note(for: validated) == #"Captures (?<id>\d+) → {{id}}"#)
    }

    // MARK: Smart collection prefixes

    @Test("smart collection prefixes expand every member as prefix + trigger")
    func smartCollectionPrefix() {
        let work = SnippetFolder.defaults[0].id
        let member = Snippet(
            title: "Good Morning",
            folderID: work,
            triggers: [SnippetTrigger(kind: .prefix, value: "gm", usesDefaultPrefix: true)],
            markdown: "Good morning"
        )
        let outsider = Snippet(
            title: "Signature",
            triggers: [SnippetTrigger(kind: .prefix, value: "sig", usesDefaultPrefix: true)],
            markdown: "Best"
        )
        var library = JanusLibrary(snippets: [member, outsider])
        library.manifest.smartCollections = [
            SmartCollection(name: "Mail Replies", rule: SmartCollectionRule(conditions: [.folder(work)]), prefix: ";m"),
            SmartCollection(name: "No prefix", rule: SmartCollectionRule(conditions: []))
        ]
        let matcher = CompiledSnippetMatcher(library: library)

        let prefixed = matcher.match(buffer: "hi ;mgm", focusedApplication: nil)
        #expect(prefixed?.snippet.title == "Good Morning")
        #expect(prefixed?.collectionPrefix == ";m")
        #expect(prefixed?.matchedText == ";mgm")
        #expect(matcher.match(buffer: ":gm", focusedApplication: nil)?.collectionPrefix == nil)
        #expect(matcher.match(buffer: ";msig", focusedApplication: nil) == nil)
    }

    @Test("smart collection prefixes don't repeat a typed default prefix")
    func bareTriggerValue() {
        let prefixed = SnippetTrigger(kind: .prefix, value: ":gm", usesDefaultPrefix: true)
        let exact = SnippetTrigger(kind: .exact, value: "- [ ] ")

        #expect(CompiledSnippetMatcher.bareTriggerValue(prefixed, defaultPrefix: ":") == "gm")
        #expect(CompiledSnippetMatcher.bareTriggerValue(exact, defaultPrefix: ":") == "- [ ] ")
    }

    // MARK: Previews

    @Test("single-trigger matching treats a missing delimiter as typed")
    func previewMatching() {
        let snippet = greeting(caseMode: .propagate, expandMode: .afterDelimiter)
        let result = CompiledSnippetMatcher.matchTrigger(snippet.triggers[0], of: snippet, input: ":GM", defaultPrefix: ":")

        #expect(result?.matchedText == ":GM")
        #expect(result?.delimiter == nil)
        #expect(result?.caseStyle == .uppercased)
    }

    @Test("previews render regex captures and propagated case")
    func previewCaptures() {
        let captured = SnippetPreviewService.preview(snippet: ticket, triggerInput: ":ticket(99)")
        #expect(captured.status == .ready)
        #expect(captured.rendered.text == "https://support.janus.app/t/99")

        let shouted = SnippetPreviewService.preview(snippet: greeting(caseMode: .propagate), triggerInput: ":GM")
        #expect(shouted.rendered.text == "GOOD MORNING JERRY")
        #expect(shouted.matchedTrigger == ":GM")
    }

    // MARK: Text transforms

    @Test("continuation lines follow the indentation of the typed line")
    func indentation() {
        #expect(InsertionTextTransform.lineIndentation(before: "func a() {\n    :log") == "    ")
        #expect(InsertionTextTransform.lineIndentation(before: "\t\tx") == "\t\t")

        let indented = InsertionTextTransform.indentContinuationLines(
            "if x {\n$\n\n}",
            cursorOffset: 8,
            indentation: "  "
        )
        #expect(indented.text == "if x {\n  $\n\n  }")
        #expect(indented.cursorOffset == 10)
        #expect(InsertionTextTransform.isCodeEditor(bundleIdentifier: "com.apple.dt.Xcode"))
        #expect(!InsertionTextTransform.isCodeEditor(bundleIdentifier: "com.apple.mail"))
    }
}
