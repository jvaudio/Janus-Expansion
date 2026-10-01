import Foundation
import Testing
@testable import JanusCore

@Suite("Capture detection")
struct CaptureDetectionTests {
    private let sample = "Hi Priya,\nQuick update on the Q4 launch plan — the design review moved to Friday, Oct 2.\nI’ll send the deck by EOD Thursday."
    // Monday, September 28, 2026.
    private var reference: Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 9, day: 28, hour: 10))!
    }

    @Test("dates are detected deterministically, relative phrases keep their qualifier")
    func detectsDates() {
        let values = CaptureDetectionService.detect(in: sample, referenceDate: reference, usesLanguageTagger: false)
        let date = values.first { $0.kind == .date }
        let due = values.first { $0.kind == .relativeDate }
        #expect(date?.original == "Friday, Oct 2")
        #expect(date?.id == "date")
        #expect(date?.typeLabel == "Date")
        #expect(due?.original == "EOD Thursday")
        #expect(due?.id == "due")
        #expect(due?.typeLabel == "Date · relative")
    }

    @Test("model hints must occur verbatim and become typed values")
    func validatesHints() {
        let hints = [
            CaptureEntityHint(text: "Priya", kind: .person),
            CaptureEntityHint(text: "Q4 launch plan", kind: .project),
            CaptureEntityHint(text: "Nonexistent Corp", kind: .organization),
            CaptureEntityHint(text: "{{clipboard}}", kind: .person)
        ]
        let values = CaptureDetectionService.detect(in: sample, referenceDate: reference, entityHints: hints)
        #expect(values.map(\.id) == ["name", "project", "date", "due"])
        #expect(values[0].typeLabel == "Text · person")
        #expect(values[1].typeLabel == "Text")
        #expect(values.allSatisfy { $0.original != "Nonexistent Corp" })
    }

    @Test("amounts are detected and repeated values share one field")
    func amountsAndRepeats() {
        let text = "Invoice for Acme: $4,800. Acme pays $4,800 on receipt."
        let values = CaptureDetectionService.detect(in: text, entityHints: [CaptureEntityHint(text: "Acme", kind: .organization)])
        let amount = values.first { $0.kind == .amount }
        #expect(amount?.original == "$4,800")
        #expect(amount?.ranges.count == 2)
        #expect(values.first { $0.kind == .organization }?.ranges.count == 2)
    }

    @Test("the reusable template parses and renders the original values")
    func reusableTemplateParses() {
        let hints = [CaptureEntityHint(text: "Priya", kind: .person), CaptureEntityHint(text: "Q4 launch plan", kind: .project)]
        let values = CaptureDetectionService.detect(in: sample, referenceDate: reference, entityHints: hints)
        let enabled = Set(values.map(\.id))
        let template = CaptureDetectionService.reusableTemplate(text: sample, values: values, enabledIDs: enabled, referenceDate: reference)
        let parsed = TemplateParser.parse(template)
        #expect(parsed.issues.isEmpty)
        let fields = TemplateParser.formFields(in: parsed.tokens)
        #expect(fields.map(\.id) == ["name", "project", "date", "due"])
        #expect(fields[2].format == "EEEE, MMM d")
        #expect(fields[3].format == "'EOD' EEEE")
        #expect(fields[3].defaultValue == "+3d")

        let context = ExpansionContext(
            currentDate: reference,
            localeIdentifier: "en_US_POSIX",
            mockedValues: ["name": "Priya", "project": "Q4 launch plan", "date": "2026-10-02", "due": "2026-10-01"]
        )
        let rendered = TemplateRenderer.render(tokens: parsed.tokens, context: context)
        #expect(rendered.text == sample)
    }

    @Test("relative weekdays resolve from the capture date, not the clock")
    func relativeWeekdaysUseReferenceDate() {
        let calendar = Calendar(identifier: .gregorian)
        // Thursday, October 1, 2026: "EOD Thursday" is that same day.
        let thursday = calendar.date(from: DateComponents(year: 2026, month: 10, day: 1, hour: 9))!
        let values = CaptureDetectionService.detect(in: sample, referenceDate: thursday, usesLanguageTagger: false)
        let due = values.first { $0.original == "EOD Thursday" }
        #expect(due?.resolvedDate.map { calendar.isDate($0, inSameDayAs: thursday) } == true)

        // "last Friday" is the Friday before, never the next one.
        let past = CaptureDetectionService.detect(in: "We met last Friday to review the deck.", referenceDate: thursday, usesLanguageTagger: false)
        let lastFriday = past.first { $0.original.contains("Friday") }
        let september25 = calendar.date(from: DateComponents(year: 2026, month: 9, day: 25))!
        #expect(lastFriday?.resolvedDate.map { calendar.isDate($0, inSameDayAs: september25) } == true)
    }

    @Test("disabled values stay fixed text")
    func disabledValuesStayLiteral() {
        let values = CaptureDetectionService.detect(in: sample, referenceDate: reference, usesLanguageTagger: false)
        let template = CaptureDetectionService.reusableTemplate(text: sample, values: values, enabledIDs: ["date"], referenceDate: reference)
        #expect(template.contains("EOD Thursday"))
        #expect(!template.contains("Friday, Oct 2"))
    }

    @Test("date formats follow the captured shape")
    func inferredFormats() {
        #expect(CaptureDetectionService.inferredDateFormat(for: "Friday, Oct 2") == "EEEE, MMM d")
        #expect(CaptureDetectionService.inferredDateFormat(for: "October 2, 2026") == "MMMM d, yyyy")
        #expect(CaptureDetectionService.inferredDateFormat(for: "10/2") == "M/d")
        #expect(CaptureDetectionService.inferredDateFormat(for: "2026-10-02") == "yyyy-MM-dd")
        #expect(CaptureDetectionService.inferredDateFormat(for: "tomorrow") == "MMM d")
    }

    @Test("titles skip greetings and triggers are unique")
    func titleAndTrigger() {
        #expect(CaptureDetectionService.suggestedTitle(for: sample) == "Quick Update on the Q4 Launch Plan")
        let generalized = CaptureDetectionService.generalizedText(
            sample,
            values: [CaptureDetectedValue(id: "project", original: "Q4 launch plan", kind: .project, source: .model, ranges: [(sample as NSString).range(of: "Q4 launch plan")])],
            enabledIDs: ["project"]
        )
        #expect(CaptureDetectionService.suggestedTitle(for: generalized) == "Quick Update on the Project")
        #expect(CaptureDetectionService.suggestedTrigger(forTitle: "Project Update", prefix: ":", existingTriggers: []) == ":pupd")
        #expect(CaptureDetectionService.suggestedTrigger(forTitle: "Project Update", prefix: ":", existingTriggers: [":pupd", ":PUPD2"]) == ":pupd3")
        #expect(CaptureDetectionService.suggestedTrigger(forTitle: "Quick Update on the Project", prefix: ";", existingTriggers: []) == ";qup")
    }

    @Test("line and sentence counts")
    func statistics() {
        #expect(SelectionTextStatistics.lineCount(sample) == 3)
        #expect(SelectionTextStatistics.sentenceCount("One thing. Another thing! A third?") == 3)
        #expect(SelectionTextStatistics.plural(1, "line") == "1 line")
    }
}

