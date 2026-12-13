import ApplicationServices
import IOKit.hid

struct ExpansionAccess: Equatable {
    let accessibility: Bool
    let inputMonitoring: Bool
    let postEvents: Bool

    var allowsExpansion: Bool { accessibility && inputMonitoring && postEvents }

    func guidance(monitoring: Bool, enabled: Bool) -> String {
        guard allowsExpansion else {
            return "Grant the missing permissions, then click Refresh Permissions. If macOS asks, or access is already on but still shows Required, quit and reopen Janus."
        }
        guard enabled else { return "All permissions granted. Turn on expansion to use your shortcuts." }
        guard monitoring else {
            return "All permissions granted. If the monitor stays stopped after Refresh Permissions, quit and reopen Janus."
        }
        return "All permissions granted and the expansion monitor is running."
    }

    // The trust bits can outlive a revocation in an already running process.
    // Require an actual, non-text system-wide AX read in addition to the preflights.
    static func current() -> Self {
        let trusted = AXIsProcessTrusted()
        let listening = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
        return checked(
            trusted: trusted, listening: listening, canListen: CGPreflightListenEventAccess(),
            canPost: CGPreflightPostEventAccess(),
            focusedApplicationAvailable: {
                var application: CFTypeRef?
                let result = AXUIElementCopyAttributeValue(
                    AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute as CFString, &application
                )
                return result == .success && application.map { CFGetTypeID($0) == AXUIElementGetTypeID() } == true
            }
        )
    }

    static func checked(trusted: Bool, listening: Bool, canListen: Bool, canPost: Bool,
                        focusedApplicationAvailable: () -> Bool) -> Self {
        Self(accessibility: trusted && focusedApplicationAvailable(),
             inputMonitoring: listening && canListen, postEvents: canPost)
    }
}

enum ExpansionMonitorState {
    case stopped, awaitingPermission, fallback, eventTap

    var isRunning: Bool { self == .fallback || self == .eventTap }

    /// Never resolve event characters until the source, generation and live grants agree.
    func admit(from source: Self, generation: UInt64, currentGeneration: UInt64,
               access: () -> ExpansionAccess, denied: (ExpansionAccess) -> Void) -> Bool {
        guard isRunning, self == source, generation == currentGeneration else { return false }
        let snapshot = access()
        guard snapshot.allowsExpansion else {
            denied(snapshot)
            return false
        }
        return true
    }

    var shouldRetryTap: Bool { self == .awaitingPermission || self == .fallback }

    var source: String {
        switch self {
        case .eventTap: "CGEvent tap"
        case .fallback: "NSEvent"
        default: "None"
        }
    }

    init(hasTap: Bool, hasFallback: Bool) {
        if hasTap { self = .eventTap }
        else if hasFallback { self = .fallback }
        else { self = .awaitingPermission }
    }

    /// Keep the request to monitor alive across a denial, but never retain a listener.
    /// Install and remove on the main actor so the two sources cannot deliver concurrently.
    @MainActor
    func reconciled(
        access: ExpansionAccess,
        installTap: () -> Bool,
        installFallback: () -> Bool,
        removeFallback: () -> Void,
        detach: () -> Void
    ) -> Self {
        guard self != .stopped else { return .stopped }
        guard access.allowsExpansion else {
            if isRunning { detach() }
            return .awaitingPermission
        }
        guard shouldRetryTap else { return self }
        if installTap() {
            if self == .fallback { removeFallback() }
            return .eventTap
        }
        return Self(hasTap: false, hasFallback: self == .fallback || installFallback())
    }
}
