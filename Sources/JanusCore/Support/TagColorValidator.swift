import Foundation

public enum TagColorValidator {
    private static let pattern = #"^#[0-9A-Fa-f]{6}$"#

    public static func isValid(_ colorHex: String) -> Bool {
        colorHex.range(of: pattern, options: .regularExpression) != nil
    }
}

public enum CursorHint {
    public static let marker = "$|$"

    public static func normalize(_ markdown: String) -> NormalizedInsertion {
        guard let range = markdown.range(of: marker) else {
            return NormalizedInsertion(text: markdown, cursorOffset: nil)
        }

        var text = markdown
        let offset = text.distance(from: text.startIndex, to: range.lowerBound)
        text.removeSubrange(range)
        return NormalizedInsertion(text: text, cursorOffset: offset)
    }
}

public struct NormalizedInsertion: Equatable, Sendable {
    public var text: String
    public var cursorOffset: Int?

    public init(text: String, cursorOffset: Int?) {
        self.text = text
        self.cursorOffset = cursorOffset
    }
}
