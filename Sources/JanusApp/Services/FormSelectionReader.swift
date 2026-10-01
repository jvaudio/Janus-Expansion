import AppKit
import ApplicationServices
import JanusCore

/// Reads the selected text in the app a fill-in form was triggered from. The form is shown in
/// Janus, so the target app is in the background: its focused element is read through
/// Accessibility by process, without activating it.
enum FormSelectionReader {
    enum Outcome: Equatable {
        case text(String)
        /// No selection could be read; the message says why, for the form to show.
        case unavailable(String)
    }

    static func selectedText(in application: FocusedApplication?) -> Outcome {
        let appName = application?.processName ?? "the other app"
        guard AXIsProcessTrusted() else {
            return .unavailable("Janus needs Accessibility access to read your selection. Turn it on in Settings → Permissions.")
        }
        guard runningApplication(for: application) != nil else {
            return .unavailable("\(appName) isn’t running anymore, so there’s no selection to read.")
        }

        guard let element = focusedElement(in: application) else {
            return .unavailable("Select text in \(appName), then choose Fill from Selection again.")
        }

        var selectedValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selectedValue) == .success,
              let text = selectedValue as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return .unavailable("Select text in \(appName), then choose Fill from Selection again.")
        }
        return .text(text)
    }

    /// Where the caret sat in the target app when the form opened: right after the typed trigger.
    struct CaretSnapshot {
        fileprivate let element: AXUIElement
        fileprivate let range: CFRange
    }

    static func caretSnapshot(in application: FocusedApplication?) -> CaretSnapshot? {
        guard AXIsProcessTrusted(), let element = focusedElement(in: application) else { return nil }
        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
              let rangeValue,
              CFGetTypeID(rangeValue) == AXValueGetTypeID()
        else { return nil }
        var range = CFRange()
        guard AXValueGetValue(unsafeDowncast(rangeValue as AnyObject, to: AXValue.self), .cfRange, &range) else { return nil }
        return CaretSnapshot(element: element, range: range)
    }

    /// Puts the caret back after the typed trigger when the user moved it (for example to select
    /// text for Fill from Selection), so Janus can still replace the trigger. When the app doesn't
    /// allow it, insertion's own safety check cancels rather than deleting the wrong text.
    static func restoreCaret(_ snapshot: CaretSnapshot) {
        var current: CFTypeRef?
        if AXUIElementCopyAttributeValue(snapshot.element, kAXSelectedTextRangeAttribute as CFString, &current) == .success,
           let current, CFGetTypeID(current) == AXValueGetTypeID() {
            var range = CFRange()
            if AXValueGetValue(unsafeDowncast(current as AnyObject, to: AXValue.self), .cfRange, &range),
               range.location == snapshot.range.location, range.length == snapshot.range.length {
                return
            }
        }
        AXUIElementSetAttributeValue(snapshot.element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        var range = snapshot.range
        if let value = AXValueCreate(.cfRange, &range) {
            AXUIElementSetAttributeValue(snapshot.element, kAXSelectedTextRangeAttribute as CFString, value)
        }
    }

    private static func focusedElement(in application: FocusedApplication?) -> AXUIElement? {
        // Janus's own windows answer Accessibility on the main thread, which is busy here.
        guard let running = runningApplication(for: application),
              running.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else { return nil }
        let appElement = AXUIElementCreateApplication(running.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.5)
        var focusedValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focusedValue) == .success,
              let focusedValue,
              CFGetTypeID(focusedValue) == AXUIElementGetTypeID()
        else { return nil }
        return unsafeDowncast(focusedValue as AnyObject, to: AXUIElement.self)
    }

    private static func runningApplication(for application: FocusedApplication?) -> NSRunningApplication? {
        guard let application else { return nil }
        let applications = NSWorkspace.shared.runningApplications
        if let bundleIdentifier = application.bundleIdentifier,
           let match = applications.first(where: { $0.bundleIdentifier == bundleIdentifier }) {
            return match
        }
        return applications.first { $0.localizedName == application.processName }
    }
}
