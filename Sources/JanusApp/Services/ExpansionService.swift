import AppKit
import ApplicationServices
import Carbon.HIToolbox
import JanusCore

@MainActor
final class ExpansionService: ObservableObject {
    @Published private(set) var isMonitoring = false
    @Published private(set) var isAccessibilityTrusted = false
    @Published private(set) var isInputMonitoringTrusted = false
    @Published private(set) var isPostEventTrusted = false
    @Published private(set) var lastExpansionStatus = "Expansion monitor is idle"
    @Published private(set) var observedKeyCount = 0
    @Published private(set) var lastObservedInput = "None"
    @Published private(set) var monitorSource = "None"

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var eventMonitor: Any?
    private var permissionRefreshTask: Task<Void, Never>?
    private var buffer = ""
    private var isExpanding = false
    private var libraryProvider: (() -> JanusLibrary)?
    private var cachedMatcher: CompiledSnippetMatcher?
    private var cachedMatcherSignature: Int?
    private let maxBufferLength = 128

    deinit {
        permissionRefreshTask?.cancel()
    }

    func start(libraryProvider: @escaping () -> JanusLibrary) {
        self.libraryProvider = libraryProvider
        refreshPermissionStatus(prompt: false)

        guard eventTap == nil, eventMonitor == nil else {
            isMonitoring = true
            return
        }

        startEventTap()

        if eventTap == nil {
            eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                Task { @MainActor in
                    self?.handle(event, source: "NSEvent")
                }
            }
            monitorSource = eventMonitor == nil ? "None" : "NSEvent"
        }

