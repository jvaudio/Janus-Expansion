import AppKit

/// Handles ⌘+ / ⌘= (larger), ⌘− (smaller), and ⌘0 (reset to Large) in every Janus window,
/// including sheets and Settings. The View menu shows the same commands for discoverability.
@MainActor
final class TextScaleKeyMonitor {
    static let shared = TextScaleKeyMonitor()

    private var monitor: Any?
    private weak var store: JanusStore?

    func install(store: JanusStore) {
        self.store = store
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.handle(event) else { return event }
            return nil
        }
    }

    private func handle(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard modifiers.contains(.command),
              !modifiers.contains(.control),
              !modifiers.contains(.option),
              let store,
              let characters = event.charactersIgnoringModifiers
        else {
            return false
        }

        switch characters {
        case "=", "+":
            store.increaseTextScale()
        case "-":
            store.decreaseTextScale()
        case "0":
            store.resetTextScale()
        default:
            return false
        }
        return true
    }
}
