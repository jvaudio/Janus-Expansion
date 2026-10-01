import Foundation
import Testing
@testable import JanusCore

@Suite("Template property syntax")
struct TemplateSyntaxTests {
    private func snippet(_ markdown: String) -> Snippet {
        Snippet(title: "T", triggers: [SnippetTrigger(kind: .prefix, value: "t", usesDefaultPrefix: true)], markdown: markdown)
    }

    @Test("parses text fields with properties")
    func parsesTextFieldProperties() {
        let fields = TemplateParser.formFields(in: "Hi {{field:name|label=Recipient|required|default=profile.name|help=First name is fine|max=60}}")

        #expect(fields.count == 1)
        let field = fields[0]
        #expect(field.id == "name")
        #expect(field.label == "Recipient")
        #expect(field.kind == .singleLine)
        #expect(field.isRequired)
        #expect(field.defaultValue == "profile.name")
        #expect(field.profileDefaultKey == "name")
        #expect(field.helpText == "First name is fine")
        #expect(field.maxLength == 60)
    }

    @Test("keeps the legacy colon form of fields")
    func keepsLegacyFields() {
        let fields = TemplateParser.formFields(in: "{{field:kind:Meeting type:dropdown:Kickoff|Review}}")

        #expect(fields.first?.kind == .dropdown)
        #expect(fields.first?.label == "Meeting type")
        #expect(fields.first?.options == ["Kickoff", "Review"])
        #expect(fields.first?.isRequired == true)
    }

    @Test("parses choice, date, and checkbox fields")
    func parsesTypedFields() {
        let fields = TemplateParser.formFields(in: """
            {{choice:kind|Kickoff,Review,Check-in|default=Review|label=Meeting type}}
            {{date:due|+3bd|MMM d|min=today|required}}
            {{check:urgent|label=Urgent|on=URGENT: }}
            """)

        #expect(fields.map(\.kind) == [.dropdown, .date, .checkbox])
        #expect(fields[0].options == ["Kickoff", "Review", "Check-in"])
        #expect(fields[0].defaultValue == "Review")
        #expect(fields[1].defaultValue == "+3bd")
        #expect(fields[1].format == "MMM d")
        #expect(fields[1].minimum == "today")
        #expect(fields[1].isRequired)
        #expect(fields[2].checkedText == "URGENT:")
    }

    @Test("date tokens without a pipe still format today's date")
    func dateTokensStayDates() {
        let rendered = ExpansionRenderer.render(
            snippet: snippet("{{date:yyyy}}"),
            context: ExpansionContext(currentDate: Date(timeIntervalSince1970: 1_704_110_400), localeIdentifier: "en_US_POSIX")
        )

        #expect(rendered.text == "2024")
        #expect(rendered.requiredFormIDs.isEmpty)
    }

    @Test("optional blocks hold fields that belong to the section")
    func optionalBlocksNestFields() {
        let markdown = "Hi.{{#optional attach|label=Attachment reminder}}\nI’ve attached {{field:attachment|required}}.{{/optional}}"
        let fields = TemplateParser.formFields(in: markdown)

        #expect(fields.map(\.id) == ["attach", "attachment"])
        #expect(fields[0].kind == .optionalSection)
        #expect(fields[0].label == "Attachment reminder")
        #expect(fields[1].parentSectionID == "attach")

        let off = ExpansionRenderer.render(snippet: snippet(markdown), context: ExpansionContext(mockedValues: ["attach": "false"]))
        #expect(off.text == "Hi.")
        #expect(off.requiredFormIDs.isEmpty)

        let on = ExpansionRenderer.render(
            snippet: snippet(markdown),
            context: ExpansionContext(mockedValues: ["attach": "true", "attachment": "Q4 deck.pdf"])
        )
        #expect(on.text == "Hi.\nI’ve attached Q4 deck.pdf.")
    }

    @Test("every unfilled field is collected by the form")
    func collectsOptionalFields() {
        let rendered = ExpansionRenderer.render(snippet: snippet("{{choice:kind|A,B|default=B}} {{field:note|label=Note}}"))

        #expect(rendered.requiredFormIDs == ["kind", "note"])
    }

    @Test("renders dates in the field format and checkboxes as their text")
    func rendersTypedValues() {
        let rendered = ExpansionRenderer.render(
            snippet: snippet("Due {{date:due|+3bd|MMM d}}. {{check:urgent|on=Urgent!}}"),
            context: ExpansionContext(localeIdentifier: "en_US_POSIX", mockedValues: ["due": "2026-10-02", "urgent": "true"])
        )

        #expect(rendered.text == "Due Oct 2. Urgent!")
    }

