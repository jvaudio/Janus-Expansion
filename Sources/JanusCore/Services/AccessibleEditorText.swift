import Foundation

/// Some editors expose text only through AXStringForRange, rather than AXValue. Require
/// a complete, bounded UTF-16 range so downstream caret and undo offsets remain valid.
public enum AccessibleEditorText {
    public static func read(
        value: () -> String?,
        characterCount: () -> Int?,
        textForRange: (NSRange) -> String?
    ) -> String? {
        if let text = value() { return text }
        guard let count = characterCount(), count >= 0, count <= 1_000_000,
              let text = textForRange(NSRange(location: 0, length: count)),
              text.utf16.count == count else { return nil }
        return text
    }
}
