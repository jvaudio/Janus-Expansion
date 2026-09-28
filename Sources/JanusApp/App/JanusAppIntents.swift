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
