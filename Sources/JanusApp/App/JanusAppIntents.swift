import AppIntents
import AppKit

@MainActor
final class JanusAppIntentBridge {
    static let shared = JanusAppIntentBridge()
    weak var store: JanusStore?

    private init() {}

    func setExpansionEnabled(_ isEnabled: Bool) -> String {
        if let store {
            store.setExpansionEnabled(isEnabled)
            return isEnabled ? "Janus expansion is on." : "Janus expansion is paused."
        }

        guard var library = LibraryPersistence.load() else {
            return "Open Janus once before changing expansion from Shortcuts."
        }
        library.manifest.settings.expansionEnabled = isEnabled
        do {
            try LibraryPersistence.save(library)
            return isEnabled ? "Janus expansion will resume." : "Janus expansion will pause."
        } catch {
            return "Janus could not save the expansion setting."
        }
    }

    func showQuickInsert() -> String {
        guard let store else {
            return "Open Janus before using Quick Insert."
        }
        store.showQuickInsert()
        NSApp.activate(ignoringOtherApps: true)
        return "Quick Insert is open."
    }

    /// Opens Capture for the current selection, or for `text` when Shortcuts passes some.
    /// Capture saves nothing until the user reviews it and chooses Save.
    func showCapture(text: String?) -> String {
        guard let store else {
            return "Open Janus before saving a selection as a snippet."
        }
        if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            store.showCapture(text: text, application: nil)
        } else {
            store.showCapture()
        }
        return "Review the snippet in Janus, then choose Save Snippet."
    }
}

struct OpenJanusIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Janus"
    static let description = IntentDescription("Open the Janus snippet library.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        NSApp.activate(ignoringOtherApps: true)
        return .result(dialog: "Janus is open.")
    }
}

struct OpenQuickInsertIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Quick Insert"
    static let description = IntentDescription("Open Janus Quick Insert without reading the clipboard unless you opted in.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: JanusAppIntentBridge.shared.showQuickInsert()))
    }
}

struct SaveSelectionAsSnippetIntent: AppIntent {
    static let title: LocalizedStringResource = "Save Selection as Snippet"
    static let description = IntentDescription("Capture the selected text, or text you pass in, and review it as a new Janus snippet. Nothing is saved until you choose Save.")
    // Capture reads the selection from the app in front, so Janus comes forward afterwards.
    static let openAppWhenRun = false

    @Parameter(title: "Text", description: "Text to capture instead of the current selection.")
    var text: String?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: JanusAppIntentBridge.shared.showCapture(text: text)))
    }
}

struct PauseJanusExpansionIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause Janus Expansion"
    static let description = IntentDescription("Pause automatic text expansion until it is resumed.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: JanusAppIntentBridge.shared.setExpansionEnabled(false)))
    }
}

struct ResumeJanusExpansionIntent: AppIntent {
    static let title: LocalizedStringResource = "Resume Janus Expansion"
    static let description = IntentDescription("Resume automatic text expansion.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: JanusAppIntentBridge.shared.setExpansionEnabled(true)))
    }
}

struct JanusAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenJanusIntent(),
            phrases: ["Open \(.applicationName)"],
            shortTitle: "Open Janus",
            systemImageName: "text.cursor"
        )
        AppShortcut(
            intent: OpenQuickInsertIntent(),
            phrases: ["Quick Insert with \(.applicationName)"],
            shortTitle: "Quick Insert",
            systemImageName: "text.magnifyingglass"
        )
        AppShortcut(
            intent: SaveSelectionAsSnippetIntent(),
            phrases: ["Save selection as a snippet in \(.applicationName)"],
            shortTitle: "Save Selection",
            systemImageName: "text.badge.plus"
        )
        AppShortcut(
            intent: PauseJanusExpansionIntent(),
            phrases: ["Pause \(.applicationName) expansion"],
            shortTitle: "Pause Expansion",
            systemImageName: "pause.circle"
        )
        AppShortcut(
            intent: ResumeJanusExpansionIntent(),
            phrases: ["Resume \(.applicationName) expansion"],
            shortTitle: "Resume Expansion",
            systemImageName: "play.circle"
        )
    }
}
