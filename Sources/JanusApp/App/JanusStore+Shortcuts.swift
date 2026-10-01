import Carbon.HIToolbox
import Foundation

extension JanusStore {
    /// System-wide ⌥⇧C, ⌥⇧R, and ⌥⌘Z. The Snippets menu lists the same shortcuts.
    func installGlobalShortcuts() {
        let hotKeys = GlobalHotKeyService.shared
        hotKeys.register("capture", shortcut: .option(shift: true, kVK_ANSI_C)) { [weak self] in
            self?.showCapture()
        }
        hotKeys.register("rewrite", shortcut: .option(shift: true, kVK_ANSI_R)) { [weak self] in
            self?.showRewrite()
        }
        hotKeys.register("undoExpansion", shortcut: .option(command: true, kVK_ANSI_Z)) { [weak self] in
            self?.undoLastExpansion()
        }
        installPinnedHotKeys()
    }
}
