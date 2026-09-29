import AppKit
import SwiftUI

/// Makes the window translucent with a full-size content view, and places the real traffic
/// lights where the design draws them: inside the sidebar's top row, or in the toolbar row
/// when the sidebar is hidden.
struct WindowChromeConfigurator: NSViewRepresentable {
    /// Center of the close button, measured in points from the window's top-left corner.
    var trafficLightCenter: CGPoint?

    func makeNSView(context: Context) -> ChromeView {
        let view = ChromeView(frame: .zero)
        view.trafficLightCenter = trafficLightCenter
        return view
    }

    func updateNSView(_ view: ChromeView, context: Context) {
        view.trafficLightCenter = trafficLightCenter
        view.applyChrome()
    }

    final class ChromeView: NSView {
        var trafficLightCenter: CGPoint?
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }

            let names: [Notification.Name] = [
                NSWindow.didResizeNotification,
                NSWindow.didBecomeKeyNotification,
                NSWindow.didResignKeyNotification,
                NSWindow.didExitFullScreenNotification,
                NSWindow.didEndLiveResizeNotification
            ]
            observers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.positionTrafficLights()
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                self?.applyChrome()
            }
        }

        func applyChrome() {
            guard let window else { return }
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            window.isMovableByWindowBackground = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.titlebarSeparatorStyle = .none
            positionTrafficLights()
        }

        func positionTrafficLights() {
            guard let window,
                  let center = trafficLightCenter,
                  !window.styleMask.contains(.fullScreen),
                  let close = window.standardWindowButton(.closeButton),
                  let miniaturize = window.standardWindowButton(.miniaturizeButton),
                  let zoom = window.standardWindowButton(.zoomButton),
                  let container = close.superview
            else {
                return
            }

            let pitch: CGFloat = 20
            let windowPoint = NSPoint(x: center.x, y: window.frame.height - center.y)
            let local = container.convert(windowPoint, from: nil)
            for (index, button) in [close, miniaturize, zoom].enumerated() {
                let origin = NSPoint(
                    x: (local.x - button.frame.width / 2 + CGFloat(index) * pitch).rounded(),
                    y: (local.y - button.frame.height / 2).rounded()
                )
                if button.frame.origin != origin {
                    button.setFrameOrigin(origin)
                }
            }
        }
    }
}

// MARK: - Escape key

extension View {
    /// Runs `action` when Escape is pressed in this view's window while `isActive` is true.
    func onEscapeKey(isActive: Bool, perform action: @escaping () -> Void) -> some View {
        background {
            EscapeKeyMonitor(isActive: isActive, action: action)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        }
    }
}

private struct EscapeKeyMonitor: NSViewRepresentable {
    var isActive: Bool
    var action: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.update(isActive: isActive, action: action)
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    @MainActor
    final class Coordinator {
        weak var view: NSView?
        private var monitor: Any?
        private var action: (() -> Void)?

        func update(isActive: Bool, action: @escaping () -> Void) {
            self.action = action
            if isActive {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard event.keyCode == 53,
                          let self,
                          let window = self.view?.window,
                          event.window === window
                    else {
                        return event
                    }
                    self.action?()
                    return nil
                }
            } else {
                remove()
            }
        }

        func remove() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
            monitor = nil
        }
    }
}
