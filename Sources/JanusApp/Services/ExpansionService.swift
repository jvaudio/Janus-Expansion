import AppKit
import ApplicationServices
import Carbon.HIToolbox
import IOKit.hid
import JanusCore
import os

private extension NSPasteboard.PasteboardType {
    static let markdown = NSPasteboard.PasteboardType("net.daringfireball.markdown")
    static let janusPasteboardOwner = NSPasteboard.PasteboardType("com.janusapp.pasteboard-owner")
}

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
    @Published private(set) var pasteboardAccessDescription = "Unavailable on this macOS version"
    @Published private(set) var diagnosticEvents: [ExpansionDiagnosticEvent] = []
    @Published private(set) var actionExecutionLogs: [ActionExecutionLog] = []
    @Published private(set) var pendingFormRequest: PendingExpansionForm?
    /// The most recent typed-trigger expansion, for Undo Last Expansion (C7).
    @Published private(set) var lastExpansion: LastExpansionRecord?
    /// True when the last expansion's inserted text was just verified around the caret.
    @Published private(set) var lastExpansionVerified = false
    /// Why the last undo didn't delete anything, if it didn't.
    @Published private(set) var undoRefusal: String?
    /// Compatibility test progress and results, keyed by lowercased bundle identifier.
    @Published private(set) var compatibilityTests: [String: CompatibilityTestPhase] = [:]
    /// Recorded insertion failures and successes per app, persisted on this Mac.
    let telemetry = InsertionTelemetryStore()

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var eventMonitor: Any?
    private var workspaceActivationObserver: NSObjectProtocol?
    private var appActivationObserver: NSObjectProtocol?
    /// Apps already asked to build their accessibility tree; see `enableAccessibleTextIfNeeded()`.
    /// Keyed by process identifier and launch date, so a reused PID counts as a new process.
    private var manualAccessibilityProcessIdentifiers: Set<String> = []
    /// When asking a process last failed, so failures are retried at most every 10 seconds.
    private var manualAccessibilityLastFailure: [String: Date] = [:]
    /// Permissions already requested since launch. A second Grant click always opens System Settings,
    /// because macOS shows each request prompt at most once per app identity.
    private var permissionsRequestedThisLaunch: Set<MacPermission> = []
    private var permissionRefreshTask: Task<Void, Never>?
    private var buffer = ""
    private var bufferApplicationKey: String?
    private var lastBufferedInputAt: Date?
    private var lastGlobalAppRuleDenialKey: String?
    private var isExpanding = false
    private var inputGeneration: UInt64 = 0
    private var libraryProvider: (() -> JanusLibrary)?
    private var cachedMatcher: CompiledSnippetMatcher?
    private var matcherBuiltAt: Date?
    private var matcherHasTimedCollections = false
    private var cachedNeedsWindowTitle: Bool?
    private var blockedTriggerIndex: [String: [Snippet]] = [:]
    private var blockedTriggerLengths: [Int] = []
    private var diagnostics = ExpansionDiagnosticBuffer(capacity: 120)
    /// The focused element the last expansion went into; undo requires the same element.
    private var lastExpansionElement: AXUIElement?
    private var actionLogs = ActionExecutionLogBuffer(capacity: 80)
    private let performanceSignposter = OSSignposter(
        subsystem: "com.janusapp.Janus",
        category: "Expansion"
    )
    var onPendingFormRequestChanged: (() -> Void)?
    var onUsageEvent: ((SnippetUsageEvent) -> Void)?
    /// Called before a match expands. Returning true means the trigger belongs to a choice group:
    /// the typed trigger is removed and the handler presents the picker instead of expanding.
    var onChoiceGroupMatch: ((MatchResult, FocusedApplication?) -> Bool)?
    /// `profile.<key>` values for the profile suggested in the focused app, so `{{profile.x}}`
    /// renders in snippets that open no fill-in form.
    var profileVariablesProvider: ((FocusedApplication?) -> [String: String])?
    private let maxBufferLength = 128
    /// The pause between removing a trigger and pasting, for apps without a profile.
    nonisolated static let defaultPasteSettleMilliseconds = 35

    deinit {
        permissionRefreshTask?.cancel()
    }

    func start(libraryProvider: @escaping () -> JanusLibrary) {
        self.libraryProvider = libraryProvider
        refreshPermissionStatus(prompt: false)

        if appActivationObserver == nil {
            // Pick up permissions granted in System Settings as soon as the user comes back.
            appActivationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    // Always re-check, so revocations show up too. Nothing here prompts.
                    self?.refreshPermissionStatus(prompt: false)
                }
            }
        }

        if workspaceActivationObserver == nil {
            workspaceActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.resetInputTracking()
                    self?.enableAccessibleTextIfNeeded()
                }
            }
        }

        guard eventTap == nil, eventMonitor == nil else {
            isMonitoring = true
            return
        }

        startEventTap()

        if eventTap == nil {
            eventMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
            ) { [weak self] event in
                if event.type == .keyDown, isSyntheticJanusEvent(event.cgEvent) {
                    return
                }
                Task { @MainActor in
                    if event.type == .keyDown {
                        self?.handle(event, source: "NSEvent")
                    } else {
                        self?.resetInputTracking()
                    }
                }
            }
            monitorSource = eventMonitor == nil ? "None" : "NSEvent"
        }

        isMonitoring = eventTap != nil || eventMonitor != nil
        startPermissionRefreshTask()
        lastExpansionStatus = isMonitoring
            ? monitorRunningStatus
            : "Expansion monitor could not start"
        emit(
            kind: isMonitoring ? .monitorStarted : .monitorFailed,
            severity: isMonitoring ? .info : .error,
            message: lastExpansionStatus
        )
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
        if let workspaceActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceActivationObserver)
        }
        if let appActivationObserver {
            NotificationCenter.default.removeObserver(appActivationObserver)
        }
        runLoopSource = nil
        eventTap = nil
        eventMonitor = nil
        workspaceActivationObserver = nil
        appActivationObserver = nil
        permissionRefreshTask?.cancel()
        permissionRefreshTask = nil
        isMonitoring = false
        monitorSource = "None"
        resetInputTracking()
        lastExpansionStatus = "Expansion monitor stopped"
        emit(kind: .monitorFailed, severity: .warning, message: lastExpansionStatus)
    }

    func refreshPermissionStatus(prompt: Bool) {
        if prompt {
            refreshPermissionStatus(prompt: false)
            // One at a time: each request may open its own System Settings pane.
            if let missing = MacPermission.allCases.first(where: { !isTrusted($0) }) {
                requestPermission(missing)
                return
            }
        }

        isAccessibilityTrusted = AXIsProcessTrusted()
        isInputMonitoringTrusted = CGPreflightListenEventAccess()
        isPostEventTrusted = CGPreflightPostEventAccess()
        pasteboardAccessDescription = PasteboardPrivacy.accessDescription(for: .general)

        // Retried on every refresh: macOS sometimes allows the tap only a while after the grant.
        if isInputMonitoringTrusted {
            upgradeToEventTapIfPossible()
        }

        if !isInputMonitoringTrusted {
            lastExpansionStatus = "Input Monitoring permission required"
        } else if !isPostEventTrusted {
            lastExpansionStatus = "Post Event permission required"
        } else if isMonitoring {
            lastExpansionStatus = monitorRunningStatus
        }
        emit(kind: .permissionChanged, severity: permissionSeverity, message: permissionSummary)
    }

    /// Asks macOS for one permission, then opens its System Settings pane whenever the system
    /// prompt can't appear: the request was already answered (the app is listed but switched off),
    /// it was already tried since launch, or the permission is Accessibility, whose prompt only
    /// points at Settings anyway (and on macOS 27.3 and later never appears at all). Without this, Grant does nothing once macOS has an answer on file.
    func requestPermission(_ permission: MacPermission) {
        refreshPermissionStatus(prompt: false)
        guard !isTrusted(permission) else { return }

        let triedThisLaunch = !permissionsRequestedThisLaunch.insert(permission).inserted
        let promptCanAppear: Bool
        switch permission {
        case .accessibility:
            // The literal value of kAXTrustedCheckOptionPrompt; the C global isn't concurrency-safe in Swift 6.
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            promptCanAppear = false
        case .inputMonitoring:
            promptCanAppear = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeUnknown
            _ = CGRequestListenEventAccess()
        case .postEvent:
            promptCanAppear = IOHIDCheckAccess(kIOHIDRequestTypePostEvent) == kIOHIDAccessTypeUnknown
            _ = CGRequestPostEventAccess()
        }

        if triedThisLaunch || !promptCanAppear {
            openSystemSettings(for: permission)
        }

        refreshPermissionStatus(prompt: false)
        emit(
            kind: .permissionChanged,
            severity: permissionSeverity,
            message: "Requested \(permission.title) permission\(triedThisLaunch || !promptCanAppear ? " and opened System Settings" : "")."
        )
    }

    func isTrusted(_ permission: MacPermission) -> Bool {
        switch permission {
        case .inputMonitoring: isInputMonitoringTrusted
        case .accessibility: isAccessibilityTrusted
        case .postEvent: isPostEventTrusted
        }
    }

    func openSystemSettings(for permission: MacPermission) {
        for value in permission.settingsURLs {
            guard let url = URL(string: value), NSWorkspace.shared.open(url) else { continue }
            return
        }
    }

    /// Input Monitoring granted after launch: replace the NSEvent fallback with the event tap
    /// so expansion works without a relaunch, when macOS allows creating the tap right away.
    private func upgradeToEventTapIfPossible() {
        guard isMonitoring, eventTap == nil else { return }
        let previousSource = monitorSource
        startEventTap()
        guard eventTap != nil else {
            monitorSource = previousSource
            return
        }
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
        lastExpansionStatus = monitorRunningStatus
        emit(kind: .monitorStarted, message: "Input Monitoring granted; switched to the event tap")
    }

    func reconfigure() {
        resetInputTracking()
        cachedMatcher = nil
        matcherBuiltAt = nil
        cachedNeedsWindowTitle = nil
        blockedTriggerIndex = [:]
        blockedTriggerLengths = []
    }

    func clearDiagnostics() {
        diagnostics.clear()
        diagnosticEvents = []
        actionLogs.clear()
        actionExecutionLogs = []
    }

    func healthSnapshot(library: JanusLibrary) -> ExpansionHealthSnapshot {
        let report = ConflictDetector.report(for: library)
        let activeTriggerCount = library.snippets
            .filter { $0.trust == .trusted }
            .flatMap(\.triggers)
            .count
        let reviewRequiredCount = library.snippets
            .filter { $0.trust == .packageReviewRequired }
            .count

        return ExpansionHealthSnapshot(
            isMonitoring: isMonitoring,
            monitorSource: monitorSource,
            accessibilityTrusted: isAccessibilityTrusted,
            inputMonitoringTrusted: isInputMonitoringTrusted,
            postEventTrusted: isPostEventTrusted,
            lastStatus: lastExpansionStatus,
            activeTriggerCount: activeTriggerCount,
            conflictCount: report.issueCount,
            reviewRequiredCount: reviewRequiredCount,
            recentEvents: diagnosticEvents,
            recentActionLogs: actionExecutionLogs
        )
    }

    func runManualExpansionTest(library: JanusLibrary, triggerText: String = ":gm") {
        refreshPermissionStatus(prompt: false)
        let focusedApplication = FocusedApplication.current()
        guard allowsGlobalExpansion(in: library, focusedApplication: focusedApplication) else { return }
        let matcher = matcher(for: library)
        // After-delimiter triggers complete with a space, like typing one would.
        let matched = matcher.match(buffer: triggerText, focusedApplication: focusedApplication)
            ?? matcher.match(buffer: triggerText + " ", focusedApplication: focusedApplication)

        guard let match = matched else {
            lastExpansionStatus = "Manual test did not match \(triggerText)"
            emit(kind: .matcherMiss, severity: .warning, message: lastExpansionStatus, trigger: triggerText, focusedApplication: focusedApplication)
            return
        }

        lastExpansionStatus = "Manual test matched \(match.matchedText); posting expansion"
        emitMatch(match, focusedApplication: focusedApplication, message: lastExpansionStatus)
        expand(
            match,
            focusedApplication: focusedApplication,
            shouldDeleteTypedTrigger: false,
            prefersRichPaste: library.manifest.settings.richPasteEnabled
        )
    }

    func insertSnippet(
        _ snippet: Snippet,
        prefersRichPaste: Bool,
        focusedApplication: FocusedApplication? = nil
    ) {
        if let focusedApplication {
            focusedApplication.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self.performInsertSnippet(
                    snippet,
                    prefersRichPaste: prefersRichPaste,
                    focusedApplication: focusedApplication
                )
            }
            return
        }

        performInsertSnippet(
            snippet,
            prefersRichPaste: prefersRichPaste,
            focusedApplication: FocusedApplication.current()
        )
    }

    private func performInsertSnippet(
        _ snippet: Snippet,
        prefersRichPaste: Bool,
        focusedApplication: FocusedApplication?
    ) {
        let trigger = snippet.triggers.first ?? SnippetTrigger(kind: .exact, value: snippet.title)
        let pasteboard = NSPasteboard.general
        let library = libraryProvider?()
        if let library {
            guard allowsGlobalExpansion(in: library, focusedApplication: focusedApplication) else { return }
        }
        let rendered = ExpansionRenderer.render(
            snippet: snippet,
            context: ExpansionContext(
                focusedApplication: focusedApplication,
                clipboardText: clipboardTextIfRequired(
                    by: snippet,
                    library: library,
                    pasteboard: pasteboard
                ),
                userVariables: profileVariablesProvider?(focusedApplication) ?? [:],
                pasteMode: prefersRichPaste && snippet.insertionMode == .richText ? .richText : .plainText,
                trustState: snippet.trust,
                packageProvenance: snippet.packageProvenance
            ),
            library: library,
            defaultPrefix: library?.manifest.settings.defaultPrefix ?? ":"
        )
        let match = MatchResult(
            snippet: snippet,
            trigger: trigger,
            matchedText: "Quick Insert",
            insertion: rendered.normalizedInsertion
        )
        lastExpansionStatus = "Quick insert selected \(snippet.title)"
        expand(match, focusedApplication: focusedApplication, shouldDeleteTypedTrigger: false, prefersRichPaste: prefersRichPaste)
    }

    func captureSelectedText(
        from focusedApplication: FocusedApplication? = nil,
        completion: @escaping (String?, FocusedApplication?, String?) -> Void
    ) {
        if let focusedApplication {
            focusedApplication.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self.performSelectionCapture(from: focusedApplication, completion: completion)
            }
            return
        }

        performSelectionCapture(from: FocusedApplication.current(), completion: completion)
    }

    private func performSelectionCapture(
        from focusedApplication: FocusedApplication?,
        completion: @escaping (String?, FocusedApplication?, String?) -> Void
    ) {
        let captured = FocusedTextState.selectedText()
        let message = captured == nil ? "No accessible selected text was found." : "Selected text captured for preview."
        lastExpansionStatus = message
        emit(
            kind: captured == nil ? .actionDenied : .pasteCompleted,
            severity: captured == nil ? .warning : .info,
            message: message,
            focusedApplication: focusedApplication
        )
        completion(captured, focusedApplication, message)
    }

    func replaceSelection(with text: String, focusedApplication: FocusedApplication?) {
        guard !text.isEmpty else {
            lastExpansionStatus = "No transformed text available."
            emit(kind: .actionDenied, severity: .warning, message: lastExpansionStatus, focusedApplication: focusedApplication)
            return
        }

        isExpanding = true
        if let bundleIdentifier = focusedApplication?.bundleIdentifier {
            NSWorkspace.shared.runningApplications
                .first { $0.bundleIdentifier == bundleIdentifier }?
                .activate(options: [])
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            let pasteboard = NSPasteboard.general
            let savedPasteboard = PasteboardSnapshot.capture(from: pasteboard)
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            let pasteboardOwner = UUID().uuidString
            pasteboard.setString(pasteboardOwner, forType: .janusPasteboardOwner)
            self.lastExpansionStatus = "Replacing selected text with transform output"
            self.emit(kind: .pasteStarted, message: self.lastExpansionStatus, focusedApplication: focusedApplication)
            self.postPasteShortcut()

            DispatchQueue.main.asyncAfter(deadline: .now() + self.pasteboardRestoreDelay(for: focusedApplication)) {
                savedPasteboard?.restore(to: pasteboard, ifOwnedBy: pasteboardOwner)
                self.isExpanding = false
                self.lastExpansionStatus = "Selection transform applied"
                self.emit(kind: .pasteboardRestored, message: "Pasteboard restored after selection transform.", focusedApplication: focusedApplication)
                self.emit(kind: .pasteCompleted, message: self.lastExpansionStatus, focusedApplication: focusedApplication)
            }
        }
    }

    func submitPendingForm(values: [String: String]) {
        guard let request = pendingFormRequest else { return }
        pendingFormRequest = nil
        onPendingFormRequestChanged?()

        if let bundleIdentifier = request.focusedApplication?.bundleIdentifier {
            NSWorkspace.shared.runningApplications
                .first { $0.bundleIdentifier == bundleIdentifier }?
                .activate(options: [])
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            self.expand(
                request.match,
                focusedApplication: request.focusedApplication,
                shouldDeleteTypedTrigger: request.shouldDeleteTypedTrigger,
                mockedValues: values,
                prefersRichPaste: request.prefersRichPaste
            )
        }
    }

    func cancelPendingForm() {
        guard let request = pendingFormRequest else { return }
        pendingFormRequest = nil
        buffer = ""
        lastExpansionStatus = "Canceled fill-in for \(request.match.snippet.title)"
        emit(
            kind: .actionDenied,
            severity: .info,
            message: lastExpansionStatus,
            snippetID: request.match.snippet.id,
            snippetTitle: request.match.snippet.title,
            trigger: request.match.matchedText,
            focusedApplication: request.focusedApplication
        )
        onPendingFormRequestChanged?()
    }

    // MARK: Undo Last Expansion (C7)

    /// Undoes the last expansion only when it is safe: undo is on in Settings, the target app is
    /// frontmost (Janus brings it back when undo comes from its own window), and the inserted
    /// text is verified around the caret in the same field. Then it deletes exactly that text
    /// and types the original trigger. Otherwise it never deletes anything.
    func undoLastExpansion(settings: InsertionSettings) {
        guard settings.undoLastExpansionEnabled else {
            refuseUndo("Undo last expansion is off in Settings → Insertion.")
            return
        }
        guard let record = lastExpansion, record.state == .inserted else {
            refuseUndo("There’s no expansion to undo.")
            return
        }
        guard let application = NSRunningApplication(processIdentifier: record.processIdentifier),
              !application.isTerminated
        else {
            refuseUndo("\(record.appName) is no longer open, so nothing was deleted.")
            return
        }

        let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if frontmost == record.processIdentifier {
            // ⌥⌘Z is usually still held; wait for the modifiers so they can't combine with the
            // keys undo posts.
            Task { @MainActor in
                await self.waitForModifierRelease()
                self.performUndo(record)
            }
        } else if frontmost == ProcessInfo.processInfo.processIdentifier {
            // Undo from Expansion Diagnostics or the menu bar: return to the app, then verify.
            application.activate(options: [])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                self.performUndo(record)
            }
        } else {
            refuseUndo("\(record.appName) isn’t frontmost anymore, so nothing was deleted.")
        }
    }

    private func performUndo(_ record: LastExpansionRecord) {
        guard lastExpansion?.id == record.id, !isExpanding else { return }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == record.processIdentifier,
              let field = FocusedTextState.current(),
              elementsMatch(field.element, lastExpansionElement),
              ExpansionUndoVerifier.canUndo(
                record,
                textBeforeCaret: field.textBeforeCaret,
                textAfterCaret: field.textAfterCaret,
                selectedLength: field.selectedLength
              ),
              let source = CGEventSource(stateID: .hidSystemState)
        else {
            lastExpansionVerified = false
            refuseUndo("Janus couldn’t verify the inserted text, so nothing was deleted. Copy the original instead.")
            return
        }

        isExpanding = true
        resetInputTracking()
        for _ in 0..<record.insertedAfterCaret.count {
            postKey(keyCode: CGKeyCode(kVK_ForwardDelete), source: source)
        }
        for _ in 0..<record.insertedBeforeCaret.count {
            postKey(keyCode: CGKeyCode(kVK_Delete), source: source)
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 50_000_000)
            _ = await self.typeText(record.typedText, perCharacterDelay: 0, targetProcessIdentifier: record.processIdentifier)
            var undone = record
            undone.state = .undone
            self.lastExpansion = undone
            self.lastExpansionVerified = false
            self.undoRefusal = nil
            self.resetInputTracking()
            self.isExpanding = false
            self.lastExpansionStatus = undone.undoneNote
            self.emit(
                kind: .actionCompleted,
                message: undone.undoneNote,
                snippetID: record.snippetID,
                snippetTitle: record.snippetTitle,
                trigger: record.trigger,
                focusedApplication: FocusedApplication(bundleIdentifier: record.bundleIdentifier, processName: record.appName)
            )
        }
    }

    private func waitForModifierRelease() async {
        let modifiers: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        for _ in 0..<50 {
            if CGEventSource.flagsState(.hidSystemState).intersection(modifiers).isEmpty {
                return
            }
            try? await Task.sleep(nanoseconds: 30_000_000)
        }
    }

    private func refuseUndo(_ message: String) {
        undoRefusal = message
        lastExpansionStatus = message
        emit(kind: .actionDenied, severity: .warning, message: message, trigger: lastExpansion?.trigger)
        NSSound.beep()
    }

    /// Re-checks, without activating the app, whether the last expansion's text still sits
    /// around the caret in the same field. Expansion Diagnostics enables Undo only when it does.
    func refreshLastExpansionVerification() {
        guard let record = lastExpansion,
              record.state == .inserted,
              !isExpanding,
              let application = NSRunningApplication(processIdentifier: record.processIdentifier),
              !application.isTerminated,
              let field = FocusedTextState.current(inProcess: record.processIdentifier),
              elementsMatch(field.element, lastExpansionElement)
        else {
            if lastExpansionVerified { lastExpansionVerified = false }
            return
        }
        let verified = ExpansionUndoVerifier.canUndo(
            record,
            textBeforeCaret: field.textBeforeCaret,
            textAfterCaret: field.textAfterCaret,
            selectedLength: field.selectedLength
        )
        if verified != lastExpansionVerified {
            lastExpansionVerified = verified
        }
    }

    /// Copy Original: puts the typed trigger on the pasteboard instead of deleting anything.
    func copyOriginalOfLastExpansion() {
        guard let record = lastExpansion else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(record.trigger, forType: .string)
        lastExpansionStatus = "Copied “\(record.trigger)” to the clipboard"
        emit(
            kind: .actionCompleted,
            message: lastExpansionStatus,
            snippetID: record.snippetID,
            snippetTitle: record.snippetTitle,
            trigger: record.trigger
        )
    }

    // MARK: Compatibility test (C7)

    static let compatibilityTestText = "Janus compatibility test"

    /// Inserts a short test text into the focused field of the app with `method`, checks it
    /// arrived, removes exactly that text when it did, and records the result. Nothing is typed
    /// unless the app comes to the front with a readable, focused text field.
    func runCompatibilityTest(
        bundleIdentifier: String,
        appName: String,
        method: AppInsertionMethod,
        delayMilliseconds: Int,
        completion: @escaping @MainActor (Bool?) -> Void
    ) {
        let key = bundleIdentifier.lowercased()
        guard !isExpanding, compatibilityTests[key] != .running else {
            compatibilityTests[key] = .couldNotTest("Janus is busy inserting text. Try again in a moment.")
            completion(nil)
            return
        }
        guard let application = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier?.lowercased() == key && !$0.isTerminated
        }) else {
            compatibilityTests[key] = .couldNotTest("Open \(appName), click into a text field, then run the test.")
            completion(nil)
            return
        }

        compatibilityTests[key] = .running
        application.activate(options: [])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            let processIdentifier = application.processIdentifier
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == processIdentifier else {
                self.compatibilityTests[key] = .couldNotTest("\(appName) didn’t come to the front, so nothing was typed.")
                completion(nil)
                return
            }
            guard let fieldBefore = FocusedTextState.current(), fieldBefore.selectedLength == 0 else {
                self.compatibilityTests[key] = .couldNotTest("Janus can’t read a focused text field in \(appName), so nothing was typed. Click into one and try again.")
                completion(nil)
                return
            }

            self.isExpanding = true
            self.resetInputTracking()
            let sample = Self.compatibilityTestText
            let secureInputActive = IsSecureEventInputEnabled()
            let conclude: @MainActor () -> Void = {
                let result = self.concludeCompatibilityTest(
                    sample: sample,
                    fieldBefore: fieldBefore,
                    processIdentifier: processIdentifier,
                    bundleIdentifier: application.bundleIdentifier ?? bundleIdentifier,
                    appName: appName,
                    method: method,
                    secureInputActive: secureInputActive
                )
                self.compatibilityTests[key] = result.phase
                self.resetInputTracking()
                self.isExpanding = false
                completion(result.passed)
            }

            switch method {
            case .typeCharacters:
                Task { @MainActor in
                    _ = await self.typeText(sample, perCharacterDelay: max(0, delayMilliseconds), targetProcessIdentifier: processIdentifier)
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    conclude()
                }
            case .pasteRichText, .pastePlainText:
                let pasteboard = NSPasteboard.general
                let savedPasteboard = PasteboardSnapshot.capture(from: pasteboard)
                pasteboard.clearContents()
                let owner = self.write(RenderedInsertion(text: sample), to: pasteboard, prefersRichPaste: method == .pasteRichText)
                let target = FocusedApplication(bundleIdentifier: application.bundleIdentifier, processName: appName)
                DispatchQueue.main.asyncAfter(deadline: .now() + TimeInterval(max(0, delayMilliseconds)) / 1_000) {
                    self.postPasteShortcut()
                    DispatchQueue.main.asyncAfter(deadline: .now() + self.pasteboardRestoreDelay(for: target)) {
                        savedPasteboard?.restore(to: pasteboard, ifOwnedBy: owner)
                        conclude()
                    }
                }
            }
        }
    }

    private func concludeCompatibilityTest(
        sample: String,
        fieldBefore: FocusedTextState,
        processIdentifier: pid_t,
        bundleIdentifier: String,
        appName: String,
        method: AppInsertionMethod,
        secureInputActive: Bool
    ) -> (phase: CompatibilityTestPhase, passed: Bool?) {
        let target = FocusedApplication(bundleIdentifier: bundleIdentifier, processName: appName)
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == processIdentifier,
              let fieldAfter = FocusedTextState.current(),
              elementsMatch(fieldAfter.element, fieldBefore.element)
        else {
            let message = "Janus couldn’t verify the result in \(appName), so it didn’t remove anything."
            emit(kind: .actionDenied, severity: .warning, message: message, focusedApplication: target)
            return (.couldNotTest(message), nil)
        }

        if fieldAfter.selectedLength == 0,
           InsertionTextTransform.normalizedLineBreaks(fieldAfter.textBeforeCaret).hasSuffix(sample),
           let source = CGEventSource(stateID: .hidSystemState) {
            // Verified: remove exactly the test text.
            for _ in 0..<sample.count {
                postKey(keyCode: CGKeyCode(kVK_Delete), source: source)
            }
            telemetry.record(InsertionTelemetryRecord(
                bundleIdentifier: bundleIdentifier,
                appName: appName,
                method: method,
                outcome: .succeeded,
                source: .compatibilityTest
            ))
            let message = "\(appName) passed with \(method.label) — the test text was inserted and removed."
            emit(kind: .pasteCompleted, message: message, focusedApplication: target)
            return (.passed(message), true)
        }

        if PasteVerification.fieldUnchanged(
            before: fieldBefore.value,
            after: fieldAfter.value,
            caretLocation: fieldBefore.caretLocation,
            retypedDelimiter: nil
        ) {
            let cause: InsertionFailureCause = method == .typeCharacters
                ? .typingIgnored
                : (secureInputActive ? .secureInput : .pasteIgnored)
            telemetry.record(InsertionTelemetryRecord(
                bundleIdentifier: bundleIdentifier,
                appName: appName,
                method: method,
                outcome: .failed,
                cause: cause,
                source: .compatibilityTest
            ))
            let message = "\(appName) didn’t accept the test text. Recorded cause: \(cause.recordedCause)."
            emit(kind: .actionDenied, severity: .warning, message: message, focusedApplication: target)
            return (.failed(message), false)
        }

        let message = "Janus couldn’t verify the result in \(appName), so it didn’t remove anything."
        emit(kind: .actionDenied, severity: .warning, message: message, focusedApplication: target)
        return (.couldNotTest(message), nil)
    }

    private func startEventTap() {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
            | CGEventMask(1 << CGEventType.leftMouseDown.rawValue)
            | CGEventMask(1 << CGEventType.rightMouseDown.rawValue)
            | CGEventMask(1 << CGEventType.otherMouseDown.rawValue)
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
            emit(kind: .monitorStarted, message: lastExpansionStatus)
        }
    }

    fileprivate func handleTapInput(_ input: KeyboardInput) {
        handle(input, source: "CGEvent tap")
    }

    fileprivate func resetInputTracking() {
        inputGeneration &+= 1
        buffer = ""
        bufferApplicationKey = nil
        lastBufferedInputAt = nil
    }

    private func handle(_ event: NSEvent, source: String) {
        handle(KeyboardInput(
            keyCode: event.keyCode,
            modifierFlagsRawValue: event.modifierFlags.rawValue,
            characters: event.characters
        ), source: source)
    }

    private func handle(_ input: KeyboardInput, source: String) {
        inputGeneration &+= 1
        guard !isExpanding else { return }

        guard let library = libraryProvider?(), library.manifest.settings.expansionEnabled else {
            resetInputTracking()
            return
        }

        enableAccessibleTextIfNeeded()
        let focusedApplication = FocusedApplication.current(includeWindowTitle: needsWindowTitle(in: library))
        guard allowsGlobalExpansion(in: library, focusedApplication: focusedApplication) else { return }
        let applicationKey = focusedApplication.map {
            ($0.bundleIdentifier ?? $0.processName) + "\u{1f}" + $0.processName
        }
        if bufferApplicationKey != nil, bufferApplicationKey != applicationKey {
            resetInputTracking()
        }
        if let lastBufferedInputAt, Date().timeIntervalSince(lastBufferedInputAt) > 2 {
            resetInputTracking()
        }

        // Tab and Return reset the buffer, but in after-delimiter mode they first complete a trigger.
        if let delimiter = completingKeyDelimiter(for: input) {
            completeTrigger(with: delimiter, library: library, focusedApplication: focusedApplication)
            return
        }

        guard shouldTrack(input), let characters = input.characters, !characters.isEmpty else {
            resetBufferIfNeeded(for: input)
            return
        }

        bufferApplicationKey = applicationKey
        lastBufferedInputAt = Date()
        buffer.append(characters)
        if buffer.count > maxBufferLength {
            buffer = String(buffer.suffix(maxBufferLength))
        }
        observedKeyCount += 1
        lastObservedInput = redactedInputDescription(characters)
        lastExpansionStatus = "Observed input via \(source)"
        emit(kind: .inputObserved, message: lastExpansionStatus, focusedApplication: focusedApplication)
        let matcher = matcher(for: library)
        let matchInterval = performanceSignposter.beginInterval("Match Snippet")
        let outcome = matcher.evaluate(buffer: buffer, focusedApplication: focusedApplication)
        performanceSignposter.endInterval("Match Snippet", matchInterval)
        process(outcome, library: library, focusedApplication: focusedApplication)
    }

    private func process(_ outcome: MatchOutcome?, library: JanusLibrary, focusedApplication: FocusedApplication?) {
        let match: MatchResult
        switch outcome {
        case nil:
            if let blocked = blockedTriggerDiagnostic(buffer: buffer, library: library, focusedApplication: focusedApplication) {
                lastExpansionStatus = blocked.message
                emit(blocked)
            } else {
                emit(kind: .matcherMiss, message: "No trusted snippet matched the current buffer.", focusedApplication: focusedApplication)
            }
            return
        case let .literalBypass(bypass)?:
            handleLiteralBypass(bypass, focusedApplication: focusedApplication)
            return
        case let .match(result)?:
            match = result
        }

        if let onChoiceGroupMatch, onChoiceGroupMatch(match, focusedApplication) {
            lastExpansionStatus = "Matched \(match.matchedText); opening its choices"
            emitMatch(match, focusedApplication: focusedApplication, message: lastExpansionStatus)
            isExpanding = true
            afterRemovingTypedTrigger(triggerText: match.typedText, shouldDelete: true, focusedApplication: focusedApplication) {
                self.isExpanding = false
                self.resetInputTracking()
            }
            return
        }

        lastExpansionStatus = "Matched \(match.matchedText); expanding \(match.snippet.title)"
        emitMatch(match, focusedApplication: focusedApplication, message: lastExpansionStatus)
        expand(match, focusedApplication: focusedApplication, shouldDeleteTypedTrigger: true, prefersRichPaste: library.manifest.settings.richPasteEnabled)
    }

    /// The delimiter a Tab or Return key press types, or nil for other keys. Shift-Tab moves
    /// focus rather than typing, so it never completes a trigger.
    private func completingKeyDelimiter(for input: KeyboardInput) -> Character? {
        let flags = NSEvent.ModifierFlags(rawValue: input.modifierFlagsRawValue).intersection(.deviceIndependentFlagsMask)
        guard !flags.contains(.command), !flags.contains(.control), !flags.contains(.option) else { return nil }
        switch Int(input.keyCode) {
        case kVK_Tab:
            return flags.contains(.shift) ? nil : "\t"
        case kVK_Return:
            return "\r"
        default:
            return nil
        }
    }

    /// Tab or Return: expands an after-delimiter trigger they complete, otherwise resets the buffer.
    private func completeTrigger(with delimiter: Character, library: JanusLibrary, focusedApplication: FocusedApplication?) {
        guard !buffer.isEmpty else {
            resetInputTracking()
            return
        }
        let candidate = buffer + String(delimiter)
        let outcome = matcher(for: library).evaluate(buffer: candidate, focusedApplication: focusedApplication)
        let completesTrigger: Bool
        switch outcome {
        case let .match(match)?: completesTrigger = match.delimiter != nil
        case let .literalBypass(bypass)?: completesTrigger = bypass.delimiter != nil
        case nil: completesTrigger = false
        }
        guard completesTrigger else {
            resetInputTracking()
            return
        }
        buffer = candidate
        lastBufferedInputAt = Date()
        observedKeyCount += 1
        lastObservedInput = redactedInputDescription(String(delimiter))
        process(outcome, library: library, focusedApplication: focusedApplication)
    }

    /// A trigger typed after the literal bypass character stays as typed. When the bypass
    /// character can be verified in front of it, it is removed so only the trigger remains.
    private func handleLiteralBypass(_ bypass: LiteralBypassResult, focusedApplication: FocusedApplication?) {
        resetInputTracking()
        lastExpansionStatus = "Typed \(bypass.matchedText) without expanding"
        emit(
            kind: .matcherMiss,
            message: "Literal bypass: \(bypass.matchedText) was typed without expanding \(bypass.snippet.title).",
            snippetID: bypass.snippet.id,
            snippetTitle: bypass.snippet.title,
            trigger: bypass.matchedText,
            focusedApplication: focusedApplication
        )
        isExpanding = true
        let removeBypass: @MainActor @Sendable () -> Void = {
            defer {
                self.isExpanding = false
                self.resetInputTracking()
            }
            guard self.canSafelyRemoveTypedTrigger(bypass.typedText, from: focusedApplication) else {
                return
            }
            self.deleteCharacters(bypass.bypassCharacter.count, endingBeforeCaretBy: bypass.textAfterBypass.count)
        }
        let commitDelay = triggerCommitDelay(for: focusedApplication)
        guard commitDelay > 0 else {
            removeBypass()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + commitDelay, execute: removeBypass)
    }

    private func shouldTrack(_ input: KeyboardInput) -> Bool {
        let flags = NSEvent.ModifierFlags(rawValue: input.modifierFlagsRawValue).intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) || flags.contains(.control) || flags.contains(.option) {
            resetInputTracking()
            return false
        }

        switch Int(input.keyCode) {
        case kVK_Delete, kVK_ForwardDelete:
            if !buffer.isEmpty {
                buffer.removeLast()
            }
            return false
        case kVK_Escape, kVK_Return, kVK_Tab, kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow:
            resetInputTracking()
            return false
        default:
            return true
        }
    }

    private func resetBufferIfNeeded(for input: KeyboardInput) {
        switch Int(input.keyCode) {
        case kVK_Escape, kVK_Return, kVK_Tab, kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow:
            resetInputTracking()
        default:
            break
        }
    }

    private func expand(
        _ match: MatchResult,
        focusedApplication: FocusedApplication?,
        shouldDeleteTypedTrigger: Bool,
        mockedValues: [String: String] = [:],
        prefersRichPaste: Bool = true
    ) {
        let library = libraryProvider?()
        if let library {
            guard allowsGlobalExpansion(in: library, focusedApplication: focusedApplication) else { return }
        }
        let pasteboard = NSPasteboard.general
        guard match.snippet.insertionMode != .action else {
            isExpanding = true
            let policy = library.map {
                ActionPermissionGrantService.policy(
                    for: match.snippet,
                    grants: $0.manifest.actionPermissionGrants
                )
            } ?? ActionExecutionPolicy()
            let clipboardText = ActionExecutionService.requestedCapabilities(for: match.snippet).contains(.clipboardRead)
                && policy.allowedCapabilities.contains(.clipboardRead)
                ? pasteboard.string(forType: .string)
                : nil
            let context = ExpansionContext(
                focusedApplication: focusedApplication,
                clipboardText: clipboardText,
                pasteMode: .plainText,
                trustState: match.snippet.trust,
                packageProvenance: match.snippet.packageProvenance
            )
            let request = ActionExecutionRequest(
                snippet: match.snippet,
                policy: policy,
                focusedApplication: focusedApplication,
                context: context
            )
            if match.snippet.action?.kind == .keyMacro {
                executeKeyMacro(
                    request,
                    match: match,
                    focusedApplication: focusedApplication,
                    shouldDeleteTypedTrigger: shouldDeleteTypedTrigger
                )
                return
            }

            Task { [weak self] in
                let record = await Task.detached(priority: .userInitiated) {
                    ActionExecutionService.executeWithLog(request)
                }.value
                guard let self else { return }
                self.appendActionLog(record.log)

                if record.result.status == .succeeded, let rendered = record.renderedInsertion {
                    self.paste(
                        rendered,
                        match: match,
                        focusedApplication: focusedApplication,
                        shouldDeleteTypedTrigger: shouldDeleteTypedTrigger,
                        prefersRichPaste: false,
                        completionStatus: "Executed \(match.snippet.title)"
                    )
                    return
                }

                self.onUsageEvent?(SnippetUsageEvent(
                    snippetID: match.snippet.id,
                    kind: .failed,
                    focusedApplication: focusedApplication
                ))
                self.lastExpansionStatus = record.result.message
                self.isExpanding = false
                self.emit(
                    kind: .actionDenied,
                    severity: .warning,
                    message: self.lastExpansionStatus,
                    snippetID: match.snippet.id,
                    snippetTitle: match.snippet.title,
                    trigger: match.matchedText,
                    focusedApplication: focusedApplication
                )
                self.resetInputTracking()
            }
            return
        }

        isExpanding = true
        let plan = insertionPlan(for: focusedApplication, prefersRichPaste: prefersRichPaste, library: library)
        let pastesRichText = plan.method == .pasteRichText
        let renderInterval = performanceSignposter.beginInterval("Render Snippet")
        var rendered = ExpansionRenderer.render(
            snippet: match.snippet,
            context: ExpansionContext(
                focusedApplication: focusedApplication,
                clipboardText: clipboardTextIfRequired(
                    by: match.snippet,
                    library: library,
                    pasteboard: pasteboard
                ),
                userVariables: profileVariablesProvider?(focusedApplication) ?? [:],
                pasteMode: pastesRichText && match.snippet.insertionMode == .richText ? .richText : .plainText,
                // Regex captures fill their fields; values typed in the fill-in form win.
                mockedValues: match.captures.merging(mockedValues) { _, typed in typed },
                trustState: match.snippet.trust,
                packageProvenance: match.snippet.packageProvenance
            ),
            library: library,
            defaultPrefix: library?.manifest.settings.defaultPrefix ?? ":"
        )
        performanceSignposter.endInterval("Render Snippet", renderInterval)
        if !rendered.requiredFormIDs.isEmpty {
            pendingFormRequest = PendingExpansionForm(
                match: match,
                focusedApplication: focusedApplication,
                shouldDeleteTypedTrigger: shouldDeleteTypedTrigger,
                prefersRichPaste: prefersRichPaste,
                fields: ExpansionRenderer.formFields(
                    snippet: match.snippet,
                    library: library,
                    defaultPrefix: library?.manifest.settings.defaultPrefix ?? ":"
                )
                    // Fields inside an optional section arrive with it, so the form can reveal
                    // them when the section is turned on.
                    .filter { field in
                        rendered.requiredFormIDs.contains(field.id)
                            || field.parentSectionID.map(rendered.requiredFormIDs.contains) == true
                    }
            )
            buffer = ""
            isExpanding = false
            lastExpansionStatus = "Fill-in values required for \(match.snippet.title)"
            onUsageEvent?(SnippetUsageEvent(
                snippetID: match.snippet.id,
                kind: .failed,
                focusedApplication: focusedApplication
            ))
            emit(
                kind: .actionDenied,
                severity: .warning,
                message: lastExpansionStatus,
                snippetID: match.snippet.id,
                snippetTitle: match.snippet.title,
                trigger: match.matchedText,
                focusedApplication: focusedApplication
            )
            onPendingFormRequestChanged?()
            return
        }
        if !rendered.validationErrors.isEmpty {
            buffer = ""
            isExpanding = false
            lastExpansionStatus = rendered.validationErrors.joined(separator: " ")
            onUsageEvent?(SnippetUsageEvent(snippetID: match.snippet.id, kind: .failed, focusedApplication: focusedApplication))
            emit(kind: .actionDenied, severity: .warning, message: lastExpansionStatus,
                 snippetID: match.snippet.id, snippetTitle: match.snippet.title,
                 trigger: match.matchedText, focusedApplication: focusedApplication)
            return
        }

        rendered = rendered.applying(match.caseStyle)
        rendered = indentedForCodeEditor(rendered, focusedApplication: focusedApplication, library: library)

        paste(
            rendered,
            match: match,
            focusedApplication: focusedApplication,
            shouldDeleteTypedTrigger: shouldDeleteTypedTrigger,
            prefersRichPaste: pastesRichText,
            completionStatus: "Expanded \(match.matchedText) -> \(match.snippet.title)"
        )
    }

    /// Match indentation in code editors (Beta): continuation lines follow the typed line.
    private func indentedForCodeEditor(
        _ rendered: RenderedInsertion,
        focusedApplication: FocusedApplication?,
        library: JanusLibrary?
    ) -> RenderedInsertion {
        guard library?.manifest.settings.insertion.matchIndentationInCodeEditors == true,
              InsertionTextTransform.isCodeEditor(bundleIdentifier: focusedApplication?.bundleIdentifier),
              rendered.text.contains("\n"),
              let state = FocusedTextState.current()
        else {
            return rendered
        }
        let indentation = InsertionTextTransform.lineIndentation(before: state.textBeforeCaret)
        return rendered.indentingContinuationLines(with: indentation)
    }

    private struct InsertionPlan {
        var method: AppInsertionMethod
        /// The profile's paste settle delay or per-character delay, when the app has a profile.
        var delayMilliseconds: Int?

        var pasteSettleDelay: TimeInterval {
            TimeInterval(max(0, delayMilliseconds ?? ExpansionService.defaultPasteSettleMilliseconds)) / 1_000
        }

        var perCharacterDelay: Int {
            max(0, delayMilliseconds ?? AppInsertionMethod.typeCharacters.defaultDelayMilliseconds)
        }
    }

    /// How text goes into `application`: its Settings → Insertion profile, otherwise paste.
    private func insertionPlan(
        for application: FocusedApplication?,
        prefersRichPaste: Bool,
        library: JanusLibrary?
    ) -> InsertionPlan {
        if let profile = library?.manifest.settings.insertion.appProfile(for: application?.bundleIdentifier) {
            return InsertionPlan(method: profile.method, delayMilliseconds: profile.delayMilliseconds)
        }
        return InsertionPlan(method: prefersRichPaste ? .pasteRichText : .pastePlainText, delayMilliseconds: nil)
    }

    private func paste(
        _ rendered: RenderedInsertion,
        match: MatchResult,
        focusedApplication: FocusedApplication?,
        shouldDeleteTypedTrigger: Bool,
        prefersRichPaste: Bool,
        completionStatus: String
    ) {
        isExpanding = true
        let plan = insertionPlan(for: focusedApplication, prefersRichPaste: prefersRichPaste, library: libraryProvider?())
        let retypedDelimiter = shouldDeleteTypedTrigger ? match.delimiterToRetype : nil
        let removedText = shouldDeleteTypedTrigger ? match.typedText : match.matchedText

        if plan.method == .typeCharacters {
            afterRemovingTypedTrigger(
                triggerText: removedText,
                shouldDelete: shouldDeleteTypedTrigger,
                focusedApplication: focusedApplication
            ) {
                self.typeInsertion(
                    rendered.normalizedInsertion,
                    match: match,
                    retypedDelimiter: retypedDelimiter,
                    focusedApplication: focusedApplication,
                    perCharacterDelay: plan.perCharacterDelay,
                    recordsUndo: shouldDeleteTypedTrigger,
                    completionStatus: completionStatus
                )
            }
            return
        }

        let pastesRichText = plan.method == .pasteRichText
        let insertion = rendered.normalizedInsertion
        let pasteboard = NSPasteboard.general
        let savedPasteboard = PasteboardSnapshot.capture(from: pasteboard)

        afterRemovingTypedTrigger(
            triggerText: removedText,
            shouldDelete: shouldDeleteTypedTrigger,
            focusedApplication: focusedApplication,
            settleDelay: plan.pasteSettleDelay
        ) {
            let pasteInterval = self.performanceSignposter.beginInterval("Paste Expansion")
            let targetProcessIdentifier = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let fieldBefore = FocusedTextState.current()
            let cursorElement = FocusedTextState.focusedElement()
            let cursorGeneration = self.inputGeneration
            let secureInputActive = IsSecureEventInputEnabled()
            pasteboard.clearContents()
            let pasteboardOwner = self.write(rendered, to: pasteboard, prefersRichPaste: pastesRichText)
            self.emit(
                kind: .pasteStarted,
                message: "Paste started for \(match.snippet.title).",
                snippetID: match.snippet.id,
                snippetTitle: match.snippet.title,
                trigger: match.matchedText,
                focusedApplication: focusedApplication
            )
            self.postPasteShortcut()
            if let retypedDelimiter {
                self.typeDelimiter(retypedDelimiter)
            }

            let moveLeftCount = self.caretMoveLeftCount(for: insertion, retypedDelimiter: retypedDelimiter)
            if moveLeftCount > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    guard self.inputGeneration == cursorGeneration,
                          NSWorkspace.shared.frontmostApplication?.processIdentifier == targetProcessIdentifier,
                          self.elementsMatch(FocusedTextState.focusedElement(), cursorElement) else { return }
                    self.postLeftArrows(count: moveLeftCount)
                }
            }
            if shouldDeleteTypedTrigger, let targetProcessIdentifier {
                self.recordLastExpansion(
                    match: match,
                    insertion: insertion,
                    retypedDelimiter: retypedDelimiter,
                    focusedApplication: focusedApplication,
                    processIdentifier: targetProcessIdentifier,
                    method: plan.method,
                    element: fieldBefore?.element
                )
            }

            let restoreDelay = self.pasteboardRestoreDelay(for: focusedApplication)
            DispatchQueue.main.asyncAfter(deadline: .now() + restoreDelay) {
                savedPasteboard?.restore(to: pasteboard, ifOwnedBy: pasteboardOwner)
                self.performanceSignposter.endInterval("Paste Expansion", pasteInterval)
                self.buffer = ""
                self.isExpanding = false
                let rejected = self.recordPasteRejectionIfObserved(
                    rendered: rendered,
                    match: match,
                    fieldBefore: fieldBefore,
                    retypedDelimiter: retypedDelimiter,
                    secureInputActive: secureInputActive,
                    method: plan.method,
                    focusedApplication: focusedApplication
                )
                self.lastExpansionStatus = rejected
                    ? "\(focusedApplication?.processName ?? "The app") didn’t accept the paste"
                    : completionStatus
                self.emit(
                    kind: .pasteboardRestored,
                    message: "Pasteboard restored after expanding \(match.snippet.title).",
                    snippetID: match.snippet.id,
                    snippetTitle: match.snippet.title,
                    trigger: match.matchedText,
                    focusedApplication: focusedApplication
                )
                if !rejected {
                    self.emit(
                        kind: .pasteCompleted,
                        message: self.lastExpansionStatus,
                        snippetID: match.snippet.id,
                        snippetTitle: match.snippet.title,
                        trigger: match.matchedText,
                        focusedApplication: focusedApplication
                    )
                }
                self.onUsageEvent?(SnippetUsageEvent(
                    snippetID: match.snippet.id,
                    kind: rejected ? .failed : .expanded,
                    focusedApplication: focusedApplication,
                    insertedCharacterCount: rejected ? 0 : insertion.text.count
                ))
            }
        }
    }

    /// Characters to move left after inserting, so the caret lands on the snippet's cursor
    /// hint. A retyped delimiter sits after the text, so it is passed too.
    private func caretMoveLeftCount(for insertion: NormalizedInsertion, retypedDelimiter: String?) -> Int {
        let afterCursor = max(0, insertion.text.count - (insertion.cursorOffset ?? insertion.text.count))
        guard afterCursor > 0 else { return 0 }
        return afterCursor + (retypedDelimiter?.count ?? 0)
    }

    /// Records a paste the app visibly ignored: the focused field is readable and unchanged.
    /// Nothing is recorded when Janus can't read the field, so every cause is observed.
    private func recordPasteRejectionIfObserved(
        rendered: RenderedInsertion,
        match: MatchResult,
        fieldBefore: FocusedTextState?,
        retypedDelimiter: String?,
        secureInputActive: Bool,
        method: AppInsertionMethod,
        focusedApplication: FocusedApplication?
    ) -> Bool {
        let hasImage = rendered.contentSegments.contains { if case .image = $0 { true } else { false } }
        guard !rendered.text.isEmpty,
              !hasImage,
              let fieldBefore,
              let bundleIdentifier = focusedApplication?.bundleIdentifier,
              focusedApplicationMatches(focusedApplication, FocusedApplication.current()),
              let fieldAfter = FocusedTextState.current(),
              elementsMatch(fieldAfter.element, fieldBefore.element),
              PasteVerification.fieldUnchanged(
                  before: fieldBefore.value,
                  after: fieldAfter.value,
                  caretLocation: fieldBefore.caretLocation,
                  retypedDelimiter: retypedDelimiter
              )
        else {
            return false
        }

        let cause: InsertionFailureCause = secureInputActive ? .secureInput : .pasteIgnored
        let appName = focusedApplication?.processName ?? bundleIdentifier
        telemetry.record(InsertionTelemetryRecord(
            bundleIdentifier: bundleIdentifier,
            appName: appName,
            method: method,
            outcome: .failed,
            cause: cause
        ))
        emit(
            kind: .actionDenied,
            severity: .warning,
            message: "\(appName) didn’t accept the pasted text. Recorded cause: \(cause.recordedCause).",
            snippetID: match.snippet.id,
            snippetTitle: match.snippet.title,
            trigger: match.matchedText,
            focusedApplication: focusedApplication
        )
        return true
    }

    /// Type characters: posts the text as Unicode key events with the profile's per-character
    /// delay, leaving the pasteboard untouched.
    private func typeInsertion(
        _ insertion: NormalizedInsertion,
        match: MatchResult,
        retypedDelimiter: String?,
        focusedApplication: FocusedApplication?,
        perCharacterDelay: Int,
        recordsUndo: Bool,
        completionStatus: String
    ) {
        isExpanding = true
        let targetProcessIdentifier = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let fieldBefore = FocusedTextState.current()
        let targetElement = FocusedTextState.focusedElement()
        let generation = inputGeneration
        let text = insertion.text + (retypedDelimiter ?? "")
        emit(
            kind: .pasteStarted,
            message: "Typing \(match.snippet.title) as characters.",
            snippetID: match.snippet.id,
            snippetTitle: match.snippet.title,
            trigger: match.matchedText,
            focusedApplication: focusedApplication
        )

        Task { @MainActor in
            let targetUnchanged = self.inputGeneration == generation
                && targetProcessIdentifier == NSWorkspace.shared.frontmostApplication?.processIdentifier
                && self.elementsMatch(FocusedTextState.focusedElement(), targetElement)
            let typedCount = targetUnchanged
                ? await self.typeText(text, perCharacterDelay: perCharacterDelay, targetProcessIdentifier: targetProcessIdentifier)
                : 0
            let completed = typedCount == text.count
            let moveLeftCount = completed ? self.caretMoveLeftCount(for: insertion, retypedDelimiter: retypedDelimiter) : 0
            if moveLeftCount > 0,
               targetProcessIdentifier == NSWorkspace.shared.frontmostApplication?.processIdentifier,
               self.elementsMatch(FocusedTextState.focusedElement(), fieldBefore?.element) {
                self.postLeftArrows(count: moveLeftCount)
            }
            if completed, recordsUndo, let targetProcessIdentifier {
                self.recordLastExpansion(
                    match: match,
                    insertion: insertion,
                    retypedDelimiter: retypedDelimiter,
                    focusedApplication: focusedApplication,
                    processIdentifier: targetProcessIdentifier,
                    method: .typeCharacters,
                    element: fieldBefore?.element
                )
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
            if completed {
                self.recordTypingOutcome(text: text, fieldBefore: fieldBefore, focusedApplication: focusedApplication)
            }

            self.buffer = ""
            self.isExpanding = false
            self.lastExpansionStatus = completed
                ? completionStatus
                : "Typing stopped because \(focusedApplication?.processName ?? "the app") lost focus"
            self.emit(
                kind: completed ? .pasteCompleted : .actionDenied,
                severity: completed ? .info : .warning,
                message: self.lastExpansionStatus,
                snippetID: match.snippet.id,
                snippetTitle: match.snippet.title,
                trigger: match.matchedText,
                focusedApplication: focusedApplication
            )
            self.onUsageEvent?(SnippetUsageEvent(
                snippetID: match.snippet.id,
                kind: completed ? .expanded : .failed,
                focusedApplication: focusedApplication,
                insertedCharacterCount: completed ? insertion.text.count : 0
            ))
        }
    }

    /// Records whether typed characters arrived: a failure when the readable field didn't
    /// change, and (at most once a day per app) a verified success, which lets Diagnostics say
    /// typing works in that app.
    private func recordTypingOutcome(text: String, fieldBefore: FocusedTextState?, focusedApplication: FocusedApplication?) {
        guard !text.isEmpty,
              let fieldBefore,
              let bundleIdentifier = focusedApplication?.bundleIdentifier,
              let fieldAfter = FocusedTextState.current(),
              elementsMatch(fieldAfter.element, fieldBefore.element)
        else {
            return
        }
        let appName = focusedApplication?.processName ?? bundleIdentifier
        if PasteVerification.fieldUnchanged(
            before: fieldBefore.value,
            after: fieldAfter.value,
            caretLocation: fieldBefore.caretLocation,
            retypedDelimiter: nil
        ) {
            telemetry.record(InsertionTelemetryRecord(
                bundleIdentifier: bundleIdentifier,
                appName: appName,
                method: .typeCharacters,
                outcome: .failed,
                cause: .typingIgnored
            ))
            return
        }
        let typed = InsertionTextTransform.normalizedLineBreaks(text)
        let around = InsertionTextTransform.normalizedLineBreaks(fieldAfter.textBeforeCaret + fieldAfter.textAfterCaret)
        let recentlyVerified = telemetry.records.contains {
            $0.outcome == .succeeded
                && $0.method == .typeCharacters
                && $0.bundleIdentifier.caseInsensitiveCompare(bundleIdentifier) == .orderedSame
                && Date().timeIntervalSince($0.date) < 24 * 60 * 60
        }
        guard around.contains(typed), !recentlyVerified else { return }
        telemetry.record(InsertionTelemetryRecord(
            bundleIdentifier: bundleIdentifier,
            appName: appName,
            method: .typeCharacters,
            outcome: .succeeded
        ))
    }

    private func recordLastExpansion(
        match: MatchResult,
        insertion: NormalizedInsertion,
        retypedDelimiter: String?,
        focusedApplication: FocusedApplication?,
        processIdentifier: pid_t,
        method: AppInsertionMethod,
        element: AXUIElement?
    ) {
        let inserted = InsertionTextTransform.normalizedLineBreaks(insertion.text + (retypedDelimiter ?? ""))
        let caret = caretMoveLeftCount(for: insertion, retypedDelimiter: retypedDelimiter) > 0
            ? insertion.cursorOffset
            : nil
        lastExpansion = LastExpansionRecord(
            snippetID: match.snippet.id,
            snippetTitle: match.snippet.title,
            trigger: match.matchedText,
            typedText: match.typedText,
            insertedText: inserted,
            caretOffset: caret,
            appName: focusedApplication?.processName ?? "the app",
            bundleIdentifier: focusedApplication?.bundleIdentifier,
            processIdentifier: processIdentifier,
            method: method
        )
        lastExpansionElement = element
        lastExpansionVerified = false
        undoRefusal = nil
    }

    private func executeKeyMacro(
        _ request: ActionExecutionRequest,
        match: MatchResult,
        focusedApplication: FocusedApplication?,
        shouldDeleteTypedTrigger: Bool
    ) {
        let started = Date()
        let validation = ActionExecutionService.validateWithLog(request)
        guard validation.result.status == .succeeded else {
            appendActionLog(validation.log)
            onUsageEvent?(SnippetUsageEvent(
                snippetID: match.snippet.id,
                kind: .failed,
                focusedApplication: focusedApplication
            ))
            lastExpansionStatus = validation.result.message
            isExpanding = false
            emit(
                kind: .actionDenied,
                severity: .warning,
                message: lastExpansionStatus,
                snippetID: match.snippet.id,
                snippetTitle: match.snippet.title,
                trigger: match.matchedText,
                focusedApplication: focusedApplication
            )
            buffer = ""
            return
        }

        guard let action = match.snippet.action,
              let definition = KeyMacroSemantics.definition(for: action)
        else {
            let result = ActionExecutionResult(status: .denied, message: "Key macro could not be parsed.")
            appendActionLog(ActionExecutionLogFactory.make(request: request, result: result))
            lastExpansionStatus = result.message
            isExpanding = false
            emit(
                kind: .actionDenied,
                severity: .warning,
                message: lastExpansionStatus,
                snippetID: match.snippet.id,
                snippetTitle: match.snippet.title,
                trigger: match.matchedText,
                focusedApplication: focusedApplication
            )
            buffer = ""
            return
        }

        emit(
            kind: .pasteStarted,
            message: "Key macro started for \(match.snippet.title).",
            snippetID: match.snippet.id,
            snippetTitle: match.snippet.title,
            trigger: match.matchedText,
            focusedApplication: focusedApplication
        )

        afterRemovingTypedTrigger(
            triggerText: shouldDeleteTypedTrigger ? match.typedText : match.matchedText,
            shouldDelete: shouldDeleteTypedTrigger,
            focusedApplication: focusedApplication
        ) {
            Task { @MainActor in
                let emittedCount = await self.postKeyMacro(
                    definition,
                    focusedApplication: focusedApplication
                )
                let result = ActionExecutionResult(
                    status: emittedCount > 0 ? .succeeded : .failed,
                    message: emittedCount > 0
                        ? "Key macro emitted \(emittedCount) key event\(emittedCount == 1 ? "" : "s")."
                        : "Key macro did not contain supported keys."
                )
                var log = ActionExecutionLogFactory.make(
                    request: request,
                    result: result,
                    durationMilliseconds: max(0, Int(Date().timeIntervalSince(started) * 1_000))
                )
                log.redactedOutput = nil
                self.appendActionLog(log)
                self.resetInputTracking()
                self.isExpanding = false
                self.lastExpansionStatus = result.message
                self.emit(
                    kind: result.status == .succeeded ? .pasteCompleted : .actionDenied,
                    severity: result.status == .succeeded ? .info : .warning,
                    message: result.message,
                    snippetID: match.snippet.id,
                    snippetTitle: match.snippet.title,
                    trigger: match.matchedText,
                    focusedApplication: focusedApplication
                )
                self.onUsageEvent?(SnippetUsageEvent(
                    snippetID: match.snippet.id,
                    kind: result.status == .succeeded ? .expanded : .failed,
                    focusedApplication: focusedApplication
                ))
            }
        }
    }

    private func pasteboardRestoreDelay(for application: FocusedApplication?) -> TimeInterval {
        requiresAsyncTextInputSettlement(application) ? 1.5 : 0.75
    }

    private func clipboardTextIfRequired(
        by snippet: Snippet,
        library: JanusLibrary?,
        pasteboard: NSPasteboard
    ) -> String? {
        guard ExpansionRenderer.requiresClipboard(
            snippet: snippet,
            library: library,
            defaultPrefix: library?.manifest.settings.defaultPrefix ?? ":"
        ) else {
            return nil
        }
        return pasteboard.string(forType: .string)
    }

    private func allowsGlobalExpansion(
        in library: JanusLibrary,
        focusedApplication: FocusedApplication?
    ) -> Bool {
        let evaluation = AppScopeEvaluationService.evaluate(
            appRules: library.manifest.appRules,
            focusedApplication: focusedApplication
        )
        guard !evaluation.isAllowed else {
            lastGlobalAppRuleDenialKey = nil
            return true
        }

        resetInputTracking()
        lastExpansionStatus = evaluation.message
        let applicationKey = focusedApplication.map {
            ($0.bundleIdentifier ?? $0.processName) + "\u{1f}" + $0.processName
        } ?? "missing"
        let denialKey = applicationKey + "\u{1f}" + evaluation.message
        if denialKey != lastGlobalAppRuleDenialKey {
            emit(
                kind: .appScopeMiss,
                severity: .warning,
                message: evaluation.message,
                focusedApplication: focusedApplication
            )
            lastGlobalAppRuleDenialKey = denialKey
        }
        return false
    }

    private func triggerCommitDelay(for application: FocusedApplication?) -> TimeInterval {
        requiresAsyncTextInputSettlement(application) ? 0.075 : 0
    }

    private func afterRemovingTypedTrigger(
        triggerText: String,
        shouldDelete: Bool,
        focusedApplication: FocusedApplication?,
        settleDelay: TimeInterval = 0.035,
        operation: @escaping @MainActor @Sendable () -> Void
    ) {
        let process = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let element = FocusedTextState.focusedElement()
        let generation = inputGeneration
        var expectedPrefixAfterDeletion: String?
        var failureReason = "the target changed"
        let normalizedTrigger = InsertionTextTransform.normalizedLineBreaks(triggerText)
        let asyncEditor = requiresAsyncTextInputSettlement(focusedApplication)
        // Electron and Chromium editors (Obsidian, VS Code, Slack) can report accessible text
        // that never lines up with the caret. After this long without a verified read, Janus
        // trusts the keys it saw typed instead, the way other expanders do. Focus, app and new
        // input are still checked, and a mouse click resets tracking before this point.
        let keystrokeTrustDelay: TimeInterval = 0.25
        var firstUnverifiedRead: Date?
        var trustsKeystrokes = false
        var lastReadDescription = "nothing"
        // Once focus is seen in another field (without a verified caret), the transaction stays
        // canceled even if focus comes back before the re-check window ends.
        var focusLeft = false
        let targetIsCurrent: @MainActor () -> Bool = {
            guard !focusLeft else { failureReason = "focus moved to another field"; return false }
            guard self.inputGeneration == generation else { failureReason = "new input arrived"; return false }
            guard process == NSWorkspace.shared.frontmostApplication?.processIdentifier,
                  self.focusedApplicationMatches(focusedApplication, FocusedApplication.current(includeWindowTitle: false))
            else { failureReason = "another app became active"; return false }
            let currentElement = FocusedTextState.focusedElement()
            let sameElement = self.elementsMatch(currentElement, element)
            // The keystroke fallback needs a real element captured at match time and the same
            // element now; a missing read must not stand in for "unchanged".
            let provablySameElement: Bool = {
                guard let element, let currentElement else { return false }
                return CFEqual(element, currentElement)
            }()
            let provablyDifferentElement: Bool = {
                guard let element, let currentElement else { return false }
                return !CFEqual(element, currentElement)
            }()
            if trustsKeystrokes {
                guard provablySameElement else {
                    focusLeft = true
                    failureReason = "focus moved to another field"
                    return false
                }
                if let state = FocusedTextState.current(), state.selectedLength != 0 {
                    failureReason = "text is selected"
                    return false
                }
                return true
            }
            // The caret's text is the real safety check. Before deletion it must end with the
            // typed trigger; after deletion it must be exactly what was in front of it. Editors
            // such as Obsidian update their accessible text a moment after a key, so the
            // transaction re-checks this for a short window instead of failing on the first read.
            var textVerified = !shouldDelete
            if shouldDelete {
                let state = FocusedTextState.current()
                if let state {
                    lastReadDescription = "\(AccessibleEditorText.diagnosticTail(of: state.textBeforeCaret)) at caret \(state.caretLocation) of \((state.value as NSString).length)"
                }
                let before = state.map { InsertionTextTransform.normalizedLineBreaks($0.textBeforeCaret) }
                if let state, state.selectedLength == 0, let before {
                    if let expectedPrefixAfterDeletion {
                        textVerified = before == expectedPrefixAfterDeletion
                        if !textVerified { failureReason = "the text before the cursor didn't match after deleting the trigger" }
                    } else {
                        textVerified = !normalizedTrigger.isEmpty && before.hasSuffix(normalizedTrigger)
                        if !textVerified { failureReason = "the text before the cursor didn't end with the trigger" }
                    }
                } else {
                    failureReason = state == nil ? "the editor's text could not be read" : "text is selected"
                }
                if !textVerified {
                    if provablyDifferentElement {
                        focusLeft = true
                        failureReason = "focus moved to another field"
                        return false
                    }
                    // Only before deletion: once Janus has deleted using a verified read, a
                    // later mismatch means something else changed the text.
                    // Never with a selection: the deletion keys would remove it.
                    guard asyncEditor, expectedPrefixAfterDeletion == nil, provablySameElement,
                          state?.selectedLength ?? 0 == 0
                    else { return false }
                    let now = Date()
                    let since = firstUnverifiedRead ?? now
                    firstUnverifiedRead = since
                    guard now.timeIntervalSince(since) >= keystrokeTrustDelay else { return false }
                    trustsKeystrokes = true
                    self.emit(
                        kind: .actionCompleted,
                        severity: .warning,
                        message: "Couldn't verify the trigger in this editor's text (read \(lastReadDescription)); expanding from the typed keys instead.",
                        trigger: triggerText,
                        focusedApplication: focusedApplication
                    )
                    return true
                }
            }
            // An autocomplete popup can hand out a different accessibility element for the same
            // editor. Accept that when the text at the caret still verifies.
            // Without a deletion there is no text to verify, so the element must match.
            guard sameElement || (shouldDelete && textVerified) else {
                focusLeft = true
                failureReason = "focus moved to another field"
                return false
            }
            return true
        }
        Task { @MainActor in
            await VerifiedInsertionTransaction.perform(
                commitDelay: .seconds(shouldDelete ? self.triggerCommitDelay(for: focusedApplication) : 0),
                settleDelay: .seconds(settleDelay),
                settleTimeout: shouldDelete && asyncEditor ? .milliseconds(500) : .zero,
                isTargetCurrent: targetIsCurrent,
                verifyAndDelete: {
                    guard shouldDelete else { return true }
                    if trustsKeystrokes {
                        guard !triggerText.isEmpty else { return false }
                        if let state = FocusedTextState.current(), state.selectedLength != 0 {
                            failureReason = "text is selected"
                            return false
                        }
                        self.deleteTypedTrigger(characterCount: triggerText.count)
                        return true
                    }
                    guard !triggerText.isEmpty, let state = FocusedTextState.current(), state.selectedLength == 0 else { return false }
                    let prefix = InsertionTextTransform.normalizedLineBreaks(state.textBeforeCaret)
                    let trigger = InsertionTextTransform.normalizedLineBreaks(triggerText)
                    guard prefix.hasSuffix(trigger) else {
                        failureReason = "the text before the cursor didn't end with the trigger"
                        return false
                    }
                    expectedPrefixAfterDeletion = String(prefix.dropLast(trigger.count))
                    self.deleteTypedTrigger(characterCount: triggerText.count)
                    return true
                },
                insert: operation,
                cancel: {
                    self.resetInputTracking()
                    self.isExpanding = false
                    if shouldDelete, FocusedTextState.current() == nil {
                        self.lastExpansionStatus = "This editor does not expose verifiable text. Use Quick Insert, or try the editor's accessible editing mode."
                    } else {
                        self.lastExpansionStatus = "Expansion canceled because focus, caret, or input changed (\(failureReason); read \(lastReadDescription))."
                    }
                    self.emit(kind: .actionDenied, severity: .warning, message: self.lastExpansionStatus, trigger: triggerText, focusedApplication: focusedApplication)
                }
            )
        }
    }

    /// Chromium and Electron apps (Obsidian, VS Code, Slack, browsers) only build their
    /// accessibility tree when an assistive client asks with `AXManualAccessibility`. Without it
    /// the focused editor exposes no text, so Janus can't verify the typed trigger and every
    /// expansion is canceled. Asked once per process, as early as possible, because the tree is
    /// built asynchronously. Apps that don't know the attribute ignore it.
    private func enableAccessibleTextIfNeeded() {
        guard isAccessibilityTrusted,
              let application = NSWorkspace.shared.frontmostApplication,
              application.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else { return }
        let pid = application.processIdentifier
        let key = "\(pid):\(application.launchDate?.timeIntervalSinceReferenceDate ?? 0)"
        guard !manualAccessibilityProcessIdentifiers.contains(key) else { return }
        if let lastFailure = manualAccessibilityLastFailure[key], Date().timeIntervalSince(lastFailure) < 10 { return }
        let element = AXUIElementCreateApplication(pid)
        // This runs on the main actor; don't let an unresponsive app stall Janus.
        AXUIElementSetMessagingTimeout(element, 0.5)
        if AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success {
            if manualAccessibilityProcessIdentifiers.count > 256 { manualAccessibilityProcessIdentifiers.removeAll() }
            manualAccessibilityProcessIdentifiers.insert(key)
            manualAccessibilityLastFailure[key] = nil
        } else {
            // Apps without the attribute fail here every time; the backoff keeps that cheap.
            if manualAccessibilityLastFailure.count > 256 { manualAccessibilityLastFailure.removeAll() }
            manualAccessibilityLastFailure[key] = Date()
        }
    }

    private func canSafelyRemoveTypedTrigger(
        _ triggerText: String,
        from application: FocusedApplication?
    ) -> Bool {
        guard !triggerText.isEmpty,
              focusedApplicationMatches(application, FocusedApplication.current()),
              let textState = FocusedTextState.current()
        else {
            return false
        }

        // A Return delimiter arrives as "\r" but reads back as "\n".
        return textState.selectedLength == 0
            && InsertionTextTransform.normalizedLineBreaks(textState.textBeforeCaret)
                .hasSuffix(InsertionTextTransform.normalizedLineBreaks(triggerText))
    }

    private func elementsMatch(_ current: AXUIElement?, _ expected: AXUIElement?) -> Bool {
        guard let expected else { return true }
        guard let current else { return false }
        return CFEqual(current, expected)
    }

    private func focusedApplicationMatches(
        _ expected: FocusedApplication?,
        _ current: FocusedApplication?
    ) -> Bool {
        guard let expected, let current else { return false }
        if let expectedBundleIdentifier = expected.bundleIdentifier,
           let currentBundleIdentifier = current.bundleIdentifier {
            return expectedBundleIdentifier == currentBundleIdentifier
        }
        return expected.processName == current.processName
    }

    private func requiresAsyncTextInputSettlement(_ application: FocusedApplication?) -> Bool {
        guard let application else { return false }
        let bundleIdentifier = application.bundleIdentifier?.lowercased() ?? ""
        let processName = application.processName.lowercased()
        let asynchronousTextInputApps = [
            "md.obsidian",
            "obsidian",
            "electron",
            "chromium",
            "chrome"
        ]
        return asynchronousTextInputApps.contains {
            bundleIdentifier.contains($0) || processName.contains($0)
        }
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
        markSynthetic(down)
        markSynthetic(up)
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    private func postLeftArrows(count: Int) {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        for _ in 0..<count {
            postKey(keyCode: CGKeyCode(kVK_LeftArrow), source: source)
        }
    }

    private func postKeyMacro(
        _ definition: KeyMacroDefinition,
        focusedApplication: FocusedApplication?
    ) async -> Int {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return 0 }
        var emittedCount = 0
        for step in definition.steps {
            guard focusedApplicationMatches(focusedApplication, FocusedApplication.current()) else {
                break
            }
            guard let keyCode = keyCode(for: step.key) else { continue }
            let flags = eventFlags(for: step.modifiers)
            for _ in 0..<step.repeatCount {
                guard focusedApplicationMatches(focusedApplication, FocusedApplication.current()) else {
                    return emittedCount
                }
                postKey(keyCode: keyCode, source: source, flags: flags)
                emittedCount += 1
            }
            if step.delayMilliseconds > 0 {
                try? await Task.sleep(
                    nanoseconds: UInt64(step.delayMilliseconds) * 1_000_000
                )
            }
        }
        return emittedCount
    }

    @discardableResult
    private func write(_ rendered: RenderedInsertion, to pasteboard: NSPasteboard, prefersRichPaste: Bool) -> String {
        let pasteboardOwner = UUID().uuidString
        guard prefersRichPaste else {
            pasteboard.setString(rendered.text, forType: .string)
            pasteboard.setString(pasteboardOwner, forType: .janusPasteboardOwner)
            return pasteboardOwner
        }

        let item = NSPasteboardItem()
        item.setString(rendered.text, forType: .string)
        item.setString(pasteboardOwner, forType: .janusPasteboardOwner)
        if let markdown = rendered.markdown {
            item.setString(markdown, forType: .markdown)
        }
        let enrichedHTML = richHTML(for: rendered) ?? rendered.html
        if let html = enrichedHTML {
            item.setString(html, forType: .html)
        }
        if let rtfData = rendered.rtfData ?? enrichedHTML.flatMap(rtfData(fromHTML:)) {
            item.setData(rtfData, forType: .rtf)
        }
        if rendered.contentSegments.count == 1, case .image(let asset) = rendered.contentSegments[0], let data = SnippetAssetStore.data(for: asset) {
            item.setData(data, forType: NSPasteboard.PasteboardType(asset.mediaType))
        }
        pasteboard.writeObjects([item])
        return pasteboardOwner
    }

    private func richHTML(for rendered: RenderedInsertion) -> String? {
        guard rendered.contentSegments.contains(where: { if case .image = $0 { true } else { false } }) else { return nil }
        let body = rendered.contentSegments.compactMap { segment -> String? in
            switch segment {
            case .text(let value):
                return value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                    .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\n", with: "<br>")
            case .image(let asset):
                guard let data = SnippetAssetStore.data(for: asset) else { return nil }
                let alt = asset.accessibilityDescription.replacingOccurrences(of: "\"", with: "&quot;")
                return "<img src=\"data:\(asset.mediaType);base64,\(data.base64EncodedString())\" alt=\"\(alt)\">"
            }
        }.joined()
        return "<!doctype html><html><body>\(body)</body></html>"
    }

    private func rtfData(fromHTML html: String) -> Data? {
        guard let data = html.data(using: .utf8),
              let attributed = try? NSAttributedString(
                data: data,
                options: [
                    .documentType: NSAttributedString.DocumentType.html,
                    .characterEncoding: String.Encoding.utf8.rawValue
                ],
                documentAttributes: nil
              )
        else {
            return nil
        }

        return try? attributed.data(
            from: NSRange(location: 0, length: attributed.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
    }

    private func postKey(
        keyCode: CGKeyCode,
        source: CGEventSource,
        flags: CGEventFlags = []
    ) {
        let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        down?.flags = flags
        up?.flags = flags
        markSynthetic(down)
        markSynthetic(up)
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    /// Posts `string` as one Unicode key press, the way Type characters inserts text.
    private func postUnicode(_ string: String, source: CGEventSource) {
        let units = Array(string.utf16)
        guard !units.isEmpty else { return }
        let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
        units.withUnsafeBufferPointer { buffer in
            down?.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
            up?.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
        }
        // Held modifiers (for example from ⌥⌘Z) must not turn characters into shortcuts.
        down?.flags = []
        up?.flags = []
        markSynthetic(down)
        markSynthetic(up)
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    /// Types one character: Return and Tab as their keys, anything else as Unicode.
    private func postCharacter(_ character: Character, source: CGEventSource) {
        switch character {
        case "\n", "\r", "\r\n":
            postKey(keyCode: CGKeyCode(kVK_Return), source: source)
        case "\t":
            postKey(keyCode: CGKeyCode(kVK_Tab), source: source)
        default:
            postUnicode(String(character), source: source)
        }
    }

    /// Types a retyped delimiter after a paste.
    private func typeDelimiter(_ delimiter: String) {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        for character in delimiter {
            postCharacter(character, source: source)
        }
    }

    /// Types `text` one character at a time. Stops if another app comes to the front, and
    /// returns how many characters were typed.
    private func typeText(_ text: String, perCharacterDelay: Int, targetProcessIdentifier: pid_t?) async -> Int {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return 0 }
        let element = FocusedTextState.focusedElement()
        let generation = inputGeneration
        var typed = 0
        for character in text {
            guard !Task.isCancelled, generation == inputGeneration,
                  elementsMatch(FocusedTextState.focusedElement(), element) else { break }
            if let targetProcessIdentifier,
               NSWorkspace.shared.frontmostApplication?.processIdentifier != targetProcessIdentifier {
                break
            }
            postCharacter(character, source: source)
            typed += 1
            if perCharacterDelay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(perCharacterDelay) * 1_000_000)
            }
        }
        return typed
    }

    /// Deletes `count` characters that end `offset` characters before the caret, then puts the
    /// caret back. Used to remove a verified literal bypass character.
    private func deleteCharacters(_ count: Int, endingBeforeCaretBy offset: Int) {
        guard count > 0, let source = CGEventSource(stateID: .hidSystemState) else { return }
        for _ in 0..<offset {
            postKey(keyCode: CGKeyCode(kVK_LeftArrow), source: source)
        }
        for _ in 0..<count {
            postKey(keyCode: CGKeyCode(kVK_Delete), source: source)
        }
        for _ in 0..<offset {
            postKey(keyCode: CGKeyCode(kVK_RightArrow), source: source)
        }
    }

    /// Tags events Janus posts so its own monitor never treats them as typing.
    private func markSynthetic(_ event: CGEvent?) {
        event?.setIntegerValueField(.eventSourceUserData, value: janusSyntheticEventMarker)
    }

    private func eventFlags(for modifiers: [KeyMacroModifier]) -> CGEventFlags {
        modifiers.reduce(CGEventFlags()) { flags, modifier in
            switch modifier {
            case .command:
                return flags.union(.maskCommand)
            case .option:
                return flags.union(.maskAlternate)
            case .control:
                return flags.union(.maskControl)
            case .shift:
                return flags.union(.maskShift)
            case .function:
                return flags.union(.maskSecondaryFn)
            }
        }
    }

    private func keyCode(for key: String) -> CGKeyCode? {
        let normalized = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized.count == 1, let scalar = normalized.unicodeScalars.first {
            return letterOrNumberKeyCode(for: scalar)
        }

        let named: [String: Int] = [
            "tab": kVK_Tab,
            "enter": kVK_Return,
            "return": kVK_Return,
            "escape": kVK_Escape,
            "esc": kVK_Escape,
            "space": kVK_Space,
            "delete": kVK_Delete,
            "backspace": kVK_Delete,
            "forwarddelete": kVK_ForwardDelete,
            "left": kVK_LeftArrow,
            "leftarrow": kVK_LeftArrow,
            "right": kVK_RightArrow,
            "rightarrow": kVK_RightArrow,
            "up": kVK_UpArrow,
            "uparrow": kVK_UpArrow,
            "down": kVK_DownArrow,
            "downarrow": kVK_DownArrow,
            "home": kVK_Home,
            "end": kVK_End,
            "pageup": kVK_PageUp,
            "pagedown": kVK_PageDown,
            "f1": kVK_F1,
            "f2": kVK_F2,
            "f3": kVK_F3,
            "f4": kVK_F4,
            "f5": kVK_F5,
            "f6": kVK_F6,
            "f7": kVK_F7,
            "f8": kVK_F8,
            "f9": kVK_F9,
            "f10": kVK_F10,
            "f11": kVK_F11,
            "f12": kVK_F12
        ]
        return named[normalized].map(CGKeyCode.init)
    }

    private func letterOrNumberKeyCode(for scalar: Unicode.Scalar) -> CGKeyCode? {
        let keyCodes: [Unicode.Scalar: Int] = [
            "a": kVK_ANSI_A,
            "b": kVK_ANSI_B,
            "c": kVK_ANSI_C,
            "d": kVK_ANSI_D,
            "e": kVK_ANSI_E,
            "f": kVK_ANSI_F,
            "g": kVK_ANSI_G,
            "h": kVK_ANSI_H,
            "i": kVK_ANSI_I,
            "j": kVK_ANSI_J,
            "k": kVK_ANSI_K,
            "l": kVK_ANSI_L,
            "m": kVK_ANSI_M,
            "n": kVK_ANSI_N,
            "o": kVK_ANSI_O,
            "p": kVK_ANSI_P,
            "q": kVK_ANSI_Q,
            "r": kVK_ANSI_R,
            "s": kVK_ANSI_S,
            "t": kVK_ANSI_T,
            "u": kVK_ANSI_U,
            "v": kVK_ANSI_V,
            "w": kVK_ANSI_W,
            "x": kVK_ANSI_X,
            "y": kVK_ANSI_Y,
            "z": kVK_ANSI_Z,
            "0": kVK_ANSI_0,
            "1": kVK_ANSI_1,
            "2": kVK_ANSI_2,
            "3": kVK_ANSI_3,
            "4": kVK_ANSI_4,
            "5": kVK_ANSI_5,
            "6": kVK_ANSI_6,
            "7": kVK_ANSI_7,
            "8": kVK_ANSI_8,
            "9": kVK_ANSI_9
        ]
        return keyCodes[scalar].map(CGKeyCode.init)
    }

    func libraryDidChange() {
        // Invalidated by the store once per library revision, never by hashing content on keys.
        cachedMatcher = nil
        matcherBuiltAt = nil
        cachedNeedsWindowTitle = nil
    }

    func matcher(for library: JanusLibrary) -> CompiledSnippetMatcher {
        if let cachedMatcher,
           !matcherHasTimedCollections || Date().timeIntervalSince(matcherBuiltAt ?? .distantPast) < 60 {
            return cachedMatcher
        }
        let matcher = CompiledSnippetMatcher(library: library)
        cachedMatcher = matcher
        matcherBuiltAt = Date()
        matcherHasTimedCollections = library.manifest.smartCollections.contains { !($0.prefix ?? "").isEmpty }
        blockedTriggerIndex = [:]
        for snippet in library.snippets {
            for trigger in snippet.triggers where trigger.kind != .regex {
                let value = CompiledSnippetMatcher.effectiveTrigger(trigger, defaultPrefix: library.manifest.settings.defaultPrefix)
                guard !value.isEmpty else { continue }
                blockedTriggerIndex[value, default: []].append(snippet)
            }
        }
        blockedTriggerLengths = Set(blockedTriggerIndex.keys.map(\.count)).sorted(by: >)
        return matcher
    }

    private func needsWindowTitle(in library: JanusLibrary) -> Bool {
        if let cachedNeedsWindowTitle { return cachedNeedsWindowTitle }
        let needs = library.manifest.appRules.contains { $0.scope.windowTitleRegex != nil }
            || library.snippets.contains { $0.appScopes.contains { $0.windowTitleRegex != nil } }
        cachedNeedsWindowTitle = needs
        return needs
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

    private func emitMatch(_ match: MatchResult, focusedApplication: FocusedApplication?, message: String) {
        emit(
            kind: .matcherHit,
            message: message,
            snippetID: match.snippet.id,
            snippetTitle: match.snippet.title,
            trigger: match.matchedText,
            focusedApplication: focusedApplication
        )
    }

    private func emit(
        kind: ExpansionDiagnosticKind,
        severity: ExpansionDiagnosticSeverity = .info,
        message: String,
        snippetID: UUID? = nil,
        snippetTitle: String? = nil,
        trigger: String? = nil,
        focusedApplication: FocusedApplication? = nil
    ) {
        emit(ExpansionDiagnosticEvent(
            kind: kind,
            severity: severity,
            message: message,
            snippetID: snippetID,
            snippetTitle: snippetTitle,
            trigger: trigger,
            focusedApplication: focusedApplication
        ))
    }

    private func emit(_ event: ExpansionDiagnosticEvent) {
        diagnostics.append(event)
        diagnosticEvents = diagnostics.events
    }

    private func appendActionLog(_ log: ActionExecutionLog) {
        actionLogs.append(log)
        actionExecutionLogs = actionLogs.logs
    }

    private func blockedTriggerDiagnostic(
        buffer: String,
        library: JanusLibrary,
        focusedApplication: FocusedApplication?
    ) -> ExpansionDiagnosticEvent? {
        for length in blockedTriggerLengths where length <= buffer.count {
            let effective = String(buffer.suffix(length))
            for snippet in blockedTriggerIndex[effective] ?? [] {
                if snippet.trust != .trusted {
                    return ExpansionDiagnosticEvent(
                        kind: .trustDenied,
                        severity: .warning,
                        message: snippet.trust == .disabled
                            ? "\(snippet.title) is disabled. Enable it in the snippet inspector to expand \(effective)."
                            : "\(snippet.title) requires review. Open its inspector and trust the snippet to expand \(effective).",
                        snippetID: snippet.id,
                        snippetTitle: snippet.title,
                        trigger: effective,
                        focusedApplication: focusedApplication
                    )
                }

                if let reason = CompiledSnippetMatcher.scopeDenialReason(snippet: snippet, focusedApplication: focusedApplication) {
                    return ExpansionDiagnosticEvent(
                        kind: .appScopeMiss,
                        severity: .warning,
                        message: reason,
                        snippetID: snippet.id,
                        snippetTitle: snippet.title,
                        trigger: effective,
                        focusedApplication: focusedApplication
                    )
                }
            }
        }

        return nil
    }

    private var permissionSeverity: ExpansionDiagnosticSeverity {
        isInputMonitoringTrusted && isPostEventTrusted && isAccessibilityTrusted ? .info : .warning
    }

    private var permissionSummary: String {
        "Permissions: Accessibility \(isAccessibilityTrusted ? "granted" : "required"), Input Monitoring \(isInputMonitoringTrusted ? "granted" : "required"), Post Events \(isPostEventTrusted ? "granted" : "required")."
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
        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
            Task { @MainActor in
                service.resetInputTracking()
            }
        }
        return Unmanaged.passUnretained(event)
    }

    if isSyntheticJanusEvent(event) {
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

/// Tags key events Janus posts (`eventSourceUserData`), so its monitor ignores them.
private let janusSyntheticEventMarker: Int64 = 0x4A4E_5553 // 'JNUS'

private func isSyntheticJanusEvent(_ event: CGEvent?) -> Bool {
    event?.getIntegerValueField(.eventSourceUserData) == janusSyntheticEventMarker
}

/// Where a compatibility test for an app stands.
enum CompatibilityTestPhase: Equatable {
    case running
    case passed(String)
    case failed(String)
    case couldNotTest(String)

    var message: String? {
        switch self {
        case .running: nil
        case let .passed(message), let .failed(message), let .couldNotTest(message): message
        }
    }
}

private struct KeyboardInput: Sendable {
    var keyCode: UInt16
    var modifierFlagsRawValue: UInt
    var characters: String?
}

struct PendingExpansionForm: Identifiable {
    var id = UUID()
    var match: MatchResult
    var focusedApplication: FocusedApplication?
    var shouldDeleteTypedTrigger: Bool
    var prefersRichPaste: Bool
    var fields: [FormFieldDefinition]
}

private enum PasteboardPrivacy {
    static func accessDescription(for pasteboard: NSPasteboard) -> String {
        guard #available(macOS 15.4, *) else {
            return "Managed by macOS"
        }

        switch pasteboard.accessBehavior {
        case .default:
            return "Not requested"
        case .ask:
            return "Ask before reading"
        case .alwaysAllow:
            return "Always allowed"
        case .alwaysDeny:
            return "Denied"
        @unknown default:
            return "Unknown"
        }
    }

    static func allowsSnapshotRead(from pasteboard: NSPasteboard) -> Bool {
        guard #available(macOS 15.4, *) else {
            return true
        }
        return pasteboard.accessBehavior != .alwaysDeny
    }
}

private struct PasteboardSnapshot {
    private let items: [[NSPasteboard.PasteboardType: Data]]

    static func capture(from pasteboard: NSPasteboard) -> PasteboardSnapshot? {
        guard PasteboardPrivacy.allowsSnapshotRead(from: pasteboard) else {
            return nil
        }
        return PasteboardSnapshot(pasteboard: pasteboard)
    }

    private init(pasteboard: NSPasteboard) {
        items = pasteboard.pasteboardItems?.map { item in
            var values: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    values[type] = data
                }
            }
            return values
        } ?? []
    }

    func restore(to pasteboard: NSPasteboard, ifOwnedBy pasteboardOwner: String) {
        guard pasteboard.string(forType: .janusPasteboardOwner) == pasteboardOwner else {
            return
        }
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

private struct FocusedTextState {
    var textBeforeCaret: String
    var selectedLength: Int
    /// The text after the selection.
    var textAfterCaret: String = ""
    /// The field's whole value.
    var value: String = ""
    /// The caret (selection start) as a UTF-16 offset into `value`.
    var caretLocation: Int = 0
    /// The focused element, to confirm later reads come from the same field.
    var element: AXUIElement?

    static func selectedText() -> String? {
        guard let focusedElement = focusedElement() else { return nil }
        var selectedTextValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            focusedElement,
            kAXSelectedTextAttribute as CFString,
            &selectedTextValue
        ) == .success,
        let selectedText = selectedTextValue as? String,
        !selectedText.isEmpty
        else {
            return nil
        }
        return selectedText
    }

    static func current() -> FocusedTextState? {
        guard let focusedElement = focusedElement() else { return nil }
        return state(of: focusedElement)
    }

    /// The focused field of the app with `processIdentifier`, read without activating it.
    static func current(inProcess processIdentifier: pid_t) -> FocusedTextState? {
        let application = AXUIElementCreateApplication(processIdentifier)
        var focusedValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            application,
            kAXFocusedUIElementAttribute as CFString,
            &focusedValue
        ) == .success,
        let focusedValue,
        CFGetTypeID(focusedValue) == AXUIElementGetTypeID()
        else {
            return nil
        }
        return state(of: unsafeDowncast(focusedValue as AnyObject, to: AXUIElement.self))
    }

    private static func state(of focusedElement: AXUIElement) -> FocusedTextState? {
        let text = AccessibleEditorText.read(
            value: {
                var value: CFTypeRef?
                guard AXUIElementCopyAttributeValue(focusedElement, kAXValueAttribute as CFString, &value) == .success else { return nil }
                return value as? String
            },
            characterCount: {
                var value: CFTypeRef?
                guard AXUIElementCopyAttributeValue(focusedElement, kAXNumberOfCharactersAttribute as CFString, &value) == .success else { return nil }
                return (value as? NSNumber)?.intValue
            },
            textForRange: { range in
                var range = CFRange(location: range.location, length: range.length)
                guard let parameter = AXValueCreate(.cfRange, &range) else { return nil }
                var value: CFTypeRef?
                guard AXUIElementCopyParameterizedAttributeValue(focusedElement, kAXStringForRangeParameterizedAttribute as CFString, parameter, &value) == .success else { return nil }
                return value as? String
            }
        )
        var rangeValue: CFTypeRef?
        guard let text,
        AXUIElementCopyAttributeValue(
            focusedElement,
            kAXSelectedTextRangeAttribute as CFString,
            &rangeValue
        ) == .success,
        let rangeValue,
        CFGetTypeID(rangeValue) == AXValueGetTypeID()
        else {
            return nil
        }

        let axRange = unsafeDowncast(rangeValue as AnyObject, to: AXValue.self)
        var selectedRange = CFRange()
        guard AXValueGetValue(axRange, .cfRange, &selectedRange) else { return nil }

        let nsText = text as NSString
        guard selectedRange.location >= 0,
              selectedRange.length >= 0,
              selectedRange.location <= nsText.length,
              selectedRange.location + selectedRange.length <= nsText.length
        else {
            return nil
        }

        return FocusedTextState(
            textBeforeCaret: nsText.substring(to: selectedRange.location),
            selectedLength: selectedRange.length,
            textAfterCaret: nsText.substring(from: selectedRange.location + selectedRange.length),
            value: text,
            caretLocation: selectedRange.location,
            element: focusedElement
        )
    }

    static func focusedElement() -> AXUIElement? {
        let systemWideElement = AXUIElementCreateSystemWide()
        var focusedValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            systemWideElement,
            kAXFocusedUIElementAttribute as CFString,
            &focusedValue
        ) == .success,
        let focusedValue,
        CFGetTypeID(focusedValue) == AXUIElementGetTypeID()
        else {
            return nil
        }
        return unsafeDowncast(focusedValue as AnyObject, to: AXUIElement.self)
    }
}

