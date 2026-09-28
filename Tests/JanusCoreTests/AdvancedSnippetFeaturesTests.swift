import Foundation
import Testing
@testable import JanusCore

@Suite("Contextual, visual, and no-code snippets")
struct AdvancedSnippetFeaturesTests {
    @Test("context ranking is explainable and excludes unsafe snippets")
    func recommendations() {
        let mail = Snippet(title: "Meeting Link", tagIDs: [], triggers: [.init(kind: .prefix, value: "meet")],
                           appScopes: [.init(bundleIdentifier: "com.apple.mail")], markdown: "Schedule a meeting")
        let unsafe = Snippet(title: "Meeting Action", triggers: [.init(kind: .prefix, value: "action")], markdown: "meeting", insertionMode: .action)
        var library = JanusLibrary(snippets: [unsafe, mail])
        library.usageMetrics = [.init(snippetID: mail.id, expansionCount: 5, lastUsedAt: Date(), appUsageSummary: ["com.apple.mail": 3])]
        let result = SnippetRecommendationService.recommendations(library: library, context: .init(
            focusedApplication: .init(bundleIdentifier: "com.apple.mail", processName: "Mail"), clipboardText: "meeting schedule"
        ))
        #expect(result.map(\.snippetID) == [mail.id])
        #expect(result[0].reasons.contains("Scoped to this app"))
        #expect(result[0].reasons.contains("Used often in Mail"))
    }

    @Test("recommendation reasons identify the matching context source")
    func recommendationContextReasons() {
        let snippet = Snippet(title: "Invoice", triggers: [], markdown: "Send the invoice today")
        var library = JanusLibrary(snippets: [snippet])
        library.manifest.settings.clipboardRecommendationsEnabled = true
        let context = RecommendationContext(clipboardText: "invoice details", selectedText: "unrelated bananas")

        let result = SnippetRecommendationService.recommendations(library: library, context: context)
        #expect(result[0].reasons.contains("Matches clipboard context"))
        #expect(!result[0].reasons.contains("Matches selected text"))

        library.manifest.settings.clipboardRecommendationsEnabled = false
        let disabled = SnippetRecommendationService.recommendations(library: library, context: context)
        #expect(disabled[0].reasons == ["Trusted snippet"])
    }

    @Test("old libraries decode with recommendation defaults and empty assets")
    func backwardCompatibility() throws {
        let id = UUID()
        let json = """
        {"manifest":{"schemaVersion":1,"settings":{},"folders":[],"tags":[],"packages":[],"appRules":[],"channels":[],"reviewRecords":[],"aiDrafts":[],"packageRollbackSnapshots":[],"actionPermissionGrants":[]},"snippets":[{"id":"\(id.uuidString)","title":"Old","triggers":[],"markdown":"text"}],"usageMetrics":[]}
        """
        let library = try JSONDecoder().decode(JanusLibrary.self, from: Data(json.utf8))
        #expect(library.snippets[0].assets.isEmpty)
        #expect(library.manifest.settings.contextualRecommendationsEnabled)
        #expect(!library.manifest.settings.clipboardRecommendationsEnabled)
        #expect(!library.manifest.settings.spotlightIndexingEnabled)
        #expect(!library.manifest.settings.systemDiagnosticsEnabled)
    }

    @Test("system search metadata excludes content and unsafe snippets")
    func systemSearchMetadata() {
        let safe = Snippet(title: "  Meeting Notes  ", triggers: [], markdown: "Private body")
        let action = Snippet(
            title: "Run Script",
            triggers: [],
            markdown: "secret command",
            insertionMode: .action,
            action: ActionDefinition(kind: .shell, source: "true")
        )
        let untrusted = Snippet(title: "Imported Secret", triggers: [], markdown: "private", trust: .untrusted)
        let metadata = SystemSearchMetadataService.searchableSnippets(
            in: JanusLibrary(snippets: [safe, action, untrusted])
        )

        #expect(metadata == [SnippetSearchMetadata(snippetID: safe.id, title: "Meeting Notes")])
    }

    @Test("clipboard access is requested only by reachable template content")
    func clipboardRequirementDetection() {
        let nested = Snippet(
            title: "Nested",
            triggers: [.init(kind: .prefix, value: "nested", usesDefaultPrefix: true)],
            markdown: "Copied: {{clipboard}}"
        )
        let parent = Snippet(
            title: "Parent",
            triggers: [],
            markdown: "Before {{snippet:nested}} after"
        )
        let plain = Snippet(title: "Plain", triggers: [], markdown: "No private context")
        let conditional = Snippet(
            title: "Conditional",
            triggers: [],
            markdown: "{{if:enabled}}{{clipboard}}{{endif}}"
        )
        let library = JanusLibrary(snippets: [parent, nested, plain, conditional])

        #expect(ExpansionRenderer.requiresClipboard(snippet: nested, library: library))
        #expect(ExpansionRenderer.requiresClipboard(snippet: parent, library: library))
        #expect(ExpansionRenderer.requiresClipboard(snippet: conditional, library: library))
        #expect(!ExpansionRenderer.requiresClipboard(snippet: plain, library: library))
    }