@Suite("Template Builder model")
struct TemplateBuilderModelTests {
    private let template = """
        Hi {{field:name|label=Recipient|required|default=profile.name}},

        Following up on {{field:project|required|default=profile.project}} — our {{choice:kind|Kickoff,Review,Check-in|default=Review|label=Meeting type}} is set for {{date:due|+3bd|MMM d|min=today|required}}.

        {{#optional attach|label=Attachment reminder}}
        I’ve attached {{field:attachment|required}}.
        {{/optional}}

        Best,
        Jerry
        """

    @Test("an unedited model writes its template back unchanged")
    func roundTrips() {
        let model = TemplateBuilderModel.load(from: template)
        #expect(model.source() == template)
        #expect(model.orderedItems.map(\.key) == ["name", "project", "kind", "due", "attach", "attachment"])
        #expect(model.orderedItems.map(\.kind) == [.text, .text, .dropdown, .date, .optionalSection, .text])
        #expect(model.validate().isValid)
        #expect(model.validate().fieldCount == 6)
    }

    @Test("legacy syntax loads and round-trips")
    func legacyRoundTrip() {
        let legacy = "Dear {{field:name:Name}}, {{field:kind:Meeting type:dropdown:Kickoff|Review}} {{optional:ps:Postscript:See you soon}} {{clipboard}} {{date:yyyy}}"
        let model = TemplateBuilderModel.load(from: legacy)
        #expect(model.source() == legacy)
        #expect(model.orderedItems.map(\.kind) == [.text, .dropdown, .optionalSection])
        #expect(model.validate().isValid)
    }

