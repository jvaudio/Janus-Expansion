import AppKit

/// The main "Janus" window. Quick Insert, Capture, Rewrite, fill-in forms, and the choice
/// picker present inside it, so every path that needs it goes through `show()`: it brings the
/// window forward, restores it from the Dock, or opens a new one after it was closed.
@MainActor
enum MainWindow {
    /// The window title SwiftUI gives the main `WindowGroup`.
    static let title = "Janus"

    /// The main window when it is on screen or minimized. A closed window can linger in
    /// `NSApp.windows` after SwiftUI tears its scene down, so it does not count. `canBecomeMain`
    /// keeps panels such as the menu bar extra's window out, but a minimized window reports
    /// false too, so minimized windows are matched separately.
    static var current: NSWindow? {
        let candidates = NSApp.windows.filter { $0.title == title }
        return candidates.first { $0.isVisible && $0.canBecomeMain }
            ?? candidates.first { $0.isMiniaturized }
    }

    /// Activates Janus and shows the main window, opening a new one when there is none.
    static func show() {
        NSApp.activate(ignoringOtherApps: true)
        guard let window = current else {
            openNew()
            return
        }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
    }

    /// Runs File → New Janus Window, the command SwiftUI installs for the main `WindowGroup`.
    private static func openNew() {
        guard let item = newWindowItem(in: NSApp.mainMenu), let menu = item.menu else { return }
        menu.performActionForItem(at: menu.index(of: item))
    }

    private static func newWindowItem(in menu: NSMenu?) -> NSMenuItem? {
        guard let menu else { return nil }
        for item in menu.items {
            if item.title == "New \(title) Window" {
                return item
            }
            if let found = newWindowItem(in: item.submenu) {
                return found
            }
        }
        return nil
    }
}
