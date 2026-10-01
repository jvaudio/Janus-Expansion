import Foundation
import Testing
@testable import JanusCore

@Suite("Suggested test cases")
struct SuggestedTestCaseTests {
    private let reference = TemplateSyntax.date(fromISO: "2026-09-28")!

    private var followUp: Snippet {
        Snippet(
            title: "Follow-up",
            triggers: [SnippetTrigger(kind: .prefix, value: "fu", usesDefaultPrefix: true)],
            markdown: "Hi {{field:name|label=Name|required}}, due {{date:due|+3bd|MMM d|label=Due}}."
                + "{{#optional attach|label=Attachment}} See attached.{{/optional}}"
        )
    }

    private var context: ExpansionContext {
        ExpansionContext(currentDate: reference, localeIdentifier: "en_US_POSIX")
    }

    @Test("derives cases from the snippet's fields")
    func derivesCases() {
        let cases = SuggestedTestCaseService.suggestions(for: followUp, referenceDate: reference)
        let names = cases.map(\.name)

        #expect(names.contains("Long name"))
        #expect(names.contains("Unicode"))
        #expect(names.contains("Optional section off"))
        #expect(names.contains("Date in the past"))
        #expect(cases.first { $0.name == "Unicode" }?.input == "name = “Zoë 日本”")
        #expect(cases.first { $0.name == "Optional section off" }?.input == "attach = off")
        #expect(cases.first { $0.name == "Date in the past" }?.input == "due = Aug 1")
        #expect(cases.first { $0.name == "Date in the past" }?.expectation == .rejection)
        #expect(cases.count <= SuggestedTestCaseService.maximumCases)
    }

    @Test("a case needs an approved expectation before it can pass")
    func needsExpectationUntilApproved() throws {
        let snippet = followUp
        let unicode = try #require(SuggestedTestCaseService.suggestions(for: snippet, referenceDate: reference).first { $0.intent == .unicode })

        let first = SuggestedTestCaseService.run(unicode, snippet: snippet, context: context, approved: nil)
        #expect(first.status == .needsExpectation)
        #expect(first.note == "Approve the output to lock it in")
        #expect(first.renderedText.contains("Zoë 日本"))

        let approval = SuggestedTestCaseService.approval(for: first, snippetID: snippet.id)
        let second = SuggestedTestCaseService.run(unicode, snippet: snippet, context: context, approved: approval)
        #expect(second.status == .pass)
        #expect(second.note == "Characters preserved")

        var edited = snippet
        edited.markdown = edited.markdown.replacingOccurrences(of: "Hi ", with: "Hello ")
        let third = SuggestedTestCaseService.run(unicode, snippet: edited, context: context, approved: approval)
        #expect(third.status == .fail)
        #expect(third.note.hasPrefix("Output changed — it rendered “Hello Zoë"))
    }

    @Test("approved rejections pass when validation rejects and fail with the rendered value")
    func rejectionExpectations() throws {
        let guarded = followUp
        var guardedMin = guarded
        guardedMin.markdown = guardedMin.markdown.replacingOccurrences(of: "|label=Due}}", with: "|min=today|label=Due}}")

        let pastCase = try #require(SuggestedTestCaseService.suggestions(for: guardedMin, referenceDate: reference).first { $0.intent == .pastDate })
        let unapproved = SuggestedTestCaseService.run(pastCase, snippet: guardedMin, context: context, approved: nil)
        #expect(unapproved.status == .needsExpectation)
        let approval = SuggestedTestCaseService.approval(for: unapproved, snippetID: guardedMin.id)
        #expect(approval.expectsRejection)

        let passing = SuggestedTestCaseService.run(pastCase, snippet: guardedMin, context: context, approved: approval)
        #expect(passing.status == .pass)
        #expect(passing.note == "Due can’t be in the past.")

        // Without min=today the template accepts a past date, so the approved rejection fails.
        let failing = SuggestedTestCaseService.run(pastCase, snippet: guarded, context: context, approved: approval)
        #expect(failing.status == .fail)
        #expect(failing.note == "Validation should reject it — it rendered “Aug 1”")
    }

    @Test("approved cases replay the locked inputs and date")
    func approvedCasesAreDeterministic() throws {
        let snippet = Snippet(title: "Dated", triggers: [], markdown: "Today is {{date:MMMM d}} for {{field:name}}")
        let testCase = try #require(SuggestedTestCaseService.suggestions(for: snippet, referenceDate: reference).first)
        let first = SuggestedTestCaseService.run(testCase, snippet: snippet, context: context, approved: nil)
        let approval = SuggestedTestCaseService.approval(for: first, snippetID: snippet.id)

        var later = context
        later.currentDate = reference.addingTimeInterval(86_400 * 40)
        later.mockedValues = ["name": "Someone else"]
        let replay = SuggestedTestCaseService.run(testCase, snippet: snippet, context: later, approved: approval)
        #expect(replay.status == .pass)
        #expect(replay.renderedText == first.renderedText)
    }

    @Test("numbers, limits, choices, checkboxes, and clipboard produce cases")
    func otherFieldKinds() {
        let snippet = Snippet(
            title: "Order",
            triggers: [],
            markdown: "{{field:quantity|label=Quantity|pattern=\\\\d+}} {{field:note|max=5}} {{choice:size|S,M,L|default=M}} {{check:gift|label=Gift|on=🎁}} {{clipboard}}"
        )
        let cases = SuggestedTestCaseService.suggestions(for: snippet, referenceDate: reference)
        #expect(cases.contains { $0.intent == .invalidNumber && $0.fieldID == "quantity" && $0.expectation == .rejection })
        #expect(cases.contains { $0.intent == .overMaxLength && $0.overrides["note"]?.count == 6 })
        #expect(cases.contains { $0.intent == .choiceBranch && $0.overrides["size"] == "S" })
        #expect(cases.contains { $0.intent == .checkboxToggle && $0.overrides["gift"] == "true" })
        #expect(cases.contains { $0.intent == .emptyClipboard })
    }

    @Test("AI-proposed cases are validated against the snippet's fields")
    func validatesAICases() {
        let fields = ExpansionRenderer.formFields(snippet: followUp)
        #expect(SuggestedTestCaseService.aiSuggestedCase(name: "Hyphenated name", fieldID: "name", value: "Anne-Marie", expectsRejection: false, fields: fields) != nil)
        #expect(SuggestedTestCaseService.aiSuggestedCase(name: "Unknown", fieldID: "nope", value: "x", expectsRejection: false, fields: fields) == nil)
        #expect(SuggestedTestCaseService.aiSuggestedCase(name: String(repeating: "x", count: 60), fieldID: "name", value: "x", expectsRejection: false, fields: fields) == nil)
        #expect(SuggestedTestCaseService.aiSuggestedCase(name: "Huge", fieldID: "name", value: String(repeating: "x", count: 500), expectsRejection: false, fields: fields) == nil)
    }
}