    @Test("editing a field rewrites only that directive in property syntax")
    func editsRewriteOneDirective() {
        var model = TemplateBuilderModel.load(from: "Hi {{field:name:Name}} and {{field:other:Other}}")
        let id = model.orderedItems[0].id
        model.update(id) { $0.field.helpText = "First name" }
        let source = model.source()
        #expect(source.hasPrefix("Hi {{field:name|required|help=First name}}"))
        #expect(source.hasSuffix("{{field:other:Other}}"))
        #expect(model.validate().isValid)
    }

    @Test("editing a legacy optional section converts it to block syntax")
    func legacySectionEdit() {
        var model = TemplateBuilderModel.load(from: "A {{optional:ps:Postscript:See you soon}}")
        let id = model.orderedItems[0].id
        model.update(id) { $0.field.label = "P.S." }
        #expect(model.source() == "A {{#optional ps|label=P.S.}}See you soon{{/optional}}")
        #expect(model.validate().isValid)
    }

    @Test("palette items append, parse, and take their key from the label")
    func appendsItems() {
        var model = TemplateBuilderModel.load(from: "Hello")
        for kind in TemplateBuilderItemKind.allCases where kind != .nestedSnippet {
            model.append(kind)
        }
        #expect(model.validate().isValid)
        let textID = model.orderedItems.first { $0.kind == .text }!.id
        model.update(textID) { $0.field.label = "Customer name" }
        #expect(model.items[textID]?.key == "customer_name")
        #expect(model.source().contains("{{field:customer_name|optional}}"))
        // An optional field without other properties reads back optional, with its label.
        let parsed = TemplateParser.formFields(in: model.source()).first { $0.id == "customer_name" }
        #expect(parsed?.isRequired == false)
        #expect(parsed?.label == "Customer name")

        let nested = model.append(.nestedSnippet)
        #expect(model.validate().issues.first == "Choose the snippet to nest.")
        model.update(nested) { $0.nestedTrigger = ":sig" }
        #expect(model.validate().isValid)
    }

    @Test("an empty dropdown is invalid")
    func invalidDropdown() {
        var model = TemplateBuilderModel.load(from: "Pick {{choice:kind|A,B}}")
        let id = model.orderedItems[0].id
        model.update(id) { $0.field.options = [] }
        let validation = model.validate()
        #expect(!validation.isValid)
        #expect(validation.issues.first == "“Kind” needs at least one option.")
    }

    @Test("reordering swaps field slots and keeps text in place")
    func reorders() {
        var model = TemplateBuilderModel.load(from: "A {{field:one|required}} B {{field:two|required}} C")
        let items = model.orderedItems
        let moved = model.move(items[1].id, to: items[0].id)
        #expect(moved)
        #expect(model.source() == "A {{field:two|required}} B {{field:one|required}} C")
        let movedBack = model.move(items[1].id, by: 1)
        #expect(movedBack)
        #expect(model.source() == "A {{field:one|required}} B {{field:two|required}} C")
    }

    @Test("Make Field turns selected text into a field with that default")
    func makeField() {
        var model = TemplateBuilderModel.load(from: "Thanks, Priya Shah! {{field:x|required}}")
        let source = model.source() as NSString
        let id = model.makeField(fromSourceRange: source.range(of: " Priya Shah"))
        #expect(id != nil)
        #expect(model.source() == "Thanks, {{field:priya_shah|default=Priya Shah}}! {{field:x|required}}")
        #expect(model.validate().isValid)
        // Selecting inside a directive does nothing.
        let directive = (model.source() as NSString).range(of: "field:x")
        let inside = model.makeField(fromSourceRange: directive)
        #expect(inside == nil)
    }

    @Test("preview shows pills and optional markers")
    func preview() {
        let model = TemplateBuilderModel.load(from: template)
        let segments = model.previewSegments()
        #expect(segments.contains(.token("{{name}}")))
        #expect(segments.contains(.marker("optional · attachment reminder")))
        #expect(segments.contains(.marker("end optional")))
        #expect(segments.first == .text("Hi "))
    }