        isMonitoring = eventTap != nil || eventMonitor != nil
        startPermissionRefreshTask()
        lastExpansionStatus = isMonitoring
            ? monitorRunningStatus
            : "Expansion monitor could not start"
    }

    func stop() {
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        if let eventTap {
            CFMachPortInvalidate(eventTap)
        }
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
        }
        runLoopSource = nil
        eventTap = nil
        eventMonitor = nil
        permissionRefreshTask?.cancel()
        permissionRefreshTask = nil
        isMonitoring = false
        monitorSource = "None"
        buffer = ""
        lastExpansionStatus = "Expansion monitor stopped"
    }

    func refreshPermissionStatus(prompt: Bool) {
        let options = prompt
            ? ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            : nil
        isAccessibilityTrusted = AXIsProcessTrustedWithOptions(options)
        isInputMonitoringTrusted = CGPreflightListenEventAccess()
        isPostEventTrusted = CGPreflightPostEventAccess()

        if prompt {
            if !isInputMonitoringTrusted {
                isInputMonitoringTrusted = CGRequestListenEventAccess()
            }
            if !isPostEventTrusted {
                isPostEventTrusted = CGRequestPostEventAccess()
            }
        }

        if !isInputMonitoringTrusted {
            lastExpansionStatus = "Input Monitoring permission required"
        } else if !isPostEventTrusted {
            lastExpansionStatus = "Post Event permission required"
        } else if isMonitoring {
            lastExpansionStatus = monitorRunningStatus
        }
    }

    func reconfigure() {
        buffer = ""
        cachedMatcher = nil
        cachedMatcherSignature = nil
    }

    func runManualExpansionTest(library: JanusLibrary, triggerText: String = ":gm") {
        refreshPermissionStatus(prompt: false)
        let matcher = matcher(for: library)

        guard let match = matcher.match(buffer: triggerText, focusedApplication: FocusedApplication.current()) else {
            lastExpansionStatus = "Manual test did not match \(triggerText)"
            return
        }

        lastExpansionStatus = "Manual test matched \(match.matchedText); posting expansion"
        expand(match, focusedApplication: FocusedApplication.current(), shouldDeleteTypedTrigger: false)
    }

    private func startEventTap() {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let userInfo = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: expansionEventTapCallback,
            userInfo: userInfo
        ) else {
            monitorSource = "NSEvent fallback"
            return
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            monitorSource = "NSEvent fallback"
            return
        }

        eventTap = tap
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        monitorSource = "CGEvent tap"
    }

    fileprivate func enableEventTap() {
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: true)
            lastExpansionStatus = "Expansion event tap re-enabled"
        }
    }

    fileprivate func handleTapInput(_ input: KeyboardInput) {
        handle(input, source: "CGEvent tap")
    }

    private func handle(_ event: NSEvent, source: String) {
        handle(KeyboardInput(
            keyCode: event.keyCode,
            modifierFlagsRawValue: event.modifierFlags.rawValue,
            characters: event.characters
        ), source: source)
    }

    private func handle(_ input: KeyboardInput, source: String) {
        guard !isExpanding else { return }

        guard let library = libraryProvider?(), library.manifest.settings.expansionEnabled else {
            buffer = ""
            return
        }

        guard shouldTrack(input), let characters = input.characters, !characters.isEmpty else {
            resetBufferIfNeeded(for: input)
            return
        }

        buffer.append(characters)
        if buffer.count > maxBufferLength {
            buffer = String(buffer.suffix(maxBufferLength))
        }
        observedKeyCount += 1
        lastObservedInput = redactedInputDescription(characters)
        lastExpansionStatus = "Observed input via \(source)"

        let focusedApplication = FocusedApplication.current()
        let matcher = matcher(for: library)

        guard let match = matcher.match(buffer: buffer, focusedApplication: focusedApplication) else {
            return
        }

        lastExpansionStatus = "Matched \(match.matchedText); expanding \(match.snippet.title)"
        expand(match, focusedApplication: focusedApplication, shouldDeleteTypedTrigger: true)
    }

    private func shouldTrack(_ input: KeyboardInput) -> Bool {
        let flags = NSEvent.ModifierFlags(rawValue: input.modifierFlagsRawValue).intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) || flags.contains(.control) || flags.contains(.option) {
            return false
        }

        switch Int(input.keyCode) {
        case kVK_Delete, kVK_ForwardDelete:
            if !buffer.isEmpty {
                buffer.removeLast()
            }
            return false
        case kVK_Escape, kVK_Return, kVK_Tab, kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow:
            buffer = ""
            return false
        default:
            return true
        }
    }

    private func resetBufferIfNeeded(for input: KeyboardInput) {
        switch Int(input.keyCode) {
        case kVK_Escape, kVK_Return, kVK_Tab, kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow:
            buffer = ""
        default:
            break
        }
    }

    private func expand(_ match: MatchResult, focusedApplication: FocusedApplication?, shouldDeleteTypedTrigger: Bool) {
        guard match.snippet.insertionMode != .action else {
            lastExpansionStatus = "Action snippets require explicit execution support"
            buffer = ""
            return
        }

        isExpanding = true
        let insertion = match.insertion
        let pasteboard = NSPasteboard.general
        let savedPasteboard = PasteboardSnapshot(pasteboard: pasteboard)

        if shouldDeleteTypedTrigger {
            deleteTypedTrigger(characterCount: match.matchedText.count)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) {
            pasteboard.clearContents()
            pasteboard.setString(insertion.text, forType: .string)
            self.postPasteShortcut()

            let moveLeftCount = max(0, insertion.text.count - (insertion.cursorOffset ?? insertion.text.count))
            if moveLeftCount > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    self.postLeftArrows(count: moveLeftCount)
                }
            }

            let restoreDelay = self.pasteboardRestoreDelay(for: focusedApplication)
            DispatchQueue.main.asyncAfter(deadline: .now() + restoreDelay) {
                savedPasteboard.restore(to: pasteboard)
                self.buffer = ""
                self.isExpanding = false
                self.lastExpansionStatus = "Expanded \(match.matchedText) → \(match.snippet.title)"
            }
        }
    }

    private func pasteboardRestoreDelay(for application: FocusedApplication?) -> TimeInterval {
        guard let application else {
            return 0.75
        }

        let bundleIdentifier = application.bundleIdentifier?.lowercased() ?? ""
        let processName = application.processName.lowercased()
        let asyncPasteApps = [
            "md.obsidian",
            "obsidian",
            "electron",
            "chromium",
            "chrome"
        ]

        if asyncPasteApps.contains(where: { bundleIdentifier.contains($0) || processName.contains($0) }) {
            return 1.5
        }

        return 0.75
    }

    private func deleteTypedTrigger(characterCount: Int) {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        for _ in 0..<characterCount {
            postKey(keyCode: CGKeyCode(kVK_Delete), source: source)
        }
    }

    private func postPasteShortcut() {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let keyCode = CGKeyCode(kVK_ANSI_V)
        let flags: CGEventFlags = .maskCommand
        let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        down?.flags = flags
        up?.flags = flags
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    private func postLeftArrows(count: Int) {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        for _ in 0..<count {
            postKey(keyCode: CGKeyCode(kVK_LeftArrow), source: source)
        }
    }

    private func postKey(keyCode: CGKeyCode, source: CGEventSource) {
        let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    private func matcher(for library: JanusLibrary) -> CompiledSnippetMatcher {
        let signature = matcherSignature(for: library)
        if let cachedMatcher, cachedMatcherSignature == signature {
            return cachedMatcher
        }

        let matcher = CompiledSnippetMatcher(
            snippets: library.snippets,
            defaultPrefix: library.manifest.settings.defaultPrefix
        )
        cachedMatcher = matcher
        cachedMatcherSignature = signature
        return matcher
    }

    private func matcherSignature(for library: JanusLibrary) -> Int {
        var hasher = Hasher()
        hasher.combine(library.manifest.settings.defaultPrefix)
        hasher.combine(library.manifest.settings.expansionEnabled)
        for snippet in library.snippets {
            hasher.combine(snippet.id)
            hasher.combine(snippet.updatedAt)
            hasher.combine(snippet.trust)
            hasher.combine(snippet.markdown)
            hasher.combine(snippet.triggers)
            hasher.combine(snippet.appScopes)
        }
        return hasher.finalize()
    }

    private func startPermissionRefreshTask() {
        permissionRefreshTask?.cancel()
        guard isMonitoring else { return }
        permissionRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                await MainActor.run {
                    self?.refreshPermissionStatus(prompt: false)
                }
            }
        }
    }

    private func redactedInputDescription(_ input: String) -> String {
        input.isEmpty ? "None" : "Redacted"
    }

    private var monitorRunningStatus: String {
        if isAccessibilityTrusted && isInputMonitoringTrusted {
            if isPostEventTrusted {
                return "Expansion monitor is running"
            }
            return "Expansion monitor is running; Post Event permission may still be required"
        }

        if !isInputMonitoringTrusted {
            return "Expansion monitor is running; Input Monitoring permission may still be required"
        }

        if !isAccessibilityTrusted {
            return "Expansion monitor is running; Accessibility permission may still be required"
        }

        return "Expansion monitor is running"
    }
}