    @Test("expressions calculate compare join and add dates")
    func expressions() throws {
        #expect(try TemplateExpressionEvaluator.evaluate("amount * (1 + tax / 100)", variables: ["amount":"5000", "tax":"12.5"]).stringValue == "5625")
        #expect(try TemplateExpressionEvaluator.evaluate("join([\"a\", \"b\"], \"-\")", variables: [:]).stringValue == "a-b")
        #expect(try TemplateExpressionEvaluator.evaluate("dateAdd(\"2026-07-15\", 2)", variables: [:]).stringValue == "2026-07-17")
        #expect(throws: TemplateExpressionError.divisionByZero) { try TemplateExpressionEvaluator.evaluate("1 / 0", variables: [:]) }
    }

    @Test("non-finite template numbers do not trap")
    func nonFiniteTemplateNumbers() throws {
        let value = try TemplateExpressionEvaluator.evaluate("huge", variables: ["huge": "1e309"])
        #expect(value.stringValue == "inf")

        #expect(throws: TemplateExpressionError.self) {
            try TemplateExpressionEvaluator.evaluate(
                "dateAdd(\"2026-07-15\", huge)",
                variables: ["huge": "1e309"]
            )
        }

        let parsed = TemplateParser.parse("{{repeat:huge as item}}x{{endrepeat}}")
        let rendered = TemplateRenderer.render(
            tokens: parsed.tokens,
            context: ExpansionContext(userVariables: ["huge": "1e309"])
        )
        #expect(rendered.text.isEmpty)
        #expect(rendered.warnings.contains("Repeat count must be a finite number."))
    }

    @Test("template recursion and repeated work are bounded")
    func templateWorkLimits() throws {
        #expect(throws: TemplateExpressionError.depthLimit) {
            try TemplateExpressionEvaluator.evaluate(String(repeating: "!", count: 80) + "true", variables: [:])
        }

        let nestedBlocks = String(repeating: "{{if:true}}", count: 80)
            + "value"
            + String(repeating: "{{endif}}", count: 80)
        let parsedBlocks = TemplateParser.parse(nestedBlocks)
        #expect(parsedBlocks.issues.contains { $0.message == "Template block nesting limit exceeded." })

        let repeated = TemplateParser.parse("""
        {{repeat:100 as a}}{{repeat:100 as b}}{{repeat:100 as c}}x{{endrepeat}}{{endrepeat}}{{endrepeat}}
        """)
        let rendered = TemplateRenderer.render(tokens: repeated.tokens)
        #expect(rendered.text.count <= 100_000)
        #expect(rendered.warnings.contains("Template render work limit exceeded."))
    }

    @Test("conditions repeats formulas and validation render safely")
    func controlFlow() {
        let snippet = Snippet(title: "Quote", triggers: [], markdown: """
        {{if:amount > 10}}Large{{else}}Small{{endif}} {{formula:amount * 2}}
        {{repeat:3 as item}}{{formula:item}}{{endrepeat}}
        {{validate:amount > 0|Amount must be positive.}}
        """)
        let rendered = ExpansionRenderer.render(snippet: snippet, context: .init(mockedValues: ["amount":"12"]))
        #expect(rendered.text.contains("Large 24"))
        #expect(rendered.text.contains("123"))
        #expect(rendered.validationErrors.isEmpty)
        let invalid = ExpansionRenderer.render(snippet: snippet, context: .init(mockedValues: ["amount":"0"]))
        #expect(invalid.validationErrors == ["Amount must be positive."])
    }

    @Test("image tokens retain order and plain fallback")
    func images() {
        let asset = SnippetAsset(contentHash: "abc", mediaType: "image/png", originalFilename: "logo.png", byteSize: 12,
                                 pixelWidth: 10, pixelHeight: 10, accessibilityDescription: "Company logo")
        let snippet = Snippet(title: "Signature", triggers: [], markdown: "Before {{image:\(asset.id.uuidString)}} After", insertionMode: .richText, assets: [asset])
        let rendered = ExpansionRenderer.render(snippet: snippet)
        #expect(rendered.text == "Before Company logo After")
        #expect(rendered.contentSegments.contains(.image(asset)))
    }

    @Test("markdown tables become accessible HTML")
    func tables() {
        let html = MarkdownHTMLRenderer.render("| Name | Price |\n| --- | ---: |\n| Basic | $10 |")
        #expect(html.contains("<table>"))
        #expect(html.contains("<th>Name</th>"))
        #expect(html.contains("<td>$10</td>"))
    }

    @Test("escaped table pipes stay inside their cell")
    func escapedTablePipes() {
        let html = MarkdownHTMLRenderer.render("| Expression | Meaning |\n| --- | --- |\n| A \\| B | Either value |")

        #expect(html.contains("<td>A | B</td><td>Either value</td>"))
        #expect(!html.contains("<td>B</td>"))
    }
}
