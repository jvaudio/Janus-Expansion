import Foundation

/// The four named accents offered by the Janus 27 design language.
public enum JanusAccentName: String, Codable, CaseIterable, Identifiable, Sendable {
    case iris
    case teal
    case ember
    case graphite

    public static let `default` = JanusAccentName.iris

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .iris: "Iris"
        case .teal: "Teal"
        case .ember: "Ember"
        case .graphite: "Graphite"
        }
    }

    /// The swatch shown in Settings > Appearance. It is also written to the
    /// legacy `accentColorHex` field so older builds keep a matching accent.
    public var swatchHex: String {
        switch self {
        case .iris: "#7A78FF"
        case .teal: "#2FBFA9"
        case .ember: "#F0833A"
        case .graphite: "#8A8A99"
        }
    }

    /// Maps a legacy free-form accent hex to the closest named accent.
    /// Hue decides between the chromatic accents; low-saturation colors map to Graphite.
    public static func nearest(toHex hex: String) -> JanusAccentName {
        guard let color = RGB(hex: hex) else { return .default }
        let target = color.hsv
        if target.saturation < 0.18 {
            return .graphite
        }

        let chromatic: [JanusAccentName] = [.iris, .teal, .ember]
        return chromatic.min { lhs, rhs in
            hueDistance(target.hue, lhs.referenceHue) < hueDistance(target.hue, rhs.referenceHue)
        } ?? .default
    }

    private var referenceHue: Double {
        RGB(hex: swatchHex)?.hsv.hue ?? 0
    }

    private static func hueDistance(_ lhs: Double, _ rhs: Double) -> Double {
        let difference = abs(lhs - rhs).truncatingRemainder(dividingBy: 360)
        return min(difference, 360 - difference)
    }
}

/// The global interface text scale. Every font size and the listed pane widths
/// and control heights are multiplied by this value.
public enum UITextScale {
    public static let standard = 1.0
    public static let large = 1.15
    public static let extraLarge = 1.3
    public static let huge = 1.5

    public static let allowedValues = [standard, large, extraLarge, huge]
    public static let defaultValue = large

    public static func normalized(_ value: Double) -> Double {
        guard value.isFinite else { return defaultValue }
        return allowedValues.min { abs($0 - value) < abs($1 - value) } ?? defaultValue
    }

    public static func larger(than value: Double) -> Double {
        let index = allowedValues.firstIndex(of: normalized(value)) ?? 1
        return allowedValues[min(allowedValues.count - 1, index + 1)]
    }

    public static func smaller(than value: Double) -> Double {
        let index = allowedValues.firstIndex(of: normalized(value)) ?? 1
        return allowedValues[max(0, index - 1)]
    }

    public static func label(for value: Double) -> String {
        switch normalized(value) {
        case standard: "Standard"
        case extraLarge: "X-Large"
        case huge: "Huge"
        default: "Large"
        }
    }

    public static func percentLabel(for value: Double) -> String {
        "\(Int((normalized(value) * 100).rounded()))%"
    }
}

private struct RGB {
    var red: Double
    var green: Double
    var blue: Double

    init?(hex: String) {
        guard let normalized = ThemeColorValidator.normalizedHex(hex),
              let value = UInt32(normalized.dropFirst(), radix: 16)
        else {
            return nil
        }
        red = Double((value >> 16) & 0xFF) / 255
        green = Double((value >> 8) & 0xFF) / 255
        blue = Double(value & 0xFF) / 255
    }

    var hsv: (hue: Double, saturation: Double) {
        let maximum = max(red, green, blue)
        let minimum = min(red, green, blue)
        let delta = maximum - minimum
        guard delta > 0 else { return (0, 0) }

        let hue: Double
        switch maximum {
        case red:
            hue = 60 * ((green - blue) / delta).truncatingRemainder(dividingBy: 6)
        case green:
            hue = 60 * ((blue - red) / delta + 2)
        default:
            hue = 60 * ((red - green) / delta + 4)
        }
        return (hue < 0 ? hue + 360 : hue, delta / maximum)
    }
}
