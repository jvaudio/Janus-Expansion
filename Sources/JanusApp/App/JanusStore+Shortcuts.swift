import Carbon.HIToolbox
import Combine
import Foundation

extension JanusStore {
    /// System-wide ⌥⇧C, ⌥⇧R, ⌥⌘Z, and ⌃1–9, as turned on in Settings → Insertion. The Snippets
    /// menu lists the same shortcuts.
    func installGlobalShortcuts() {
        GlobalShortcutController.shared(for: self).start()
        installPinnedHotKeys()
    }
}

/// Registers the system-wide command shortcuts and keeps them in step with their settings:
/// ⌥⇧C and ⌥⇧R follow "Save Selection and Rewrite in any app", ⌥⌘Z follows "Undo last
/// expansion". Pinned ⌃1–9 shortcuts live in `DiscoveryServices`.
@MainActor
final class GlobalShortcutController {
    private static var controllers: [ObjectIdentifier: GlobalShortcutController] = [:]

    static func shared(for store: JanusStore) -> GlobalShortcutController {
        let key = ObjectIdentifier(store)
        if let existing = controllers[key] {
            return existing
        }
        let controller = GlobalShortcutController(store: store)
        controllers[key] = controller
        return controller
    }

    private struct State: Equatable {
        var commands: Bool
        var undo: Bool
    }

    private weak var store: JanusStore?
    private var observation: AnyCancellable?

    private init(store: JanusStore) {
        self.store = store
    }

    /// Starts following the settings. Safe to call more than once.
    func start() {
        guard observation == nil, let store else { return }
        observation = store.$library
            .map { library in
                let insertion = library.manifest.settings.insertion
                return State(commands: insertion.systemWideShortcutsEnabled, undo: insertion.undoLastExpansionEnabled)
            }
            .removeDuplicates()
            .sink { [weak self] state in
                self?.apply(state)
            }
    }

    private func apply(_ state: State) {
        let hotKeys = GlobalHotKeyService.shared
        if state.commands {
            hotKeys.register("capture", shortcut: .option(shift: true, kVK_ANSI_C)) { [weak store] in
                store?.showCapture()
            }
            hotKeys.register("rewrite", shortcut: .option(shift: true, kVK_ANSI_R)) { [weak store] in
                store?.showRewrite()
            }
        } else {
            hotKeys.unregister("capture")
            hotKeys.unregister("rewrite")
        }
        if state.undo {
            hotKeys.register("undoExpansion", shortcut: .option(command: true, kVK_ANSI_Z)) { [weak store] in
                store?.undoLastExpansion()
            }
        } else {
            hotKeys.unregister("undoExpansion")
        }
    }
}
