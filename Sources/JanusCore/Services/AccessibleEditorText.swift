import Foundation

/// Some editors expose text only through AXStringForRange, rather than AXValue. Require
/// a complete, bounded UTF-16 range so downstream caret and undo offsets remain valid.
public enum AccessibleEditorText {
    /// A virtualized editor may refuse a single full-range request. Require a complete,
    /// stable result from two adjacent ranges, split at the caret, before using offsets.
    public static func readAroundCaret(
        caret: Int, count: Int, textForRange: (NSRange) -> String?
    ) -> String? {
        guard (1...1_000_000).contains(count), (0...count).contains(caret) else { return nil }
        let split = caret > 0 && caret < count ? caret : count / 2
        guard split > 0, let prefix = textForRange(NSRange(location: 0, length: split)),
              prefix.utf16.count == split,
              let suffix = textForRange(NSRange(location: split, length: count - split)),
              suffix.utf16.count == count - split else { return nil }
        return prefix + suffix
    }

    public static func read(
        preferRange: Bool = false,
        value: () -> String?,
        characterCount: () -> Int?,
        textForRange: (NSRange) -> String?
    ) -> String? {
        // Electron may supply an empty or placeholder AXValue even when the text
        // range is available. Never splice a partial range into a different value.
        let direct = preferRange ? nil : value()
        if let direct, !direct.isEmpty { return direct }
        guard let count = characterCount() else { return preferRange ? value() : direct }
        guard (0...1_000_000).contains(count) else { return nil }
        if count == 0 {
            let fallback = preferRange ? value() : direct
            return fallback?.isEmpty == true ? "" : nil
        }
        if let text = textForRange(NSRange(location: 0, length: count)) {
            return text.utf16.count == count ? text : nil
        }
        guard let fallback = preferRange ? value() : direct, fallback.utf16.count == count else { return nil }
        return fallback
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
