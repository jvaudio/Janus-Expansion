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
        #expect(rendered.warnings.contains("Clipboard text was read from the expansion context."))
        #expect(rendered.warnings.contains("Selected text was read from the expansion context."))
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

    @Test("parses typed fill in fields")
    func parsesTypedFillInFields() {
        let markdown = """
        {{field:summary:Summary:multiLine}}
        {{field:status:Status:dropdown:Open|Closed}}
        {{field:channels:Channels:multiSelect:Email|Phone}}
        {{field:due:Due Date:date}}
        """
        let fields = TemplateParser.formFields(in: markdown)
        let rendered = ExpansionRenderer.render(
            snippet: Snippet(
                title: "Typed Fields",
                triggers: [SnippetTrigger(kind: .prefix, value: "typed", usesDefaultPrefix: true)],
                markdown: markdown
            ),
            context: ExpansionContext(mockedValues: [
                "summary": "Follow up",
                "status": "Open",
                "channels": "Email, Phone",
                "due": "2026-06-19"
            ])
        )

        #expect(fields.map(\.id) == ["summary", "status", "channels", "due"])
        #expect(fields.map(\.kind) == [.multiLine, .dropdown, .multiSelect, .date])
        #expect(fields[1].options == ["Open", "Closed"])
        #expect(fields[2].options == ["Email", "Phone"])
        #expect(rendered.text.contains("Follow up"))
        #expect(rendered.text.contains("2026-06-19"))
        #expect(rendered.requiredFormIDs.isEmpty)
    }

    @Test("renders optional sections from explicit choices")
    func rendersOptionalSectionsFromExplicitChoices() {
        let snippet = Snippet(
            title: "Optional",
            triggers: [SnippetTrigger(kind: .prefix, value: "optional", usesDefaultPrefix: true)],
            markdown: "Base{{optional:details:Include Details: with details}}"
        )

        let missing = ExpansionRenderer.render(snippet: snippet)
        let enabled = ExpansionRenderer.render(
            snippet: snippet,
            context: ExpansionContext(mockedValues: ["details": "true"])
        )
        let disabled = ExpansionRenderer.render(
            snippet: snippet,
            context: ExpansionContext(mockedValues: ["details": "false"])
        )
        let fields = TemplateParser.formFields(in: snippet.markdown)

        #expect(fields.first?.id == "details")
        #expect(fields.first?.kind == .optionalSection)
        #expect(missing.requiredFormIDs == ["details"])
        #expect(missing.warnings.contains("Optional section Include Details requires a choice."))
        #expect(enabled.text == "Base with details")
        #expect(disabled.text == "Base")
    }

    @Test("renders relative date tokens")
    func rendersRelativeDateTokens() {
        let snippet = Snippet(
            title: "Relative Date",
            triggers: [SnippetTrigger(kind: .prefix, value: "date", usesDefaultPrefix: true)],
            markdown: "Due {{date+7:yyyy-MM-dd}} Previous {{date-1:yyyy-MM-dd}}"
        )

        let rendered = ExpansionRenderer.render(
            snippet: snippet,
            context: ExpansionContext(
                currentDate: Date(timeIntervalSince1970: 1_704_110_400),
                localeIdentifier: "en_US_POSIX"
            )
        )

        #expect(rendered.text == "Due 2024-01-08 Previous 2023-12-31")
    }

    @Test("renders trusted nested snippets by trigger")
    func rendersNestedSnippetsByTrigger() {
        let signature = Snippet(
            title: "Signature",
            triggers: [SnippetTrigger(kind: .prefix, value: "sig", usesDefaultPrefix: true)],
            markdown: "Regards,\nJanus"
        )
        let reply = Snippet(
            title: "Reply",
            triggers: [SnippetTrigger(kind: .prefix, value: "reply", usesDefaultPrefix: true)],
            markdown: "Hello\n{{snippet:sig}}"
        )
        let library = JanusLibrary(snippets: [reply, signature])

        let rendered = ExpansionRenderer.render(
            snippet: reply,
            library: library,
            defaultPrefix: ":"
        )

        #expect(rendered.text == "Hello\nRegards,\nJanus")
        #expect(rendered.warnings.isEmpty)
    }

    @Test("denies recursive nested snippets")
    func deniesRecursiveNestedSnippets() {
        let first = Snippet(
            title: "First",
            triggers: [SnippetTrigger(kind: .prefix, value: "first", usesDefaultPrefix: true)],
            markdown: "First {{snippet:second}}"
        )
        let second = Snippet(
            title: "Second",
            triggers: [SnippetTrigger(kind: .prefix, value: "second", usesDefaultPrefix: true)],
            markdown: "Second {{snippet:first}}"
        )
        let library = JanusLibrary(snippets: [first, second])

        let rendered = ExpansionRenderer.render(
            snippet: first,
            library: library,
            defaultPrefix: ":"
        )

        #expect(rendered.text == "First Second ")
        #expect(rendered.warnings.contains("Nested snippet recursion denied for First."))
    }

    @Test("bounds acyclic nested snippet chains")
    func boundsAcyclicNestedSnippetChains() {
        let snippets = (0..<40).map { index in
            Snippet(
                title: "Nested \(index)",
                triggers: [SnippetTrigger(kind: .prefix, value: "nested\(index)", usesDefaultPrefix: true)],
                markdown: index == 39 ? "End" : "{{snippet:nested\(index + 1)}}"
            )
        }
        let library = JanusLibrary(snippets: snippets)

        let rendered = ExpansionRenderer.render(
            snippet: snippets[0],
            library: library,
            defaultPrefix: ":"
        )

        #expect(rendered.text.isEmpty)
        #expect(rendered.warnings.contains { $0.hasPrefix("Nested snippet depth limit exceeded") })
    }

    @Test("discovers required form fields inside nested snippets")
    func discoversNestedFormFields() {
        let child = Snippet(
            title: "Child",
            triggers: [SnippetTrigger(kind: .prefix, value: "child", usesDefaultPrefix: true)],
            markdown: "Hello {{field:name:Name}}"
        )
        let parent = Snippet(
            title: "Parent",
            triggers: [SnippetTrigger(kind: .prefix, value: "parent", usesDefaultPrefix: true)],
            markdown: "{{snippet:child}}"
        )
        let library = JanusLibrary(snippets: [parent, child])

        let rendered = ExpansionRenderer.render(
            snippet: parent,
            library: library,
            defaultPrefix: ":"
        )
        let fields = ExpansionRenderer.formFields(
            snippet: parent,
            library: library,
            defaultPrefix: ":"
        )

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

    @Test("uses rendered text as markdown payload")
    func usesRenderedTextAsMarkdownPayload() {
        let snippet = Snippet(
            title: "Dynamic Markdown",
            triggers: [SnippetTrigger(kind: .prefix, value: "md", usesDefaultPrefix: true)],
            markdown: "# {{field:title:Title}}",
            insertionMode: .markdown
        )

        let rendered = ExpansionRenderer.render(
            snippet: snippet,
            context: ExpansionContext(mockedValues: ["title": "Rendered Title"])
        )

        #expect(rendered.text == "# Rendered Title")
        #expect(rendered.markdown == "# Rendered Title")
        #expect(rendered.html == nil)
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