private let expansionEventTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else {
        return Unmanaged.passUnretained(event)
    }

    let service = Unmanaged<ExpansionService>.fromOpaque(userInfo).takeUnretainedValue()

    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        Task { @MainActor in
            service.enableEventTap()
        }
        return Unmanaged.passUnretained(event)
    }

    guard type == .keyDown else {
        return Unmanaged.passUnretained(event)
    }

    let nsEvent = NSEvent(cgEvent: event)
    let input = KeyboardInput(
        keyCode: UInt16(event.getIntegerValueField(.keyboardEventKeycode)),
        modifierFlagsRawValue: UInt(event.flags.rawValue),
        characters: nsEvent?.characters
    )

    Task { @MainActor in
        service.handleTapInput(input)
    }

    return Unmanaged.passUnretained(event)
}

private struct KeyboardInput: Sendable {
    var keyCode: UInt16
    var modifierFlagsRawValue: UInt
    var characters: String?
}

private struct PasteboardSnapshot {
    private let items: [[NSPasteboard.PasteboardType: Data]]

    init(pasteboard: NSPasteboard) {
        self.items = pasteboard.pasteboardItems?.map { item in
            var values: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    values[type] = data
                }
            }
            return values
        } ?? []
    }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()

        let restoredItems = items.map { values in
            let item = NSPasteboardItem()
            for (type, data) in values {
                item.setData(data, forType: type)
            }
            return item
        }

        if !restoredItems.isEmpty {
            pasteboard.writeObjects(restoredItems)
        }
    }
}

private extension FocusedApplication {
    static func current() -> FocusedApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return FocusedApplication(
            bundleIdentifier: app.bundleIdentifier,
            processName: app.localizedName ?? app.executableURL?.lastPathComponent ?? "Unknown",
            windowTitle: nil
        )
    }
}