extension FocusedApplication {
    func activate() {
        let applications = NSWorkspace.shared.runningApplications
        let application = bundleIdentifier.flatMap { bundleIdentifier in
            applications.first { $0.bundleIdentifier == bundleIdentifier }
        } ?? applications.first { $0.localizedName == processName }
        application?.activate(options: [])
    }

    static func current(includeWindowTitle: Bool = true) -> FocusedApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let applicationElement = AXUIElementCreateApplication(app.processIdentifier)
        var focusedWindow: CFTypeRef?
        var titleValue: CFTypeRef?
        var windowTitle: String?
        if includeWindowTitle, AXUIElementCopyAttributeValue(applicationElement, kAXFocusedWindowAttribute as CFString, &focusedWindow) == .success,
           let focusedWindow,
           CFGetTypeID(focusedWindow) == AXUIElementGetTypeID() {
            let windowElement = unsafeDowncast(focusedWindow as AnyObject, to: AXUIElement.self)
            if AXUIElementCopyAttributeValue(windowElement, kAXTitleAttribute as CFString, &titleValue) == .success {
                windowTitle = titleValue as? String
            }
        }
        return FocusedApplication(
            bundleIdentifier: app.bundleIdentifier,
            processName: app.localizedName ?? app.executableURL?.lastPathComponent ?? "Unknown",
            windowTitle: windowTitle
        )
    }
}

/// The three macOS privacy permissions Janus needs for text expansion.
enum MacPermission: String, CaseIterable, Sendable {
    case inputMonitoring
    case accessibility
    case postEvent

    var title: String {
        switch self {
        case .inputMonitoring: "Input Monitoring"
        case .accessibility: "Accessibility"
        case .postEvent: "Post Events"
        }
    }

    /// The System Settings pane where the user switches this permission on, most specific first.
    /// Post Events has no pane of its own: macOS lists it under Accessibility. On macOS 27.3 and
    /// later, Privacy_Accessibility opens "System & App Protection Override", where ordinary apps
    /// now get this access; the Accessibility page itself only lists assistive apps.
    var settingsURLs: [String] {
        switch self {
        case .inputMonitoring:
            [
                "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ListenEvent",
                "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent",
                "x-apple.systempreferences:com.apple.preference.security?Privacy"
            ]
        case .accessibility, .postEvent:
            [
                "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
                "x-apple.systempreferences:com.apple.preference.security?Privacy"
            ]
        }
    }
}