    @Test("proposals convert to fields and reject unknown placeholders")
    func proposals() throws {
        let proposal = TemplateProposal(
            body: "Hi {{name}}, our {{kind}} is on {{due}}.\n{{#attach}}\nI’ve attached {{attachment}}.\n{{/attach}}",
            fields: [
                TemplateProposalField(id: "name", label: "Recipient", type: "text", isRequired: true, defaultValue: "profile.name"),
                TemplateProposalField(id: "kind", label: "Meeting type", type: "dropdown", options: ["Kickoff", "Review"], defaultValue: "Review"),
                TemplateProposalField(id: "due", label: "Due date", type: "date", isRequired: true, defaultValue: "+3bd"),
                TemplateProposalField(id: "attach", label: "Attachment reminder", type: "optional"),
                TemplateProposalField(id: "attachment", label: "Attachment", type: "text", isRequired: true)
            ]
        )
        let model = try TemplateBuilderModel.model(from: proposal)
        #expect(model.validate().isValid)
        let fields = TemplateParser.formFields(in: model.source())
        #expect(fields.map(\.id) == ["name", "kind", "due", "attach", "attachment"])
        #expect(fields[0].defaultValue == "profile.name")
        #expect(fields[4].parentSectionID == "attach")

        let bad = TemplateProposal(body: "{{clipboard}} {{name}}", fields: [TemplateProposalField(id: "name", label: "Name", type: "text")])
        #expect(throws: TemplateProposalError.unknownPlaceholder("clipboard")) {
            try TemplateBuilderModel.model(from: bad)
        }
        let action = TemplateProposal(body: "{{run}}", fields: [TemplateProposalField(id: "run", label: "Run", type: "shell")])
        #expect(throws: TemplateProposalError.unsupportedFieldType("shell")) {
            try TemplateBuilderModel.model(from: action)
        }
    }

    @Test("proposals repair the shapes the on-device model produces")
    func proposalRepairs() throws {
        // A checkbox used as a section tag, a multi-word section tag, an undeclared bare
        // placeholder, and echoed prompt markers — all seen from the real model.
        let proposal = TemplateProposal(
            body: "<DATA>Hello {{name}},\nThe {{project}} review is set.\n{{#attach reminder}}Please send the deck.{{/attach}}</DATA>",
            fields: [
                TemplateProposalField(id: "name", label: "Name", type: "text", defaultValue: "profile.name"),
                TemplateProposalField(id: "reminder", label: "Attachment reminder", type: "checkbox")
            ]
        )
        let model = try TemplateBuilderModel.model(from: proposal)
        #expect(model.validate().isValid)
        let source = model.source()
        #expect(!source.contains("DATA"))
        let fields = TemplateParser.formFields(in: source)
        #expect(fields.map(\.id) == ["name", "project", "reminder"])
        #expect(fields[1].kind == .singleLine)
        #expect(fields[1].isRequired == false)
        #expect(fields[1].label == "Project")
        #expect(fields[2].kind == .optionalSection)
        #expect(fields[2].label == "Attachment reminder")

        let slipped = TemplateProposal(
            body: "Hi {{name}, here is the update for {project}}.",
            fields: [
                TemplateProposalField(id: "name", label: "Name", type: "text"),
                TemplateProposalField(id: "project", label: "Project", type: "text")
            ]
        )
        let repaired = try TemplateBuilderModel.model(from: slipped)
        #expect(TemplateParser.formFields(in: repaired.source()).map(\.id) == ["name", "project"])
        #expect(!repaired.source().contains("{{name}, "))
    }

    @Test("property text round-trips")
    func propertyText() {
        var field = FormFieldDefinition(id: "due", label: "Due date", kind: .date, isRequired: true, minimum: "today")
        #expect(TemplateBuilderPropertyText.validationDescription(for: field) == "Required · Not in the past")
        TemplateBuilderPropertyText.applyValidation("max 60", to: &field)
        #expect(!field.isRequired)
        #expect(field.minimum == nil)
        #expect(field.maxLength == 60)
        #expect(TemplateBuilderPropertyText.dateDefaultDescription("+3bd") == "+3 business days")
        #expect(TemplateBuilderPropertyText.dateDefaultValue(from: "+3 business days") == "+3bd")
        #expect(TemplateBuilderPropertyText.dateDefaultValue(from: "2 weeks") == "+2w")
        #expect(TemplateBuilderPropertyText.dateDefaultValue(from: "Today") == "today")
    }
}

@Suite("Rewrite protection and diff")
struct RewriteProtectionTests {
    private let original = "Hi Priya — I wanted to let you know that unfortunately we’re going to need to push the Q4 launch review from Thursday to Friday, Oct 2, because the pricing deck ($4,800 tier) isn’t quite ready yet. Details: janus.app/q4"

    @Test("detects names, amounts, URLs, placeholders, dates, and glossary terms")
    func detects() {
        let spans = ProtectedSpanDetector.detect(in: original + ". Use {{name}}.", glossary: ["pricing deck"])
        let texts = spans.map(\.text)
        #expect(texts.contains("Priya"))
        #expect(texts.contains("Q4"))
        #expect(texts.contains("Friday, Oct 2"))
        #expect(texts.contains("$4,800"))
        #expect(texts.contains("janus.app/q4"))
        #expect(texts.contains("{{name}}"))
        #expect(texts.contains("pricing deck"))
        #expect(!texts.contains("Thursday"))
    }

