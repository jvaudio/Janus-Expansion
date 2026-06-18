import JanusCore
import SwiftUI

struct JanusTheme {
    var settings: JanusSettings
    var colorScheme: ColorScheme

    var accent: Color {
        Color(hex: settings.accentColorHex)
    }

    var background: Color {
        colorScheme == .dark ? Color(red: 0.07, green: 0.07, blue: 0.10) : Color(red: 0.96, green: 0.97, blue: 0.99)
    }

    var pane: Color {
        colorScheme == .dark ? Color(red: 0.095, green: 0.095, blue: 0.13) : Color(red: 0.985, green: 0.988, blue: 0.995)
    }

    var elevated: Color {
        colorScheme == .dark ? Color(red: 0.13, green: 0.13, blue: 0.18) : .white
    }

    var selected: Color {
        colorScheme == .dark ? accent.opacity(0.24) : accent.opacity(0.13)
    }

    var border: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.10)
    }

    var mutedText: Color {
        colorScheme == .dark ? Color.white.opacity(0.48) : Color.black.opacity(0.48)
    }

    var subtleText: Color {
        colorScheme == .dark ? Color.white.opacity(0.34) : Color.black.opacity(0.34)
    }

    static func preferredColorScheme(for mode: AppearanceMode) -> ColorScheme? {
        switch mode {
        case .system:
            return nil
        case .light:
            return .light
        case .dark:
            return .dark
        }
    }
}

extension AppearanceMode {
    var label: String {
        switch self {
        case .system:
            return "System"
        case .light:
            return "Light"
        case .dark:
            return "Dark"
        }
    }
}
