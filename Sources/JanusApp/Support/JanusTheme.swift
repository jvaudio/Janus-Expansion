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

extension LibraryChannelKind {
    var label: String {
        switch self {
        case .personal:
            return "Personal"
        case .team:
            return "Team"
        case .package:
            return "Package"
        }
    }
}

extension LibraryChannelTrustPolicy {
    var label: String {
        switch self {
        case .inheritSnippetTrust:
            return "Inherit snippet trust"
        case .reviewRequired:
            return "Review required"
        case .disabledByDefault:
            return "Disabled by default"
        }
    }
}

extension LibraryChannelEditRights {
    var label: String {
        switch self {
        case .readWrite:
            return "Read/write"
        case .readOnly:
            return "Read-only"
        }
    }
}

extension LibraryChannelUpdatePolicy {
    var label: String {
        switch self {
        case .manual:
            return "Manual"
        case .pinned:
            return "Pinned"
        case .autoCheck:
            return "Auto-check"
        }
    }
}

extension SnippetReviewKind {
    var label: String {
        switch self {
        case .snippetRequest:
            return "Snippet request"
        case .outdatedFlag:
            return "Outdated flag"
        case .importedSnippetReview:
            return "Imported review"
        case .promotionRequest:
            return "Promotion request"
        }
    }

    var systemImage: String {
        switch self {
        case .snippetRequest:
            return "text.badge.plus"
        case .outdatedFlag:
            return "flag"
        case .importedSnippetReview:
            return "checkmark.shield"
        case .promotionRequest:
            return "square.and.arrow.up"
        }
    }
}

extension SnippetReviewStatus {
    var label: String {
        switch self {
        case .pending:
            return "Pending"
        case .approved:
            return "Approved"
        case .rejected:
            return "Rejected"
        }
    }
}

extension AIDraftKind {
    var label: String {
        switch self {
        case .snippetDraft:
            return "Snippet"
        case .rewriteSelection:
            return "Rewrite"
        case .summarizeSelection:
            return "Summary"
        case .variants:
            return "Variants"
        case .triggerSuggestions:
            return "Triggers"
        }
    }
}

extension AIDraftStatus {
    var label: String {
        switch self {
        case .reviewRequired:
            return "Review"
        case .saved:
            return "Saved"
        case .inserted:
            return "Inserted"
        case .dismissed:
            return "Dismissed"
        }
    }
}
