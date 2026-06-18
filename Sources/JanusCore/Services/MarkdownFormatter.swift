import Foundation

public enum MarkdownFormatCommand: Equatable, Sendable {
    case bold
    case italic
    case inlineCode
    case link
    case heading(level: Int)
    case unorderedList
    case orderedList
    case taskList
    case indent
    case outdent
    case blockQuote
    case codeBlock
}

public struct MarkdownFormatResult: Equatable, Sendable {
    public var text: String
    public var selectedRange: NSRange

    public init(text: String, selectedRange: NSRange) {
        self.text = text
        self.selectedRange = selectedRange
    }
}

public enum MarkdownFormatter {
    public static func apply(
        _ command: MarkdownFormatCommand,
        to text: String,
        selectedRange: NSRange
    ) -> MarkdownFormatResult {
        switch command {
        case .bold:
            wrapSelection(in: text, selectedRange: selectedRange, prefix: "**", suffix: "**", placeholder: "bold text")
        case .italic:
            wrapSelection(in: text, selectedRange: selectedRange, prefix: "_", suffix: "_", placeholder: "italic text")
        case .inlineCode:
            wrapSelection(in: text, selectedRange: selectedRange, prefix: "`", suffix: "`", placeholder: "code")
        case .link:
            wrapSelection(in: text, selectedRange: selectedRange, prefix: "[", suffix: "](https://)", placeholder: "link text")
        case let .heading(level):
            prefixLines(in: text, selectedRange: selectedRange, prefix: String(repeating: "#", count: max(1, min(level, 6))) + " ")
        case .unorderedList:
            prefixLines(in: text, selectedRange: selectedRange, prefix: "- ")
        case .orderedList:
            prefixOrderedLines(in: text, selectedRange: selectedRange)
        case .taskList:
            prefixLines(in: text, selectedRange: selectedRange, prefix: "- [ ] ")
        case .indent:
            prefixLines(in: text, selectedRange: selectedRange, prefix: "  ", allowEmptyLines: true)
        case .outdent:
            outdentLines(in: text, selectedRange: selectedRange)
        case .blockQuote:
            prefixLines(in: text, selectedRange: selectedRange, prefix: "> ")
        case .codeBlock:
            wrapSelection(in: text, selectedRange: selectedRange, prefix: "```\n", suffix: "\n```", placeholder: "code")
        }
    }

    private static func wrapSelection(
        in text: String,
        selectedRange: NSRange,
        prefix: String,
        suffix: String,
        placeholder: String
    ) -> MarkdownFormatResult {
        guard let range = Range(selectedRange, in: text) else {
            return MarkdownFormatResult(text: text, selectedRange: selectedRange)
        }

        let selectedText = String(text[range])
        let replacementBody = selectedText.isEmpty ? placeholder : selectedText
        let replacement = prefix + replacementBody + suffix
        var updated = text
        updated.replaceSubrange(range, with: replacement)

        let selectionLocation = selectedRange.location + prefix.utf16.count
        let selectionLength = replacementBody.utf16.count
        return MarkdownFormatResult(
            text: updated,
            selectedRange: NSRange(location: selectionLocation, length: selectionLength)
        )
    }

    private static func prefixLines(
        in text: String,
        selectedRange: NSRange,
        prefix: String,
        allowEmptyLines: Bool = false
    ) -> MarkdownFormatResult {
        let lineRange = (text as NSString).lineRange(for: selectedRange)
        let selectedText = (text as NSString).substring(with: lineRange)
        let hasTrailingNewline = selectedText.hasSuffix("\n")
        let body = hasTrailingNewline ? String(selectedText.dropLast()) : selectedText
        let prefixed = body
            .components(separatedBy: "\n")
            .map { line in
                if !allowEmptyLines, line.isEmpty {
                    return line
                }
                return line.hasPrefix(prefix) ? line : prefix + line
            }
            .joined(separator: "\n")
        let replacement = hasTrailingNewline ? prefixed + "\n" : prefixed
        let updated = (text as NSString).replacingCharacters(in: lineRange, with: replacement)
        let addedLength = (replacement as NSString).length - lineRange.length
        return MarkdownFormatResult(
            text: updated,
            selectedRange: NSRange(location: selectedRange.location + prefix.utf16.count, length: max(0, selectedRange.length + addedLength))
        )
    }

    private static func outdentLines(in text: String, selectedRange: NSRange) -> MarkdownFormatResult {
        let lineRange = (text as NSString).lineRange(for: selectedRange)
        let selectedText = (text as NSString).substring(with: lineRange)
        let hasTrailingNewline = selectedText.hasSuffix("\n")
        let body = hasTrailingNewline ? String(selectedText.dropLast()) : selectedText
        let replacementBody = body
            .components(separatedBy: "\n")
            .map { line -> String in
                if line.hasPrefix("  ") {
                    return String(line.dropFirst(2))
                }
                if line.hasPrefix("\t") {
                    return String(line.dropFirst())
                }
                return line
            }
            .joined(separator: "\n")
        let replacement = hasTrailingNewline ? replacementBody + "\n" : replacementBody
        let updated = (text as NSString).replacingCharacters(in: lineRange, with: replacement)
        let removedLength = lineRange.length - (replacement as NSString).length
        return MarkdownFormatResult(
            text: updated,
            selectedRange: NSRange(location: max(0, selectedRange.location - min(2, selectedRange.location)), length: max(0, selectedRange.length - removedLength))
        )
    }

    private static func prefixOrderedLines(in text: String, selectedRange: NSRange) -> MarkdownFormatResult {
        let lineRange = (text as NSString).lineRange(for: selectedRange)
        let selectedText = (text as NSString).substring(with: lineRange)
        let hasTrailingNewline = selectedText.hasSuffix("\n")
        let body = hasTrailingNewline ? String(selectedText.dropLast()) : selectedText
        let lines = body.components(separatedBy: "\n")
        let prefixed = lines.enumerated()
            .map { index, line in line.range(of: #"^\d+\. "#, options: .regularExpression) == nil ? "\(index + 1). \(line)" : line }
            .joined(separator: "\n")
        let replacement = hasTrailingNewline ? prefixed + "\n" : prefixed
        let updated = (text as NSString).replacingCharacters(in: lineRange, with: replacement)
        let addedLength = (replacement as NSString).length - lineRange.length
        return MarkdownFormatResult(
            text: updated,
            selectedRange: NSRange(location: selectedRange.location + 3, length: max(0, selectedRange.length + addedLength))
        )
    }
}
