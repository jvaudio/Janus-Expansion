import Foundation
import Testing
@testable import JanusCore

@Suite("Markdown formatter")
struct MarkdownFormatterTests {
    @Test("wraps selected text with bold markers")
    func boldWrap() {
        let text = "Good morning"
        let result = MarkdownFormatter.apply(.bold, to: text, selectedRange: NSRange(location: 5, length: 7))

        #expect(result.text == "Good **morning**")
        #expect(result.selectedRange == NSRange(location: 7, length: 7))
    }

    @Test("inserts placeholder when no text is selected")
    func placeholderInsertion() {
        let result = MarkdownFormatter.apply(.italic, to: "Hello ", selectedRange: NSRange(location: 6, length: 0))

        #expect(result.text == "Hello _italic text_")
        #expect(result.selectedRange == NSRange(location: 7, length: 11))
    }

    @Test("formats selected lines as task list")
    func taskList() {
        let text = "first\nsecond\nthird"
        let result = MarkdownFormatter.apply(.taskList, to: text, selectedRange: NSRange(location: 0, length: 12))

        #expect(result.text == "- [ ] first\n- [ ] second\nthird")
    }

    @Test("formats selected lines as ordered list")
    func orderedList() {
        let text = "alpha\nbeta"
        let result = MarkdownFormatter.apply(.orderedList, to: text, selectedRange: NSRange(location: 0, length: text.utf16.count))

        #expect(result.text == "1. alpha\n2. beta")
    }

    @Test("indents and outdents selected lines for nested lists")
    func nestedListIndentation() {
        let text = "- parent\n- child"
        let indented = MarkdownFormatter.apply(.indent, to: text, selectedRange: NSRange(location: 9, length: 7))

        #expect(indented.text == "- parent\n  - child")

        let outdented = MarkdownFormatter.apply(.outdent, to: indented.text, selectedRange: NSRange(location: 11, length: 7))

        #expect(outdented.text == "- parent\n- child")
    }
}
