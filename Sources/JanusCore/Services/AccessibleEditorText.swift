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

extension AccessibleEditorText {
    /// A short, escaped view of the text just before the caret, for Diagnostics. Shows at most
    /// `limit` characters, with line breaks, tabs and invisible characters spelled out, so a
    /// mismatch between what was typed and what the editor reports can be seen at a glance.
    public static func diagnosticTail(of textBeforeCaret: String, limit: Int = 16) -> String {
        let tail = textBeforeCaret.suffix(max(0, limit))
        var escaped = ""
        for scalar in tail.unicodeScalars {
            switch scalar {
            case "\n": escaped += "\\n"
            case "\r": escaped += "\\r"
            case "\t": escaped += "\\t"
            case "\"": escaped += "\\\""
            case "\\": escaped += "\\\\"
            default:
                if scalar.properties.generalCategory == .control
                    || scalar.properties.generalCategory == .format
                    || scalar.value == 0xFFFC {
                    escaped += String(format: "\\u{%04X}", scalar.value)
                } else {
                    escaped.unicodeScalars.append(scalar)
                }
            }
        }
        let prefix = textBeforeCaret.count > tail.count ? "…" : ""
        return "\"" + prefix + escaped + "\""
    }
}
