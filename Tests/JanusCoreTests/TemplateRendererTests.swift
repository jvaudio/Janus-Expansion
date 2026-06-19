import Foundation
import Testing
@testable import JanusCore

@Suite("Template renderer")
struct TemplateRendererTests {
    @Test("renders built-in context tokens")
    func rendersBuiltInTokens() {
        let snippet = Snippet(
            title: "Context",
            triggers: [SnippetTrigger(kind: .prefix, value: "ctx", usesDefaultPrefix: true)],
            markdown: "App {{app.name}} {{app.bundle}} copied {{clipboard}} selected {{selection}} on {{date:yyyy-MM-dd}}"
        )
        let context = ExpansionContext(
            focusedApplication: FocusedApplication(bundleIdentifier: "com.example.app", processName: "Preview"),
            clipboardText: "clip",
            selectedText: "sel",
            currentDate: Date(timeIntervalSince1970: 1_704_110_400),
            localeIdentifier: "en_US_POSIX"
        )

        let rendered = ExpansionRenderer.render(snippet: snippet, context: context)

        #expect(rendered.text == "App Preview com.example.app copied clip selected sel on 2024-01-01")
        #expect(rendered.warnings.isEmpty)
    }

    @Test("reports required form fields until mock value is supplied")
    func reportsRequiredFormFields() {
        let snippet = Snippet(
            title: "Form",
            triggers: [SnippetTrigger(kind: .prefix, value: "form", usesDefaultPrefix: true)],
            markdown: "Hello {{field:customer:Customer Name}}"
        )

        let missing = ExpansionRenderer.render(snippet: snippet)
        let filled = ExpansionRenderer.render(
            snippet: snippet,
            context: ExpansionContext(mockedValues: ["customer": "Jerry"])
        )

        #expect(missing.requiredFormIDs == ["customer"])
        #expect(missing.warnings.contains("Form field Customer Name requires a value."))
        #expect(filled.text == "Hello Jerry")
        #expect(filled.requiredFormIDs.isEmpty)
    }

    @Test("keeps unknown template tokens literal and warns")
    func unknownTokensStayLiteral() {
        let snippet = Snippet(
            title: "Unknown",
            triggers: [SnippetTrigger(kind: .prefix, value: "u", usesDefaultPrefix: true)],
            markdown: "Hello {{unknown}}"
        )

        let rendered = ExpansionRenderer.render(snippet: snippet)

        #expect(rendered.text == "Hello {{unknown}}")
        #expect(rendered.warnings == ["Unsupported template token: unknown."])
    }

    @Test("preserves cursor hints through token rendering")
    func preservesCursorHints() {
        let snippet = Snippet(
            title: "Cursor",
            triggers: [SnippetTrigger(kind: .prefix, value: "c", usesDefaultPrefix: true)],
            markdown: "Hello $|$ {{var:name}}"
        )

        let rendered = ExpansionRenderer.render(
            snippet: snippet,
            context: ExpansionContext(userVariables: ["name": "Janus"])
        )

        #expect(rendered.text == "Hello  Janus")
        #expect(rendered.cursorOffset == 6)
    }

    @Test("deduplicates repeated required form fields")
    func deduplicatesRepeatedFields() {
        let snippet = Snippet(
            title: "Repeat",
            triggers: [SnippetTrigger(kind: .prefix, value: "repeat", usesDefaultPrefix: true)],
            markdown: "{{field:name:Name}} and {{field:name:Name}}"
        )

        let rendered = ExpansionRenderer.render(snippet: snippet)
        let fields = TemplateParser.formFields(in: snippet.markdown)

        #expect(rendered.requiredFormIDs == ["name"])
        #expect(fields.map(\.id) == ["name"])
    }

    @Test("renders HTML for rich text snippets")
    func rendersHTMLForRichText() {
        let snippet = Snippet(
            title: "Rich",
            triggers: [SnippetTrigger(kind: .prefix, value: "rich", usesDefaultPrefix: true)],
            markdown: "# Hello\n- **Bold** item\nPlain _text_",
            insertionMode: .richText
        )

        let rendered = ExpansionRenderer.render(
            snippet: snippet,
            context: ExpansionContext(pasteMode: .richText)
        )

        #expect(rendered.html?.contains("<h1>Hello</h1>") == true)
        #expect(rendered.html?.contains("<ul><li><strong>Bold</strong> item</li></ul>") == true)
        #expect(rendered.html?.contains("<p>Plain <em>text</em></p>") == true)
    }

    @Test("does not render HTML for plain snippets")
    func plainSnippetsStayPlainOnly() {
        let snippet = Snippet(
            title: "Plain",
            triggers: [SnippetTrigger(kind: .prefix, value: "plain", usesDefaultPrefix: true)],
            markdown: "**Plain**",
            insertionMode: .plainText
        )

        let rendered = ExpansionRenderer.render(
            snippet: snippet,
            context: ExpansionContext(pasteMode: .richText)
        )

        #expect(rendered.text == "**Plain**")
        #expect(rendered.html == nil)
    }
}
