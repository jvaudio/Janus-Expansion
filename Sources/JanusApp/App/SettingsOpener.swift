import AppKit
import Combine
import JanusCore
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

    /// "← Back to Janus": closes Settings and brings the main window forward.
    static func backToJanus() {
        controller?.window?.performClose(nil)
        showMainWindow()
    }

    static func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows
            .first { $0.canBecomeMain && $0.title == "Janus" }?
            .makeKeyAndOrderFront(nil)
    }
}

@MainActor
private final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let store: JanusStore
    private var onboarding: OnboardingCoordinator?
    private var updater: JanusUpdateController
    private var scaleObserver: AnyCancellable?
    private var appearanceObserver: AnyCancellable?

    init(store: JanusStore, onboarding: OnboardingCoordinator?, updater: JanusUpdateController) {
        self.store = store
        self.onboarding = onboarding
        self.updater = updater
        let scale = Self.textScale(of: store)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.preferredSize(scale: scale, screen: NSScreen.main)),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Janus Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isReleasedWhenClosed = false

        super.init(window: window)
        window.contentView = makeHostingView()
        applySizeLimits(scale: scale)
        window.center()
        window.delegate = self

        // The window's size follows the text scale, like the design's max 1060×820 × scale.
        scaleObserver = store.$library
            .map { CGFloat(UITextScale.normalized($0.manifest.settings.uiTextScale)) }
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] scale in
                MainActor.assumeIsolated {
                    self?.resize(toScale: scale)
                }
            }

        // Set the window's appearance directly: SwiftUI's preferredColorScheme(nil) doesn't
        // return a hosted window to the system appearance once it has forced light or dark.
        appearanceObserver = store.$library
            .map(\.manifest.settings.appearanceMode)
            .removeDuplicates()
            .sink { [weak window] mode in
                MainActor.assumeIsolated {
                    window?.appearance = Self.appearance(for: mode)
                }
            }
    }

    private static func appearance(for mode: AppearanceMode) -> NSAppearance? {
        switch mode {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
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
        window?.contentView = makeHostingView()
    }

    func windowWillClose(_ notification: Notification) {
        // An import sheet opened from Settings closes with the window.
        if ImportSheetRouter.shared.isHostedInSettings {
            ImportSheetRouter.shared.isHostedInSettings = false
            store.isImportSheetPresented = false
        }
    }

    private func makeHostingView() -> NSHostingView<SettingsWindowRoot> {
        let hostingView = NSHostingView(
            rootView: SettingsWindowRoot(store: store, onboarding: onboarding, updater: updater)
        )
        // The controller owns the window size; SwiftUI fills whatever it is given.
        hostingView.sizingOptions = []
        return hostingView
    }

    private static func textScale(of store: JanusStore) -> CGFloat {
        CGFloat(UITextScale.normalized(store.library.manifest.settings.uiTextScale))
    }

    /// The design's window: 1060×820 at the current text scale, kept on screen.
    private static func preferredSize(scale: CGFloat, screen: NSScreen?) -> NSSize {
        var size = NSSize(width: (1_060 * scale).rounded(), height: (820 * scale).rounded())
        if let visible = screen?.visibleFrame {
            size.width = min(size.width, visible.width - 40)
            size.height = min(size.height, visible.height - 40)
        }
        return size
    }

    private func applySizeLimits(scale: CGFloat) {
        guard let window else { return }
        let visible = window.screen?.visibleFrame.size ?? NSScreen.main?.visibleFrame.size
        var minimum = NSSize(width: (760 * scale).rounded(), height: (540 * scale).rounded())
        if let visible {
            minimum.width = min(minimum.width, visible.width - 40)
            minimum.height = min(minimum.height, visible.height - 40)
        }
        window.contentMinSize = minimum
        window.contentMaxSize = NSSize(width: (1_060 * scale).rounded(), height: (820 * scale).rounded())
    }

    private func resize(toScale scale: CGFloat) {
        guard let window else { return }
        applySizeLimits(scale: scale)
        let contentSize = Self.preferredSize(scale: scale, screen: window.screen)
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: contentSize))
        // Grow from the top-left corner, then nudge back on screen.
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        if let visible = window.screen?.visibleFrame {
            frame.origin.x = min(max(frame.origin.x, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(frame.origin.y, visible.minY), visible.maxY - frame.height)
        }
        window.setFrame(frame, display: true, animate: window.isVisible)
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
                    .onboardingTourOverlay(theme: theme, allowedTargets: [.settings])
                    .environmentObject(onboarding)
            } else {
                SettingsView()
            }
        }
        .environmentObject(store)
        .environmentObject(updater)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .font(theme.font(.m))
        .controlSize(theme.controlSize)
    }
}
