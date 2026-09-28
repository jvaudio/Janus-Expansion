import AppKit
import ApplicationServices
import Carbon.HIToolbox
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

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var eventMonitor: Any?
    private var workspaceActivationObserver: NSObjectProtocol?
    private var permissionRefreshTask: Task<Void, Never>?
    private var buffer = ""
    private var bufferApplicationKey: String?
    private var lastBufferedInputAt: Date?
    private var lastGlobalAppRuleDenialKey: String?
    private var isExpanding = false
    private var libraryProvider: (() -> JanusLibrary)?
    private var cachedMatcher: CompiledSnippetMatcher?
    private var cachedMatcherSignature: Int?
    private var diagnostics = ExpansionDiagnosticBuffer(capacity: 120)
    private var actionLogs = ActionExecutionLogBuffer(capacity: 80)
    private let performanceSignposter = OSSignposter(
        subsystem: "com.janusapp.Janus",
        category: "Expansion"
    )
    var onPendingFormRequestChanged: (() -> Void)?
    var onUsageEvent: ((SnippetUsageEvent) -> Void)?
    private let maxBufferLength = 128

    deinit {
        permissionRefreshTask?.cancel()
    }

    func start(libraryProvider: @escaping () -> JanusLibrary) {
        self.libraryProvider = libraryProvider
        refreshPermissionStatus(prompt: false)

        if workspaceActivationObserver == nil {
            workspaceActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.resetInputTracking()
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
        runLoopSource = nil
        eventTap = nil
        eventMonitor = nil
        workspaceActivationObserver = nil
        permissionRefreshTask?.cancel()
        permissionRefreshTask = nil
        isMonitoring = false
        monitorSource = "None"
        resetInputTracking()
        lastExpansionStatus = "Expansion monitor stopped"
        emit(kind: .monitorFailed, severity: .warning, message: lastExpansionStatus)
    }

    func refreshPermissionStatus(prompt: Bool) {
        let options = prompt
            ? ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            : nil
        isAccessibilityTrusted = AXIsProcessTrustedWithOptions(options)
        isInputMonitoringTrusted = CGPreflightListenEventAccess()
        isPostEventTrusted = CGPreflightPostEventAccess()
        pasteboardAccessDescription = PasteboardPrivacy.accessDescription(for: .general)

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
        emit(kind: .permissionChanged, severity: permissionSeverity, message: permissionSummary)
    }

    func reconfigure() {
        resetInputTracking()
        cachedMatcher = nil
        cachedMatcherSignature = nil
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

        guard let match = matcher.match(buffer: triggerText, focusedApplication: focusedApplication) else {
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
        guard !isExpanding else { return }

        guard let library = libraryProvider?(), library.manifest.settings.expansionEnabled else {
            resetInputTracking()
            return
        }

        let focusedApplication = FocusedApplication.current()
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
        let matchedSnippet = matcher.match(buffer: buffer, focusedApplication: focusedApplication)
        performanceSignposter.endInterval("Match Snippet", matchInterval)

        guard let match = matchedSnippet else {
            if let blocked = blockedTriggerDiagnostic(buffer: buffer, library: library, focusedApplication: focusedApplication) {
                emit(blocked)
            } else {
                emit(kind: .matcherMiss, message: "No trusted snippet matched the current buffer.", focusedApplication: focusedApplication)
            }
            return
        }

        lastExpansionStatus = "Matched \(match.matchedText); expanding \(match.snippet.title)"
        emitMatch(match, focusedApplication: focusedApplication, message: lastExpansionStatus)
        expand(match, focusedApplication: focusedApplication, shouldDeleteTypedTrigger: true, prefersRichPaste: library.manifest.settings.richPasteEnabled)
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
        let renderInterval = performanceSignposter.beginInterval("Render Snippet")
        let rendered = ExpansionRenderer.render(
            snippet: match.snippet,
            context: ExpansionContext(
                focusedApplication: focusedApplication,
                clipboardText: clipboardTextIfRequired(
                    by: match.snippet,
                    library: library,
                    pasteboard: pasteboard
                ),
                pasteMode: prefersRichPaste && match.snippet.insertionMode == .richText ? .richText : .plainText,
                mockedValues: mockedValues,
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
                    .filter { rendered.requiredFormIDs.contains($0.id) }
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

        paste(
            rendered,
            match: match,
            focusedApplication: focusedApplication,
            shouldDeleteTypedTrigger: shouldDeleteTypedTrigger,
            prefersRichPaste: prefersRichPaste,
            completionStatus: "Expanded \(match.matchedText) -> \(match.snippet.title)"
        )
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
        let insertion = rendered.normalizedInsertion
        let pasteboard = NSPasteboard.general
        let savedPasteboard = PasteboardSnapshot.capture(from: pasteboard)

        afterRemovingTypedTrigger(
            triggerText: match.matchedText,
            shouldDelete: shouldDeleteTypedTrigger,
            focusedApplication: focusedApplication
        ) {
            let pasteInterval = self.performanceSignposter.beginInterval("Paste Expansion")
            pasteboard.clearContents()
            let pasteboardOwner = self.write(rendered, to: pasteboard, prefersRichPaste: prefersRichPaste)
            self.emit(
                kind: .pasteStarted,
                message: "Paste started for \(match.snippet.title).",
                snippetID: match.snippet.id,
                snippetTitle: match.snippet.title,
                trigger: match.matchedText,
                focusedApplication: focusedApplication
            )
            self.postPasteShortcut()

            let moveLeftCount = max(0, insertion.text.count - (insertion.cursorOffset ?? insertion.text.count))
            if moveLeftCount > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    self.postLeftArrows(count: moveLeftCount)
                }
            }

            let restoreDelay = self.pasteboardRestoreDelay(for: focusedApplication)
            DispatchQueue.main.asyncAfter(deadline: .now() + restoreDelay) {
                savedPasteboard?.restore(to: pasteboard, ifOwnedBy: pasteboardOwner)
                self.performanceSignposter.endInterval("Paste Expansion", pasteInterval)
                self.buffer = ""
                self.isExpanding = false
                self.lastExpansionStatus = completionStatus
                self.emit(
                    kind: .pasteboardRestored,
                    message: "Pasteboard restored after expanding \(match.snippet.title).",
                    snippetID: match.snippet.id,
                    snippetTitle: match.snippet.title,
                    trigger: match.matchedText,
                    focusedApplication: focusedApplication
                )
                self.emit(
                    kind: .pasteCompleted,
                    message: self.lastExpansionStatus,
                    snippetID: match.snippet.id,
                    snippetTitle: match.snippet.title,
                    trigger: match.matchedText,
                    focusedApplication: focusedApplication
                )
                self.onUsageEvent?(SnippetUsageEvent(
                    snippetID: match.snippet.id,
                    kind: .expanded,
                    focusedApplication: focusedApplication,
                    insertedCharacterCount: insertion.text.count
                ))
            }
        }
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
            triggerText: match.matchedText,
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
        operation: @escaping @MainActor @Sendable () -> Void
    ) {
        let removeAndContinue: @MainActor @Sendable () -> Void = {
            if shouldDelete {
                guard self.canSafelyRemoveTypedTrigger(
                    triggerText,
                    from: focusedApplication
                ) else {
                    self.resetInputTracking()
                    self.isExpanding = false
                    self.lastExpansionStatus = "Expansion canceled because the trigger or caret moved."
                    self.emit(
                        kind: .actionDenied,
                        severity: .warning,
                        message: self.lastExpansionStatus,
                        trigger: triggerText,
                        focusedApplication: focusedApplication
                    )
                    return
                }
                self.deleteTypedTrigger(characterCount: triggerText.count)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.035, execute: operation)
        }

        let commitDelay = shouldDelete ? triggerCommitDelay(for: focusedApplication) : 0
        guard commitDelay > 0 else {
            removeAndContinue()
            return
        }

        // Electron-backed editors can report a key event before their renderer has
        // committed it. Deleting immediately can therefore cross a line boundary
        // while the trigger is still pending in the renderer's input queue.
        DispatchQueue.main.asyncAfter(deadline: .now() + commitDelay, execute: removeAndContinue)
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

        return textState.selectedLength == 0 && textState.textBeforeCaret.hasSuffix(triggerText)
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
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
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
        for snippet in library.snippets {
            for trigger in snippet.triggers {
                let effective = CompiledSnippetMatcher.effectiveTrigger(
                    trigger,
                    defaultPrefix: library.manifest.settings.defaultPrefix
                )
                guard buffer.hasSuffix(effective) else { continue }

                if snippet.trust != .trusted {
                    return ExpansionDiagnosticEvent(
                        kind: .trustDenied,
                        severity: .warning,
                        message: "\(snippet.title) matched \(effective), but it is \(snippet.trust.rawValue).",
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
        var textValue: CFTypeRef?
        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            focusedElement,
            kAXValueAttribute as CFString,
            &textValue
        ) == .success,
        let text = textValue as? String,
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
            selectedLength: selectedRange.length
        )
    }

    private static func focusedElement() -> AXUIElement? {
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

    static func current() -> FocusedApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let applicationElement = AXUIElementCreateApplication(app.processIdentifier)
        var focusedWindow: CFTypeRef?
        var titleValue: CFTypeRef?
        var windowTitle: String?
        if AXUIElementCopyAttributeValue(applicationElement, kAXFocusedWindowAttribute as CFString, &focusedWindow) == .success,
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
