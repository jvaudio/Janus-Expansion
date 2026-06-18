import AppKit
import SwiftUI

@MainActor
enum SettingsOpener {
    private static var controller: SettingsWindowController?

    static func open(store: JanusStore) {
        NSApp.activate(ignoringOtherApps: true)
        if controller == nil {
            controller = SettingsWindowController(store: store)
        }
        controller?.show()
    }
}

@MainActor
private final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let store: JanusStore

    init(store: JanusStore) {
        self.store = store
        let hostingView = NSHostingView(
            rootView: SettingsView()
                .environmentObject(store)
                .preferredColorScheme(JanusTheme.preferredColorScheme(for: store.library.manifest.settings.appearanceMode))
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 420),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Janus Settings"
        window.contentView = hostingView
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        if window?.isVisible != true {
            window?.center()
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}
