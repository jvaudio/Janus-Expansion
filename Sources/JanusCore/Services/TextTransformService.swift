import Foundation

public enum TextTransformKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case wrapDoubleQuotes
    case wrapCodeBlock
    case markdownLink
    case sortLinesAscending
    case sortLinesDescending
    case uppercase
    case lowercase
    case titleCase
    case normalizeMarkdown
    case prettyPrintJSON
    case minifyJSON
    case urlEncode
    case urlDecode
    case reformatDate

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .wrapDoubleQuotes: "Wrap In Quotes"
        case .wrapCodeBlock: "Code Block"
        case .markdownLink: "Markdown Link"
        case .sortLinesAscending: "Sort Lines A-Z"
        case .sortLinesDescending: "Sort Lines Z-A"
        case .uppercase: "Uppercase"
        case .lowercase: "Lowercase"
        case .titleCase: "Title Case"
        case .normalizeMarkdown: "Normalize Markdown"
        case .prettyPrintJSON: "Pretty JSON"
        case .minifyJSON: "Minify JSON"
        case .urlEncode: "URL Encode"
        case .urlDecode: "URL Decode"
        case .reformatDate: "Date To ISO"
        }
    }

    public var systemImage: String {
        switch self {
        case .wrapDoubleQuotes, .wrapCodeBlock, .markdownLink:
            "text.quote"
        case .sortLinesAscending, .sortLinesDescending:
            "arrow.up.arrow.down"
        case .uppercase, .lowercase, .titleCase:
            "textformat"
        case .normalizeMarkdown:
            "list.bullet"
        case .prettyPrintJSON, .minifyJSON:
            "curlybraces"
        case .urlEncode, .urlDecode:
            "link"
        case .reformatDate:
            "calendar"
        }
    }
}

public struct TextTransformResult: Equatable, Sendable {
    public var text: String
    public var warnings: [String]

    public init(text: String, warnings: [String] = []) {
        self.text = text
        self.warnings = warnings
    }
}

public enum TextTransformError: Error, Equatable, LocalizedError, Sendable {
    case emptyInput
    case invalidJSON
    case invalidURLText
    case invalidDate

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            "No selected text is available to transform."
        case .invalidJSON:
            "The selected text is not valid JSON."
        case .invalidURLText:
            "The selected text is not valid URL-encoded text."
        case .invalidDate:
            "The selected text is not a supported date."
        }
    }
}

public enum TextTransformService {
    public static func apply(_ kind: TextTransformKind, to text: String) throws -> TextTransformResult {
        guard !text.isEmpty else {
            throw TextTransformError.emptyInput
        }

        switch kind {
        case .wrapDoubleQuotes:
            return TextTransformResult(text: #""\#(text)""#)
        case .wrapCodeBlock:
            return TextTransformResult(text: "```\n\(text)\n```")
        case .markdownLink:
            return TextTransformResult(text: "[\(text)](https://)")
        case .sortLinesAscending:
            return TextTransformResult(text: sortLines(in: text, descending: false))
        case .sortLinesDescending:
            return TextTransformResult(text: sortLines(in: text, descending: true))
        case .uppercase:
            return TextTransformResult(text: text.uppercased())
        case .lowercase:
            return TextTransformResult(text: text.lowercased())
        case .titleCase:
            return TextTransformResult(text: titleCase(text))
        case .normalizeMarkdown:
            return TextTransformResult(text: normalizeMarkdown(text))
        case .prettyPrintJSON:
            return try TextTransformResult(text: json(text, prettyPrinted: true))
        case .minifyJSON:
            return try TextTransformResult(text: json(text, prettyPrinted: false))
        case .urlEncode:
            guard let encoded = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
                throw TextTransformError.invalidURLText
            }
            return TextTransformResult(text: encoded)
        case .urlDecode:
            guard let decoded = text.removingPercentEncoding else {
                throw TextTransformError.invalidURLText
            }
            return TextTransformResult(text: decoded)
        case .reformatDate:
            return try TextTransformResult(text: isoDate(from: text))
        }
    }

    private static func sortLines(in text: String, descending: Bool) -> String {
        let hasTrailingNewline = text.hasSuffix("\n")
        let body = hasTrailingNewline ? String(text.dropLast()) : text
        let sorted = body
            .components(separatedBy: "\n")
            .sorted { left, right in
                let result = left.localizedCaseInsensitiveCompare(right)
                return descending ? result == .orderedDescending : result == .orderedAscending
            }
            .joined(separator: "\n")
        return hasTrailingNewline ? sorted + "\n" : sorted
    }

    private static func titleCase(_ text: String) -> String {
        text
            .lowercased()
            .capitalized
    }

    private static func normalizeMarkdown(_ text: String) -> String {
        text
            .components(separatedBy: "\n")
            .map { line in
                var updated = line.trimmingCharacters(in: .whitespaces)
                if updated.range(of: #"^#{1,}\S"#, options: .regularExpression) != nil {
                    let headingMarks = updated.prefix { $0 == "#" }
                    let level = min(6, headingMarks.count)
                    let body = updated.dropFirst(headingMarks.count).trimmingCharacters(in: .whitespaces)
                    updated = String(repeating: "#", count: level) + " " + body
                }
                if updated.range(of: #"^[*+]\s+"#, options: .regularExpression) != nil {
                    updated = "- " + updated.dropFirst(2)
                }
                return updated
            }
            .joined(separator: "\n")
    }

    private static func json(_ text: String, prettyPrinted: Bool) throws -> String {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data)
        else {
            throw TextTransformError.invalidJSON
        }

        let options: JSONSerialization.WritingOptions = prettyPrinted ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        guard let output = try? JSONSerialization.data(withJSONObject: object, options: options),
              let string = String(data: output, encoding: .utf8)
        else {
            throw TextTransformError.invalidJSON
        }
        return string
    }

    private static func isoDate(from text: String) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let output = DateFormatter()
        output.locale = Locale(identifier: "en_US_POSIX")
        output.timeZone = TimeZone(secondsFromGMT: 0)
        output.dateFormat = "yyyy-MM-dd"

        if let date = ISO8601DateFormatter().date(from: trimmed) {
            return output.string(from: date)
        }

        for format in ["M/d/yyyy", "MM/dd/yyyy", "M-d-yyyy", "MM-dd-yyyy", "yyyy-MM-dd", "MMM d, yyyy", "MMMM d, yyyy"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) {
                return output.string(from: date)
            }
        }

        throw TextTransformError.invalidDate
    }
}