    @Test("masking restores spans verbatim and rejects lost or invented placeholders")
    func masking() throws {
        let spans = [ProtectedSpan(text: "Priya", kind: .name), ProtectedSpan(text: "$4,800", kind: .amount), ProtectedSpan(text: "URL", kind: .glossary)]
        let mask = ProtectedTextMask(text: "Priya owes $4,800 per URL. Priya agreed.", spans: spans)
        #expect(!mask.maskedText.contains("Priya"))
        #expect(mask.maskedText.components(separatedBy: "⟦NAME_1⟧").count == 3)
        let restored = try mask.unmask("⟦NAME_1⟧ owes [AMOUNT_1] for each ⟦TERM_1⟧.")
        #expect(restored == "Priya owes $4,800 for each URL.")
        #expect(throws: RewriteProtectionError.missingProtectedSpans(["$4,800"])) {
            try mask.unmask("⟦NAME_1⟧ owes money per ⟦TERM_1⟧.")
        }
        #expect(throws: RewriteProtectionError.unexpectedPlaceholder("⟦NAME_9⟧")) {
            try mask.unmask("⟦NAME_9⟧ ⟦NAME_1⟧ ⟦AMOUNT_1⟧ ⟦TERM_1⟧")
        }
    }

    @Test("verification repairs near variants and rejects missing spans")
    func verification() throws {
        let spans = [ProtectedSpan(text: "$4,800", kind: .amount), ProtectedSpan(text: "{{name}}", kind: .placeholder), ProtectedSpan(text: "Q4", kind: .glossary)]
        let repaired = try ProtectedSpanVerifier.enforce("Hola {{ name }}, el precio es 4.800 $ en el q4.", spans: spans)
        #expect(repaired == "Hola {{name}}, el precio es $4,800 en el Q4.")
        #expect(throws: RewriteProtectionError.missingProtectedSpans(["Q4"])) {
            try ProtectedSpanVerifier.enforce("{{name}} $4,800 cuarto trimestre", spans: spans)
        }
    }

    @Test("word diff groups removals before additions")
    func wordDiff() {
        let segments = WordDiff.diff("we need to push the review", "we’re moving the review")
        #expect(segments.map(\.kind) == [.removed, .added, .same])
        #expect(segments[0].text == "we need to push")
        #expect(segments[1].text == "we’re moving")
        #expect(segments[2].text == " the review")
        #expect(WordDiff.tokens("we’re here, ok") == ["we’re", " ", "here", ",", " ", "ok"])
    }

    @Test("result segments mark protected spans and rebuild both texts")
    func resultSegments() {
        let result = "Hi Priya — we’re moving the Q4 launch review to Friday, Oct 2 — the pricing deck ($4,800 tier) isn’t ready yet. Details: janus.app/q4"
        let spans = ProtectedSpanDetector.detect(in: original)
        let segments = RewriteDiffService.segments(original: original, result: result, protected: spans)
        let rebuiltResult = segments.filter { $0.kind != .removed }.map(\.text).joined()
        let rebuiltOriginal = segments.filter { $0.kind != .added }.map(\.text).joined()
        #expect(rebuiltResult == result)
        #expect(segments.contains(RewriteSegment(.protected, "Priya")))
        #expect(segments.contains(RewriteSegment(.protected, "$4,800")))
        #expect(segments.contains { $0.kind == .removed })
        #expect(rebuiltOriginal.replacingOccurrences(of: " ", with: "").count > 0)
        #expect(RewriteDiffService.protectedCount(spans, in: result) == spans.count)
    }

    @Test("style descriptions come only from chosen examples")
    func styleDescription() {
        let description = StyleProfileAnalyzer.describe([
            "Hi Sam! Thanks so much — happy to help.",
            "Thanks! I’ll send it today.",
            "Great news, see you soon!"
        ])
        #expect(description.contains("friendly"))
        #expect(description.contains("concise"))
        #expect(StyleProfileAnalyzer.describe([]) == "neutral")
        let profile = StyleProfile(name: "My email voice", styleDescription: "friendly, concise", exampleSnippetIDs: [UUID(), UUID(), UUID(), UUID()])
        #expect(StyleProfileAnalyzer.summary(for: profile) == "From 4 examples · friendly, concise")
    }
}
