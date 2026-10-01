import AppKit
import Carbon.HIToolbox

/// System-wide shortcuts through Carbon hot keys, which need no Accessibility permission.
/// Used for ⌥⇧C (Save Selection as Snippet), ⌥⇧R (Rewrite Selection), ⌥⌘Z (Undo Last
/// Expansion), and ⌃1…⌃9 (insert pinned snippets).
@MainActor
final class GlobalHotKeyService: ObservableObject {
    static let shared = GlobalHotKeyService()

    /// Names whose registration failed because another app owns the shortcut; Settings shows
    /// these as unavailable.
    @Published private(set) var unavailable: Set<String> = []

    struct Shortcut: Hashable {
        var keyCode: UInt32
        var modifiers: UInt32

        static func option(shift: Bool = false, command: Bool = false, _ keyCode: Int) -> Shortcut {
            var modifiers = UInt32(optionKey)
            if shift { modifiers |= UInt32(shiftKey) }
            if command { modifiers |= UInt32(cmdKey) }
            return Shortcut(keyCode: UInt32(keyCode), modifiers: modifiers)
        }

        static func control(_ keyCode: Int) -> Shortcut {
            Shortcut(keyCode: UInt32(keyCode), modifiers: UInt32(controlKey))
        }
    }

    private struct Registration {
        var reference: EventHotKeyRef
        var action: @MainActor () -> Void
    }

    private var registrations: [UInt32: Registration] = [:]
    private var identifiers: [String: UInt32] = [:]
    private var nextIdentifier: UInt32 = 1
    private var handler: EventHandlerRef?

    private init() {}

    /// Registers `shortcut` under `name`, replacing any earlier registration with that name.
    /// Returns false when another app already owns the shortcut.
    @discardableResult
    func register(_ name: String, shortcut: Shortcut, action: @escaping @MainActor () -> Void) -> Bool {
        installHandlerIfNeeded()
        unregister(name)

        let identifier = nextIdentifier
        nextIdentifier += 1
        var reference: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4A4E_5553), id: identifier) // 'JNUS'
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &reference
        )
        guard status == noErr, let reference else {
            unavailable.insert(name)
            return false
        }
        registrations[identifier] = Registration(reference: reference, action: action)
        identifiers[name] = identifier
        return true
    }

    func unregister(_ name: String) {
        if unavailable.contains(name) {
            unavailable.remove(name)
        }
        guard let identifier = identifiers.removeValue(forKey: name),
              let registration = registrations.removeValue(forKey: identifier)
        else { return }
        UnregisterEventHotKey(registration.reference)
    }

    /// Removes every registration whose name starts with `prefix`, for example "pinned.".
    func unregisterAll(prefix: String) {
        for name in Set(identifiers.keys).union(unavailable) where name.hasPrefix(prefix) {
            unregister(name)
        }
    }

    fileprivate func fire(_ identifier: UInt32) {
        registrations[identifier]?.action()
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ -> OSStatus in
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return status }
                let identifier = hotKeyID.id
                Task { @MainActor in
                    GlobalHotKeyService.shared.fire(identifier)
                }
                return noErr
            },
            1,
            &eventType,
            nil,
            &handler
        )
    }
}
