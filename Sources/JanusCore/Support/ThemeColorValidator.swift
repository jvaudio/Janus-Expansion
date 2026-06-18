import Foundation

public enum ThemeColorValidator {
    public static func normalizedHex(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard raw.count == 3 || raw.count == 6,
              raw.allSatisfy(\.isHexDigit)
        else {
            return nil
        }

        if raw.count == 3 {
            let expanded = raw.flatMap { [$0, $0] }
            return "#" + String(expanded).uppercased()
        }

        return "#" + raw.uppercased()
    }

    public static func isValid(_ value: String) -> Bool {
        normalizedHex(value) != nil
    }
}
