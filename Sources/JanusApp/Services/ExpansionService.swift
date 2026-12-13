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
    @Published private var monitorState = ExpansionMonitorState.stopped
    var isMonitoring: Bool { monitorState.isRunning }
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
    private var monitorGeneration: UInt64 = 0
    private var hasCheckedAccess = false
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
    private(set) var matcherBuiltAt: Date?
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
    /// Returns the picker to present after a verified choice-group trigger removal.
    var choiceGroupCompletion: ((MatchResult, FocusedApplication?) -> ChoicePresentation?)?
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
        let starting = monitorState == .stopped
        if starting { monitorState = .awaitingPermission }
        refreshPermissionStatus(prompt: false, starting: starting)
        if permissionRefreshTask == nil { startPermissionRefreshTask() }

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
                    // A user can switch straight from System Settings to the editor.
                    self?.refreshPermissionStatus(prompt: false)
                    if self?.isMonitoring == true { self?.enableAccessibleTextIfNeeded() }
                }
            }
        }
    }

    private func installFallback() -> Bool {
        let generation = monitorGeneration
        eventMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            if event.type == .keyDown, isSyntheticJanusEvent(event.cgEvent) { return }
            Task { @MainActor in
                guard let self else { return }
                if event.type == .keyDown {
                    self.receive(event, from: .fallback, generation: generation)
                } else if self.monitorState == .fallback, self.monitorGeneration == generation {
                    self.resetInputTracking()
                }
            }
        }
        return eventMonitor != nil
    }

    private func removeFallback() {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
    }

    private func detachMonitors() {
        monitorGeneration &+= 1
        resetInputTracking()
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        if let eventTap {
            CFMachPortInvalidate(eventTap)
        }
        removeFallback()
        runLoopSource = nil
        eventTap = nil
        manualAccessibilityProcessIdentifiers.removeAll()
        manualAccessibilityLastFailure.removeAll()
    }

    func stop() {
        detachMonitors()
        if let workspaceActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceActivationObserver)
        }
        if let appActivationObserver {
            NotificationCenter.default.removeObserver(appActivationObserver)
        }
        workspaceActivationObserver = nil
        appActivationObserver = nil
        permissionRefreshTask?.cancel()
        permissionRefreshTask = nil
        monitorState = .stopped
        monitorSource = "None"
        lastExpansionStatus = "Expansion monitor stopped"
        emit(kind: .monitorFailed, severity: .warning, message: lastExpansionStatus)
    }

    func refreshPermissionStatus(prompt: Bool, starting: Bool = false) {
        if prompt {
            refreshPermissionStatus(prompt: false)
            // One at a time: each request may open its own System Settings pane.
            if let missing = MacPermission.allCases.first(where: { !isTrusted($0) }) {
                requestPermission(missing)
                return
            }
        }

        applyAccess(ExpansionAccess.current(), starting: starting)
    }

    private func applyAccess(_ access: ExpansionAccess, starting: Bool = false) {
        let changed = !hasCheckedAccess || access.accessibility != isAccessibilityTrusted
            || access.inputMonitoring != isInputMonitoringTrusted || access.postEvents != isPostEventTrusted
        if changed {
            hasCheckedAccess = true
            isAccessibilityTrusted = access.accessibility
            isInputMonitoringTrusted = access.inputMonitoring
            isPostEventTrusted = access.postEvents
        }
        let clipboard = PasteboardPrivacy.accessDescription(for: .general)
        if clipboard != pasteboardAccessDescription { pasteboardAccessDescription = clipboard }

        let previous: ExpansionMonitorState = starting ? .stopped : monitorState
        if let eventTap, !CFMachPortIsValid(eventTap) || !CGEvent.tapIsEnabled(tap: eventTap) {
            detachMonitors()
            monitorState = .awaitingPermission
        }
        let next = monitorState.reconciled(
            access: access,
            installTap: startEventTap,
            installFallback: installFallback,
            removeFallback: removeFallback,
            detach: detachMonitors
        )
        if next != monitorState { monitorState = next }
        if previous != next || changed {
            monitorSource = next.source
            if let missing = MacPermission.allCases.first(where: { !isTrusted($0) }) {
                lastExpansionStatus = "\(missing.title) permission required"
            } else if next.isRunning {
                lastExpansionStatus = "Expansion monitor is running"
            } else if next == .awaitingPermission {
                lastExpansionStatus = "Expansion monitor could not start. Retrying."
            }
            emit(kind: .permissionChanged, severity: permissionSeverity, message: permissionSummary)
            if next != previous {
                emit(kind: next.isRunning ? .monitorStarted : .monitorFailed,
                     severity: next.isRunning ? .info : .warning, message: lastExpansionStatus)
            }
        }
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

    private func startEventTap() -> Bool {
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
            return false
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return false
        }

        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        guard CGEvent.tapIsEnabled(tap: tap) else {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFMachPortInvalidate(tap)
            return false
        }
        eventTap = tap
        runLoopSource = source
        return true
    }

    // The tap runs on the main run loop. Do IPC outside its callback and
    // discard queued events when the listener has since been detached.
    fileprivate func enqueueTapEvent(_ event: NSEvent) {
        let generation = monitorGeneration
        Task { @MainActor [weak self] in
            self?.receive(event, from: .eventTap, generation: generation)
        }
    }

    fileprivate func resetInputTracking() {
        inputGeneration &+= 1
        buffer = ""
        bufferApplicationKey = nil
        lastBufferedInputAt = nil
    }

    private func receive(_ event: NSEvent, from listener: ExpansionMonitorState, generation: UInt64) {
        guard monitorState.admit(from: listener, generation: generation, currentGeneration: monitorGeneration,
                                 access: ExpansionAccess.current, denied: { self.applyAccess($0) }) else { return }
        guard !IsSecureEventInputEnabled(), FocusedTextState.focusedElement() != nil else {
            resetInputTracking()
            return
        }
        handle(KeyboardInput(
            keyCode: event.keyCode,
            modifierFlagsRawValue: event.modifierFlags.rawValue,
            characters: event.characters
        ), source: listener.source)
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

        // Recheck at the transaction boundary even if the periodic refresh hasn't fired.
        let access = ExpansionAccess.current()
        guard access.allowsExpansion else {
            applyAccess(access)
            resetInputTracking()
            return
        }
        if let picker = choiceGroupCompletion?(match, focusedApplication) {
            lastExpansionStatus = "Matched \(match.matchedText). Verifying the trigger before showing choices."
            emitMatch(match, focusedApplication: focusedApplication, message: lastExpansionStatus)
            isExpanding = true
            withVerifiedInsertionTarget(triggerText: match.typedText, shouldDelete: true, focusedApplication: focusedApplication,
                                        eligible: picker.isEligible) { _, _ in
                guard picker.isEligible() else {
                    self.cancelInsertion(
                        "The trigger was removed, but the choice group became unavailable. The picker did not open.",
                        match: match, application: focusedApplication
                    )
                    return
                }
                self.isExpanding = false
                self.resetInputTracking()
                picker.open()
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
        let commitDelay = EditorInsertionPolicy(focusedApplication).commitDelay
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

    static let actionOutputWarning = "The action already ran. Its output could not be confirmed. Check the result before retrying."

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

            let execute: @MainActor @Sendable () -> Void = { [weak self] in
                guard let self else { return }
                let generation = self.inputGeneration
                let process = NSWorkspace.shared.frontmostApplication?.processIdentifier
                let element = FocusedTextState.focusedElement()
                let matchesTarget: @MainActor () -> Bool = {
                    generation == self.inputGeneration
                        && process == NSWorkspace.shared.frontmostApplication?.processIdentifier
                        && self.elementsMatch(FocusedTextState.focusedElement(), element)
                }
                Task {
                    guard matchesTarget() else {
                        self.cancelInsertion("Action did not run because the target changed.", match: match, application: focusedApplication)
                        return
                    }
                    let record = await Task.detached(priority: .userInitiated) {
                        ActionExecutionService.executeWithLog(request)
                    }.value
                    self.appendActionLog(record.log)

                    if record.result.status == .succeeded, let rendered = record.renderedInsertion {
                        guard matchesTarget() else {
                            self.cancelInsertion(Self.actionOutputWarning, match: match, application: focusedApplication)
                            return
                        }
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
            }
            if shouldDeleteTypedTrigger {
                withVerifiedInsertionTarget(triggerText: match.typedText, shouldDelete: true,
                                            focusedApplication: focusedApplication, settleDelay: 0,
                                            verifyOnly: true) { _, _ in execute() }
            } else {
                execute()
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

    private func cancelInsertion(_ message: String, match: MatchResult, application: FocusedApplication?) {
        resetInputTracking()
        isExpanding = false
        lastExpansionStatus = message
        emit(kind: .actionDenied, severity: .warning, message: message, snippetID: match.snippet.id,
             trigger: match.matchedText, focusedApplication: application)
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
            withVerifiedInsertionTarget(
                triggerText: removedText,
                shouldDelete: shouldDeleteTypedTrigger,
                focusedApplication: focusedApplication,
                actionCompleted: match.snippet.insertionMode == .action
            ) { _, _ in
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
        let policy = EditorInsertionPolicy(focusedApplication)
        let actionCompleted = match.snippet.insertionMode == .action

        withVerifiedInsertionTarget(
            triggerText: removedText,
            shouldDelete: shouldDeleteTypedTrigger,
            focusedApplication: focusedApplication,
            replaceBySelection: true,
            settleDelay: plan.pasteSettleDelay,
            actionCompleted: actionCompleted
        ) { window, revalidate in
            let targetProcessIdentifier = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let fieldBefore = FocusedTextState.current(preferRange: policy.asynchronous, window: window)
            let cursorElement = FocusedTextState.focusedElement()
            let cursorGeneration = self.inputGeneration
            let secureInputActive = IsSecureEventInputEnabled()
            let failure = actionCompleted ? Self.actionOutputWarning : "Paste canceled because the editor or clipboard changed."
            let payload = self.pasteItem(rendered, prefersRichPaste: pastesRichText)
            let changeCount = pasteboard.changeCount
            let savedPasteboard = PasteboardSnapshot.capture(from: pasteboard)
            guard (window == nil || fieldBefore != nil), revalidate(), pasteboard.changeCount == changeCount else {
                self.cancelInsertion(failure, match: match, application: focusedApplication)
                return
            }
            pasteboard.clearContents()
            let pasteboardOwner = payload.owner
            guard pasteboard.writeObjects([payload.item]),
                  pasteboard.string(forType: .janusPasteboardOwner) == pasteboardOwner, revalidate() else {
                savedPasteboard?.restore(to: pasteboard, ifOwnedBy: pasteboardOwner)
                self.cancelInsertion(failure, match: match, application: focusedApplication)
                return
            }
            let pasteInterval = self.performanceSignposter.beginInterval("Paste Expansion")
            self.postPasteShortcut()
            self.emit(
                kind: .pasteStarted,
                message: "Paste started for \(match.snippet.title).",
                snippetID: match.snippet.id,
                snippetTitle: match.snippet.title,
                trigger: match.matchedText,
                focusedApplication: focusedApplication
            )

            let moveLeftCount = self.caretMoveLeftCount(for: insertion, retypedDelimiter: retypedDelimiter)
            if (retypedDelimiter != nil || moveLeftCount > 0), let fieldBefore, let cursorElement {
                let expected = PasteFollowUp(prefix: fieldBefore.textBeforeCaret + insertion.text,
                                             suffix: fieldBefore.textAfterCaret)
                Task { @MainActor in
                    let deadline = ContinuousClock.now.advanced(by: policy.verificationTimeout)
                    var sentDelimiter = false
                    var followUpWindow = window?.replacing(fieldBefore.selectedLength, with: insertion.text.utf16.count)
                    while ContinuousClock.now < deadline {
                        do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
                        guard self.inputGeneration == cursorGeneration,
                              (!shouldDeleteTypedTrigger || (self.isMonitoring && ExpansionAccess.current().allowsExpansion)),
                              NSWorkspace.shared.frontmostApplication?.processIdentifier == targetProcessIdentifier,
                              self.elementsMatch(FocusedTextState.focusedElement(), cursorElement),
                              window == nil || followUpWindow != nil else { return }
                        // The paste can be queued while AX still reports the pre-paste length.
                        guard let current = FocusedTextState.current(preferRange: policy.asynchronous,
                                                                    window: followUpWindow) else { continue }
                        guard self.elementsMatch(current.element, cursorElement) else { return }
                        let target = sentDelimiter
                            ? PasteFollowUp(prefix: expected.prefix + (retypedDelimiter ?? ""), suffix: expected.suffix)
                            : expected
                        guard target.confirmed(beforeCaret: current.textBeforeCaret, afterCaret: current.textAfterCaret,
                                               selectedLength: current.selectedLength) else { continue }
                        if !sentDelimiter, let retypedDelimiter {
                            self.typeDelimiter(retypedDelimiter)
                            followUpWindow = followUpWindow?.replacing(0, with: retypedDelimiter.utf16.count)
                            sentDelimiter = true
                            if moveLeftCount > 0 { continue }
                        }
                        if moveLeftCount > 0 { self.postLeftArrows(count: moveLeftCount) }
                        return
                    }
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
                    ? (actionCompleted ? Self.actionOutputWarning : "\(focusedApplication?.processName ?? "The app") didn’t accept the paste")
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
              // An ignored paste leaves the original extent unchanged. Compare
              // the same coordinates even if the editor now exposes its full value.
              let fieldAfter = FocusedTextState.current(preferRange: fieldBefore.window != nil,
                                                         window: fieldBefore.window),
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

        withVerifiedInsertionTarget(
            triggerText: shouldDeleteTypedTrigger ? match.typedText : match.matchedText,
            shouldDelete: shouldDeleteTypedTrigger,
            focusedApplication: focusedApplication
        ) { _, _ in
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
        EditorInsertionPolicy(application).asynchronous ? 1.5 : 0.75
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

    /// A paste can replace an exact selection in one editor operation. Choices, macros
    /// and typed insertions require actual removal before their completion may run.
    private func withVerifiedInsertionTarget(
        triggerText: String,
        shouldDelete: Bool,
        focusedApplication: FocusedApplication?,
        replaceBySelection: Bool = false,
        settleDelay: TimeInterval = 0.035,
        verifyOnly: Bool = false,
        actionCompleted: Bool = false,
        eligible: @escaping @MainActor @Sendable () -> Bool = { true },
        operation: @escaping @MainActor @Sendable (_ window: EditorTextWindow?, _ revalidate: @MainActor () -> Bool) -> Void
    ) {
        let process = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let element = FocusedTextState.focusedElement()
        let generation = inputGeneration
        let policy = EditorInsertionPolicy(focusedApplication)
        let trigger = InsertionTextTransform.normalizedLineBreaks(triggerText)
        let localTrigger = policy.asynchronous ? trigger : nil
        let initial = shouldDelete ? FocusedTextState.current(preferRange: policy.asynchronous, trigger: localTrigger) : nil
        let prefix = initial.map { InsertionTextTransform.normalizedLineBreaks($0.textBeforeCaret) }
        var expectedPrefix = prefix.flatMap { $0.hasSuffix(trigger) ? $0 : nil }
        // An early AX read may still be missing the final character. Bind the
        // absolute coordinates only after seeing the whole trigger.
        var window = expectedPrefix == nil ? nil : initial?.window
        var verified: FocusedTextState?
        var selection: TriggerSelection?
        var pendingRemoval: TriggerSelection?
        var stage = shouldDelete ? "before trigger removal" : "before insertion"
        var reason = "the transaction was interrupted"

        let stillFocused: @MainActor () -> Bool = {
            self.inputGeneration == generation
                && process == NSWorkspace.shared.frontmostApplication?.processIdentifier
                && self.focusedApplicationMatches(focusedApplication, FocusedApplication.current(includeWindowTitle: false))
        }
        let targetDecision: @MainActor () -> InsertionTargetDecision = {
            guard stillFocused() else { return .cancel("focus or input changed") }
            guard shouldDelete else {
                return self.elementsMatch(FocusedTextState.focusedElement(), element) ? .ready : .cancel("focus moved")
            }
            guard let element, self.isMonitoring else { return .cancel("monitor or target unavailable") }
            var readFailure = "the editor's text could not be read"
            let state = FocusedTextState.current(preferRange: policy.asynchronous, trigger: localTrigger,
                                                window: window, onFailure: { readFailure = $0 })
            guard self.elementsMatch(state?.element ?? FocusedTextState.focusedElement(), element) else {
                return .cancel("focus moved to another field")
            }
            guard let state else { return .wait(readFailure) }
            if let pendingRemoval {
                return pendingRemoval.removalDecision(
                    value: state.value, caret: state.caretLocation, selectedLength: state.selectedLength
                )
            }
            let decision = InsertionTargetDecision.verify(
                trigger: trigger,
                beforeCaret: InsertionTextTransform.normalizedLineBreaks(state.textBeforeCaret),
                selectedLength: state.selectedLength,
                expectedPrefix: expectedPrefix,
                sameElement: true
            )
            if decision == .ready { window = state.window }
            verified = decision == .ready ? state : nil
            return decision
        }
        let cancel: @MainActor () -> Void = {
            self.resetInputTracking()
            self.isExpanding = false
            var message = "Expansion canceled \(stage) because \(reason)."
            if policy.asynchronous || reason == "the editor's text could not be read" {
                message += " Check the editor’s screen reader support or use Quick Insert."
            }
            if actionCompleted { message = Self.actionOutputWarning + " " + message }
            if verifyOnly { message = "Action did not run. " + message }
            self.lastExpansionStatus = message
            self.emit(kind: .actionDenied, severity: .warning, message: message, trigger: triggerText, focusedApplication: focusedApplication)
        }
        Task { @MainActor in
            await VerifiedInsertionTransaction.perform(
                commitDelay: .seconds(shouldDelete ? policy.verificationDelay(
                    replacingSelection: replaceBySelection, settleDelay: settleDelay
                ) : 0),
                settleDelay: .seconds(settleDelay),
                settleTimeout: shouldDelete ? policy.verificationTimeout : .zero,
                targetDecision: {
                    let decision = targetDecision()
                    switch decision {
                    case .wait(let detail), .cancel(let detail): reason = detail
                    case .ready: reason = "the transaction was interrupted"
                    }
                    return decision
                },
                verifyAndDelete: {
                    guard shouldDelete else { return true }
                    guard ExpansionAccess.current().allowsExpansion else {
                        reason = "permission changed"
                        return false
                    }
                    // The permission query can block. Confirm the current field again
                    // before the first mutation and bind it to the previously read caret.
                    guard let previous = verified, !trigger.isEmpty else { return false }
                    expectedPrefix = InsertionTextTransform.normalizedLineBreaks(previous.textBeforeCaret)
                    guard targetDecision() == .ready, let verified else {
                        reason = "the editor changed during verification"
                        return false
                    }
                    guard let span = TriggerSelection(value: verified.value, caret: verified.caretLocation, trigger: trigger) else {
                        reason = "the trigger range could not be verified"
                        return false
                    }
                    guard eligible() else {
                        reason = "the choice group is no longer available"
                        return false
                    }
                    if verifyOnly { return true }
                    let selectable = verified.canSelectText
                    if replaceBySelection, selectable {
                        // Leave the trigger untouched during the configured delay. A caret
                        // change during that wait cancels without removing any text.
                        stage = "before replacing the trigger"
                        selection = span
                        return true
                    }
                    if selectable {
                        guard verified.selectAndConfirm(span, preferRange: policy.asynchronous), stillFocused() else {
                            reason = "the editor did not confirm the exact trigger selection"
                            return false
                        }
                    }
                    if let previousWindow = window {
                        guard let after = previousWindow.removing(span.range.length) else { return false }
                        window = after
                    }
                    pendingRemoval = span
                    stage = "after requesting trigger removal"
                    self.deleteTypedTrigger(characterCount: selectable ? 1 : triggerText.count)
                    return true
                },
                insert: {
                    if shouldDelete && !ExpansionAccess.current().allowsExpansion {
                        reason = "permission changed"
                        cancel()
                        return
                    }
                    // The final permission read can block too. Never open the picker or
                    // send input on the strength of the field read before that call.
                    if shouldDelete && targetDecision() != .ready {
                        reason = "the editor changed before completion"
                        cancel()
                        return
                    }
                    if let selection {
                        guard let verified, verified.selectAndConfirm(selection, preferRange: policy.asynchronous),
                              stillFocused() else {
                            reason = "the editor did not confirm the exact trigger selection"
                            cancel()
                            return
                        }
                    }
                    operation(window) {
                        guard !shouldDelete || ExpansionAccess.current().allowsExpansion,
                              stillFocused(), self.elementsMatch(FocusedTextState.focusedElement(), element) else { return false }
                        if let selection {
                            guard let current = FocusedTextState.current(preferRange: policy.asynchronous, window: window),
                                  self.elementsMatch(current.element, element) else { return false }
                            return selection.matches(value: current.value,
                                selection: NSRange(location: current.caretLocation, length: current.selectedLength))
                        }
                        return targetDecision() == .ready
                    }
                },
                cancel: cancel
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
        let payload = pasteItem(rendered, prefersRichPaste: prefersRichPaste)
        pasteboard.writeObjects([payload.item])
        return payload.owner
    }

    private func pasteItem(_ rendered: RenderedInsertion, prefersRichPaste: Bool) -> (item: NSPasteboardItem, owner: String) {
        let pasteboardOwner = UUID().uuidString
        let item = NSPasteboardItem()
        item.setString(rendered.text, forType: .string)
        item.setString(pasteboardOwner, forType: .janusPasteboardOwner)
        guard prefersRichPaste else { return (item, pasteboardOwner) }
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
        return (item, pasteboardOwner)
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
        matcherHasTimedCollections = SmartCollectionService.matcherDependsOnTime(in: library.manifest.smartCollections)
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
        guard monitorState != .stopped else { return }
        permissionRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                self?.refreshPermissionStatus(prompt: false)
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
}

private let expansionEventTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else {
        return Unmanaged.passUnretained(event)
    }

    let service = Unmanaged<ExpansionService>.fromOpaque(userInfo).takeUnretainedValue()

    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        Task { @MainActor in
            service.refreshPermissionStatus(prompt: false)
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

    // This callback runs exclusively on CFRunLoopGetMain(). Hand off an
    // independent copy, never the event that Core Graphics will keep using.
    if let copy = event.copy() {
        nonisolated(unsafe) let owned = copy
        MainActor.assumeIsolated {
            if let key = NSEvent(cgEvent: owned) { service.enqueueTapEvent(key) }
        }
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
    /// The whole field unless a typed-trigger check requested a bounded range.
    var value: String = ""
    var window: EditorTextWindow?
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

    var canSelectText: Bool {
        guard let element else { return false }
        var writable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, kAXSelectedTextRangeAttribute as CFString, &writable) == .success
            && writable.boolValue
    }

    func selectAndConfirm(_ selection: TriggerSelection, preferRange: Bool) -> Bool {
        guard let element, selection.canSelect(value: value, caret: caretLocation, selectedLength: selectedLength) else {
            return false
        }
        var range = CFRange(location: (window?.range.location ?? 0) + selection.range.location,
                            length: selection.range.length)
        guard let rangeValue = AXValueCreate(.cfRange, &range),
              AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, rangeValue) == .success,
              let after = Self.current(preferRange: preferRange, window: window), let current = after.element,
              CFEqual(element, current) else { return false }
        return selection.matches(value: after.value, selection: NSRange(location: after.caretLocation, length: after.selectedLength))
    }

    static func current(preferRange: Bool = false, trigger: String? = nil, window: EditorTextWindow? = nil,
                        onFailure: (String) -> Void = { _ in }) -> FocusedTextState? {
        guard let focusedElement = focusedElement() else { return nil }
        return state(of: focusedElement, preferRange: preferRange, trigger: trigger, window: window, onFailure: onFailure)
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

    private static func state(of focusedElement: AXUIElement, preferRange: Bool = false, trigger: String? = nil,
                              window: EditorTextWindow? = nil, onFailure: (String) -> Void = { _ in }) -> FocusedTextState? {
        func attribute(_ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(focusedElement, name as CFString, &value) == .success else { return nil }
            return value
        }
        func textForRange(_ range: NSRange) -> String? {
            var range = CFRange(location: range.location, length: range.length)
            guard let parameter = AXValueCreate(.cfRange, &range) else { return nil }
            var value: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(focusedElement, kAXStringForRangeParameterizedAttribute as CFString,
                                                         parameter, &value) == .success,
               let text = value as? String, text.utf16.count == range.length { return text }
            // Some web text controls implement only the attributed range API.
            guard preferRange, range.length <= 65_536,
                  AXUIElementCopyParameterizedAttributeValue(focusedElement, kAXAttributedStringForRangeParameterizedAttribute as CFString,
                                                             parameter, &value) == .success else { return nil }
            return (value as? NSAttributedString)?.string
        }
        func selection() -> CFRange? {
            func decode(_ value: CFTypeRef?) -> CFRange? {
                guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
                var range = CFRange()
                let ax = unsafeDowncast(value as AnyObject, to: AXValue.self)
                guard AXValueGetValue(ax, .cfRange, &range), range.location >= 0, range.length >= 0 else { return nil }
                return range
            }
            if preferRange, let ranges = attribute(kAXSelectedTextRangesAttribute) as? [AnyObject], !ranges.isEmpty {
                guard ranges.count == 1 else { return nil }
                if let range = decode(ranges.first) { return range }
            }
            return decode(attribute(kAXSelectedTextRangeAttribute))
        }
        func count() -> Int? { (attribute(kAXNumberOfCharactersAttribute) as? NSNumber)?.intValue }
        guard let selectedRange = selection() else {
            onFailure("the editor did not expose a single caret range")
            return nil
        }
        func localState(_ window: EditorTextWindow) -> FocusedTextState? {
            let original = NSRange(location: selectedRange.location, length: selectedRange.length)
            guard let value = window.read(selection: original, count: count, selected: {
                selection().map { NSRange(location: $0.location, length: $0.length) }
            }, text: textForRange) else {
                onFailure("the text or caret range near the trigger could not be confirmed")
                return nil
            }
            let local = NSRange(location: original.location - window.range.location, length: original.length)
            return FocusedTextState(textBeforeCaret: (value as NSString).substring(to: local.location),
                                    selectedLength: local.length,
                                    textAfterCaret: (value as NSString).substring(from: NSMaxRange(local)),
                                    value: value, window: window, caretLocation: local.location, element: focusedElement)
        }
        if let window { return localState(window) }
        let full = AccessibleEditorText.read(
            preferRange: preferRange, value: { attribute(kAXValueAttribute) as? String },
            characterCount: count, textForRange: textForRange
        )
        let text: String
        if let full {
            text = full
        } else if preferRange, let length = count(),
                  let split = AccessibleEditorText.readAroundCaret(caret: selectedRange.location, count: length,
                                                                 textForRange: textForRange),
                  count() == length {
            text = split
        } else if let trigger, selectedRange.length == 0, let length = count(),
                  let local = EditorTextWindow(caret: selectedRange.location, documentLength: length,
                                               triggerLength: trigger.utf16.count) {
            return localState(local)
        } else {
            onFailure("the editor did not expose a complete text value or usable text range")
            return nil
        }
        if preferRange {
            guard let current = selection(), current.location == selectedRange.location,
                  current.length == selectedRange.length else {
                onFailure("the caret range changed during the editor read")
                return nil
            }
        }

        let nsText = text as NSString
        guard selectedRange.location >= 0,
              selectedRange.length >= 0,
              selectedRange.location <= nsText.length,
              selectedRange.length <= nsText.length - selectedRange.location
        else {
            onFailure("the editor caret range was outside its text")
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