    @Test("validates length, pattern, and minimum date")
    func validatesConstraints() {
        let now = TemplateSyntax.date(fromISO: "2026-09-29")!
        let rendered = ExpansionRenderer.render(
            snippet: snippet("{{field:name|max=3}} {{field:code|pattern=[0-9]+}} {{date:due|min=today|label=Due date}}"),
            context: ExpansionContext(currentDate: now, mockedValues: ["name": "Jerry", "code": "A1", "due": "2026-09-01"])
        )

        #expect(rendered.validationErrors == [
            "Name must be 3 characters or fewer.",
            "Code is not in the expected format.",
            "Due date can’t be in the past."
        ])
    }

    @Test("profile variables render from user variables")
    func rendersProfileVariables() {
        let rendered = ExpansionRenderer.render(
            snippet: snippet("Best, {{profile.name}}"),
            context: ExpansionContext(userVariables: ["profile.name": "Jerry Vaudio"])
        )

        #expect(rendered.text == "Best, Jerry Vaudio")
    }

    @Test("bare references render only when a value is supplied")
    func bareReferencesNeedValues() {
        let link = snippet("https://support.janus.app/t/{{id}}")

        let captured = ExpansionRenderer.render(snippet: link, context: ExpansionContext(mockedValues: ["id": "4821"]))
        #expect(captured.text == "https://support.janus.app/t/4821")
        #expect(captured.warnings.isEmpty)

        let missing = ExpansionRenderer.render(snippet: link)
        #expect(missing.text == "https://support.janus.app/t/{{id}}")
        #expect(missing.warnings == ["Unsupported template token: id."])
    }

    @Test("written directives parse back to the same field")
    func writerRoundTrips() {
        let fields = [
            FormFieldDefinition(id: "name", label: "Recipient", kind: .singleLine, isRequired: true, defaultValue: "profile.name", helpText: "First | name"),
            FormFieldDefinition(id: "kind", label: "Meeting type", kind: .dropdown, options: ["Kickoff", "Review"], defaultValue: "Review"),
            FormFieldDefinition(id: "due", label: "Due date", kind: .date, isRequired: true, defaultValue: "+3bd", format: "MMM d", minimum: "today"),
            FormFieldDefinition(id: "notes", label: "Notes", kind: .multiLine, maxLength: 200, isSensitive: true),
            FormFieldDefinition(id: "urgent", label: "Urgent", kind: .checkbox, checkedText: "URGENT")
        ]

        for field in fields {
            let parsed = TemplateParser.formFields(in: TemplateSyntax.directive(for: field))
            #expect(parsed == [field], "\(TemplateSyntax.directive(for: field))")
        }

        #expect(TemplateSyntax.directive(for: fields[2]) == "{{date:due|+3bd|MMM d|label=Due date|required|min=today}}")
    }

    @Test("written optional sections parse back with their fields")
    func optionalWriterRoundTrips() {
        let body = "\nI’ve attached " + TemplateSyntax.directive(for: FormFieldDefinition(id: "attachment", label: "Attachment", kind: .singleLine, isRequired: true)) + "."
        let markdown = TemplateSyntax.optionalSection(id: "attach", label: "Attachment reminder", body: body)
        let parsed = TemplateParser.parse(markdown)

        #expect(parsed.issues.isEmpty)
        #expect(TemplateParser.formFields(in: parsed.tokens).map(\.id) == ["attach", "attachment"])
    }

    @Test("humanizes identifiers and resolves business-day offsets")
    func helpers() {
        #expect(TemplateSyntax.humanizedLabel(for: "due_date") == "Due date")
        #expect(TemplateSyntax.humanizedLabel(for: "dueDate") == "Due date")
        #expect(TemplateSyntax.identifier(from: "Meeting type") == "meeting_type")

        let monday = TemplateSyntax.date(fromISO: "2026-09-28")!
        let friday = TemplateSyntax.date(fromISO: "2026-10-02")!
        #expect(TemplateSyntax.resolveDate("+3bd", from: friday).map { TemplateSyntax.isoDateString($0) } == "2026-10-07")
        #expect(TemplateSyntax.resolveDate("+3bd", from: monday).map { TemplateSyntax.isoDateString($0) } == "2026-10-01")
        #expect(TemplateSyntax.isDateOffset("+1w"))
        #expect(!TemplateSyntax.isDateOffset("MMM d"))
    }
}
