import AppKit
import SwiftUI

@MainActor
enum SettingsOpener {
    private static var controller: SettingsWindowController?

    static func open(
        store: JanusStore,
        onboarding: OnboardingCoordinator? = nil,
        updater: JanusUpdateController
    ) {
        NSApp.activate(ignoringOtherApps: true)
        if controller == nil {
            controller = SettingsWindowController(store: store, onboarding: onboarding, updater: updater)
        }
        controller?.update(onboarding: onboarding, updater: updater)
        controller?.show()
    }
}

@MainActor
private final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let store: JanusStore
    private var onboarding: OnboardingCoordinator?
    private var updater: JanusUpdateController

    init(store: JanusStore, onboarding: OnboardingCoordinator?, updater: JanusUpdateController) {
        self.store = store
        self.onboarding = onboarding
        self.updater = updater
        let hostingView = NSHostingView(rootView: SettingsWindowRoot(store: store, onboarding: onboarding, updater: updater))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 768, height: 826),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Janus Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.contentView = hostingView
        window.minSize = NSSize(width: 760, height: 700)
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

    func update(onboarding: OnboardingCoordinator?, updater: JanusUpdateController) {
        self.onboarding = onboarding ?? self.onboarding
        self.updater = updater
        window?.contentView = NSHostingView(
            rootView: SettingsWindowRoot(store: store, onboarding: self.onboarding, updater: updater)
        )
    }
}

private struct SettingsWindowRoot: View {
    @ObservedObject var store: JanusStore
    var onboarding: OnboardingCoordinator?
    @ObservedObject var updater: JanusUpdateController
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)

        Group {
            if let onboarding {
                SettingsView()
                    .environmentObject(store)
                    .environmentObject(onboarding)
                    .environmentObject(updater)
                    .onboardingTourOverlay(theme: theme, allowedTargets: [.settings]) {
                        SettingsOpener.open(store: store, onboarding: onboarding, updater: updater)
                    }
            } else {
                SettingsView()
                    .environmentObject(store)
                    .environmentObject(updater)
            }
        }
        .preferredColorScheme(JanusTheme.preferredColorScheme(for: store.library.manifest.settings.appearanceMode))
        .font(theme.uiSwiftUIFont)
        .controlSize(theme.uiControlSize)
    }
}
