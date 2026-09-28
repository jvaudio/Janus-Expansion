import Foundation
import Darwin

public struct ActionExecutionRequest: Sendable {
    public var snippet: Snippet
    public var environment: [String: String]
    public var policy: ActionExecutionPolicy
    public var focusedApplication: FocusedApplication?
    public var context: ExpansionContext

    public init(
        snippet: Snippet,
        environment: [String: String] = [:],
        policy: ActionExecutionPolicy = ActionExecutionPolicy(),
        focusedApplication: FocusedApplication? = nil,
        context: ExpansionContext = .preview
    ) {
        self.snippet = snippet
        self.environment = environment
        self.policy = policy
        self.focusedApplication = focusedApplication
        self.context = context
    }
}

public enum ActionExecutionService {
    private static let maximumTimeoutSeconds: TimeInterval = 300
    private static let maximumCapturedOutputBytes = 1_048_576

    public static func validate(_ request: ActionExecutionRequest) -> ActionExecutionResult {
        evaluate(request)
    }

    public static func validateWithLog(_ request: ActionExecutionRequest) -> ActionExecutionRecord {
        let started = Date()
        let result = evaluate(request)
        return ActionExecutionRecord(
            result: result,
            log: ActionExecutionLogFactory.make(
                request: request,
                result: result,
                durationMilliseconds: max(0, Int(Date().timeIntervalSince(started) * 1_000))
            )
        )
    }

    public static func executeWithLog(_ request: ActionExecutionRequest) -> ActionExecutionRecord {
        let validation = validateWithLog(request)
        guard validation.result.status == .succeeded else {
            return validation
        }

        guard let action = request.snippet.action else {
            return disabledExecutionRecord(
                request: request,
                message: "Snippet is not an action."
            )
        }

        switch action.kind {
        case .javaScript:
            return executeJavaScript(action, request: request)
        case .shell:
            return executeShell(action, request: request)
        case .script:
            return executeAppleScript(action, request: request)
        case .keyMacro, .form, .variable:
            return disabledExecutionRecord(
                request: request,
                message: "\(action.kind.displayName) execution is not enabled yet."
            )
        }
    }

    private static func evaluate(_ request: ActionExecutionRequest) -> ActionExecutionResult {
        guard request.snippet.insertionMode == .action, request.snippet.action != nil else {
            return ActionExecutionResult(status: .failed, message: "Snippet is not an action.")
        }

        if request.policy.requiresTrustedSnippet, request.snippet.trust != .trusted {
            return ActionExecutionResult(status: .denied, message: "Action requires explicit trust before execution.")
        }

        if request.policy.requiresTrustedPackage,
           request.snippet.packageProvenance != nil,
           request.snippet.trust != .trusted {
            return ActionExecutionResult(status: .denied, message: "Imported action requires explicit package trust before execution.")
        }

        let requested = requestedCapabilities(for: request.snippet)
        let deniedCapabilities = requested.filter { !request.policy.allowedCapabilities.contains($0) }
        guard deniedCapabilities.isEmpty else {
            let names = deniedCapabilities.map(\.rawValue).sorted().joined(separator: ", ")
            return ActionExecutionResult(status: .denied, message: "Action requires ungranted capabilities: \(names).")
        }

        if let action = request.snippet.action,
           action.kind == .keyMacro {
            guard let definition = KeyMacroSemantics.definition(for: action) else {
                return ActionExecutionResult(status: .denied, message: "Key macro could not be parsed.")
            }
            let analysis = KeyMacroSemantics.analyze(definition)
            if analysis.risk == .reviewRequired, !request.policy.allowsReviewedHighRiskKeyMacros {
                return ActionExecutionResult(status: .denied, message: "Key macro requires review before execution.")
            }
        }

        if let action = request.snippet.action,
           action.kind == .javaScript {
            let review = JavaScriptSandboxService.review(source: action.source)
            if !review.isAllowed {
                return ActionExecutionResult(status: .denied, message: review.message)
            }
        }

        guard let timeout = request.snippet.action?.timeoutSeconds,
              timeout.isFinite,
              timeout > 0,
              request.policy.timeoutSeconds.isFinite,
              request.policy.timeoutSeconds > 0,
              timeout <= min(request.policy.timeoutSeconds, maximumTimeoutSeconds)
        else {
            return ActionExecutionResult(status: .denied, message: "Action timeout is outside the execution policy.")
        }

        return ActionExecutionResult(status: .succeeded, message: "Action is trusted and ready for constrained execution.")
    }

    public static func reviewSummary(for snippet: Snippet, policy: ActionExecutionPolicy = ActionExecutionPolicy()) -> ActionReviewSummary {
        let capabilities = requestedCapabilities(for: snippet)
        let validation = validate(ActionExecutionRequest(snippet: snippet, policy: policy))
        return ActionReviewSummary(
            snippetID: snippet.id,
            actionKind: snippet.action?.kind,
            requestedCapabilities: capabilities,
            validation: validation,
            isImported: snippet.packageProvenance != nil,
            keyMacroAnalysis: snippet.action.flatMap(KeyMacroSemantics.definition(for:)).map(KeyMacroSemantics.analyze),
            javaScriptReview: snippet.action?.kind == .javaScript
                ? JavaScriptSandboxService.review(source: snippet.action?.source ?? "")
                : nil
        )
    }

    public static func requestedCapabilities(for snippet: Snippet) -> [ActionCapability] {
        guard let action = snippet.action else { return [] }
        return stable(action.requestedCapabilities + inferredCapabilities(for: action))
    }

    public static func inferredCapabilities(for action: ActionDefinition) -> [ActionCapability] {
        var capabilities: [ActionCapability] = []

        switch action.kind {
        case .shell:
            capabilities += [.shell, .fullHostAccess]
        case .script:
            capabilities += [.appleScript, .fullHostAccess]
        case .javaScript:
            capabilities.append(.javaScript)
        case .keyMacro:
            capabilities.append(.keyEvents)
        case .form, .variable:
            break
        }

        let source = action.source.lowercased()
        if source.contains("clipboard") || source.contains("pasteboard") {
            capabilities.append(.clipboardRead)
        }
        if source.contains("selection") || source.contains("selected_text") {
            capabilities.append(.selectionRead)
        }
        if source.contains("http://") || source.contains("https://") || source.contains("curl ") || source.contains("wget ") {
            capabilities.append(.network)
        }
        if source.contains("write") || source.contains("touch ") || source.contains("mkdir ") || source.contains("rm ") || source.contains("mv ") {
            capabilities.append(.fileWrite)
        }
        if source.contains("read") || source.contains("cat ") || source.contains("open ") {
            capabilities.append(.fileRead)
        }

        return stable(capabilities)
    }

    private static func stable(_ capabilities: [ActionCapability]) -> [ActionCapability] {
        Array(Set(capabilities)).sorted { $0.rawValue < $1.rawValue }
    }

    private static func executeJavaScript(
        _ action: ActionDefinition,
        request: ActionExecutionRequest
    ) -> ActionExecutionRecord {
        let result = JavaScriptSandboxService.execute(JavaScriptExecutionRequest(
            source: action.source,
            context: request.context,
            timeoutMilliseconds: Int(action.timeoutSeconds * 1_000)
        ))
        let executionResult = ActionExecutionResult(status: result.status, message: result.message)
        var log = ActionExecutionLogFactory.make(
            request: request,
            result: executionResult,
            durationMilliseconds: result.durationMilliseconds
        )
        log.redactedOutput = result.status == .succeeded && !result.output.isEmpty ? "Redacted" : nil
        log.redactedError = result.status == .failed || result.status == .timedOut ? result.message : nil

        return ActionExecutionRecord(
            result: executionResult,
            log: log,
            renderedInsertion: result.status == .succeeded
                ? RenderedInsertion(text: result.output)
                : nil
        )
    }

    private static func executeShell(
        _ action: ActionDefinition,
        request: ActionExecutionRequest
    ) -> ActionExecutionRecord {
        executeProcess(
            executableURL: URL(fileURLWithPath: "/bin/zsh"),
            arguments: ["-c", action.source],
            action: action,
            request: request
        )
    }

    private static func executeAppleScript(
        _ action: ActionDefinition,
        request: ActionExecutionRequest
    ) -> ActionExecutionRecord {
        executeProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/osascript"),
            arguments: ["-e", action.source],
            action: action,
            request: request
        )
    }

    private static func executeProcess(
        executableURL: URL,
        arguments: [String],
        action: ActionDefinition,
        request: ActionExecutionRequest
    ) -> ActionExecutionRecord {
        let started = Date()
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        process.environment = processEnvironment(for: request, action: action)
        let semaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            semaphore.signal()
        }

        do {
            try process.run()
        } catch {
            let result = ActionExecutionResult(
                status: .failed,
                message: "\(action.kind.displayName) could not start: \(error.localizedDescription)"
            )
            return ActionExecutionRecord(
                result: result,
                log: ActionExecutionLogFactory.make(request: request, result: result)
            )
        }

        let processID = process.processIdentifier
        let ownsProcessGroup = setpgid(processID, processID) == 0
        let outputCollector = PipeCollector(
            handle: outputPipe.fileHandleForReading,
            maximumBytes: maximumCapturedOutputBytes
        )
        let errorCollector = PipeCollector(
            handle: errorPipe.fileHandleForReading,
            maximumBytes: maximumCapturedOutputBytes
        )
        outputCollector.start()
        errorCollector.start()
        outputPipe.fileHandleForWriting.closeFile()
        errorPipe.fileHandleForWriting.closeFile()

        let timeoutMilliseconds = max(50, Int(action.timeoutSeconds * 1_000))
        let timeout = DispatchTime.now() + .milliseconds(timeoutMilliseconds)
        guard semaphore.wait(timeout: timeout) == .success else {
            terminate(
                process: process,
                processID: processID,
                ownsProcessGroup: ownsProcessGroup,
                semaphore: semaphore
            )
            outputCollector.stop()
            errorCollector.stop()
            let result = ActionExecutionResult(
                status: .timedOut,
                message: "\(action.kind.displayName) execution exceeded \(formattedTimeout(action.timeoutSeconds))."
            )
            return ActionExecutionRecord(
                result: result,
                log: ActionExecutionLogFactory.make(
                    request: request,
                    result: result,
                    durationMilliseconds: elapsedMilliseconds(since: started)
                )
            )
        }

        outputCollector.waitForCompletion()
        errorCollector.waitForCompletion()
        let output = outputCollector.stringValue
        let errorOutput = errorCollector.stringValue
        let status: ActionExecutionStatus = process.terminationStatus == 0 ? .succeeded : .failed
        let message = status == .succeeded
            ? "\(action.kind.displayName) executed."
            : "\(action.kind.displayName) exited with status \(process.terminationStatus)."
        let result = ActionExecutionResult(status: status, message: message)
        var log = ActionExecutionLogFactory.make(
            request: request,
            result: result,
            durationMilliseconds: elapsedMilliseconds(since: started)
        )
        log.redactedOutput = status == .succeeded && !output.isEmpty ? "Redacted" : nil
        log.redactedError = status == .failed && !errorOutput.isEmpty ? ActionExecutionLogFactory.redact(errorOutput) : log.redactedError

        return ActionExecutionRecord(
            result: result,
            log: log,
            renderedInsertion: status == .succeeded
                ? RenderedInsertion(text: output.trimmingCharacters(in: .newlines))
                : nil
        )
    }

    private static func processEnvironment(
        for request: ActionExecutionRequest,
        action: ActionDefinition
    ) -> [String: String] {
        let inheritedEnvironment = ProcessInfo.processInfo.environment
        var environment: [String: String] = [
            "PATH": inheritedEnvironment["PATH"] ?? "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": inheritedEnvironment["HOME"] ?? NSHomeDirectory(),
            "TMPDIR": inheritedEnvironment["TMPDIR"] ?? NSTemporaryDirectory()
        ]
        for key in ["LANG", "LC_ALL", "LC_CTYPE", "SHELL"] {
            if let value = inheritedEnvironment[key] {
                environment[key] = value
            }
        }
        for key in action.environmentKeys {
            if let value = request.environment[key] {
                environment[key] = value
            }
        }
        if request.policy.allowedCapabilities.contains(.clipboardRead),
           let clipboardText = request.context.clipboardText {
            environment["JANUS_CLIPBOARD"] = clipboardText
        }
        if request.policy.allowedCapabilities.contains(.selectionRead),
           let selectedText = request.context.selectedText {
            environment["JANUS_SELECTION"] = selectedText
        }
        if let focusedApplication = request.context.focusedApplication {
            environment["JANUS_FOCUSED_APP_PROCESS"] = focusedApplication.processName
            environment["JANUS_FOCUSED_APP_BUNDLE_ID"] = focusedApplication.bundleIdentifier ?? ""
            environment["JANUS_FOCUSED_APP_WINDOW_TITLE"] = focusedApplication.windowTitle ?? ""
        }
        return environment
    }

    private static func terminate(
        process: Process,
        processID: pid_t,
        ownsProcessGroup: Bool,
        semaphore: DispatchSemaphore
    ) {
        if ownsProcessGroup {
            _ = Darwin.kill(-processID, SIGTERM)
        } else {
            process.terminate()
        }
        if semaphore.wait(timeout: .now() + .milliseconds(250)) != .success {
            if ownsProcessGroup {
                _ = Darwin.kill(-processID, SIGKILL)
            } else {
                _ = Darwin.kill(processID, SIGKILL)
            }
            _ = semaphore.wait(timeout: .now() + .milliseconds(250))
        }
    }

    private static func elapsedMilliseconds(since date: Date) -> Int {
        max(0, Int(Date().timeIntervalSince(date) * 1_000))
    }

    private static func formattedTimeout(_ timeoutSeconds: TimeInterval) -> String {
        timeoutSeconds == floor(timeoutSeconds)
            ? "\(Int(timeoutSeconds))s"
            : "\(timeoutSeconds)s"
    }

    private static func disabledExecutionRecord(
        request: ActionExecutionRequest,
        message: String
    ) -> ActionExecutionRecord {
        let result = ActionExecutionResult(status: .denied, message: message)
        return ActionExecutionRecord(
            result: result,
            log: ActionExecutionLogFactory.make(request: request, result: result)
        )
    }
}

private final class PipeCollector: @unchecked Sendable {
    private let handle: FileHandle
    private let maximumBytes: Int
    private let lock = NSLock()
    private let completion = DispatchGroup()
    private var data = Data()

    init(handle: FileHandle, maximumBytes: Int) {
        self.handle = handle
        self.maximumBytes = maximumBytes
    }

    func start() {
        completion.enter()
        DispatchQueue.global(qos: .utility).async {
            defer { self.completion.leave() }
            while true {
                guard let chunk = try? self.handle.read(upToCount: 65_536),
                      !chunk.isEmpty
                else {
                    return
                }
                self.lock.lock()
                let remaining = max(0, self.maximumBytes - self.data.count)
                if remaining > 0 {
                    self.data.append(chunk.prefix(remaining))
                }
                self.lock.unlock()
            }
        }
    }

    func stop() {
        try? handle.close()
        _ = completion.wait(timeout: .now() + .seconds(1))
    }

    func waitForCompletion() {
        completion.wait()
    }

    var stringValue: String {
        lock.lock()
        let captured = data
        lock.unlock()
        return String(data: captured, encoding: .utf8) ?? ""
    }
}

private extension ActionKind {
    var displayName: String {
        switch self {
        case .shell:
            return "Shell"
        case .script:
            return "AppleScript"
        case .form:
            return "Form action"
        case .variable:
            return "Variable action"
        case .javaScript:
            return "JavaScript"
        case .keyMacro:
            return "Key macro"
        }
    }
}

public struct ActionReviewSummary: Codable, Equatable, Sendable {
    public var snippetID: UUID
    public var actionKind: ActionKind?
    public var requestedCapabilities: [ActionCapability]
    public var validation: ActionExecutionResult
    public var isImported: Bool
    public var keyMacroAnalysis: KeyMacroAnalysis?
    public var javaScriptReview: JavaScriptSandboxReview?

    public init(
        snippetID: UUID,
        actionKind: ActionKind?,
        requestedCapabilities: [ActionCapability],
        validation: ActionExecutionResult,
        isImported: Bool,
        keyMacroAnalysis: KeyMacroAnalysis? = nil,
        javaScriptReview: JavaScriptSandboxReview? = nil
    ) {
        self.snippetID = snippetID
        self.actionKind = actionKind
        self.requestedCapabilities = requestedCapabilities
        self.validation = validation
        self.isImported = isImported
        self.keyMacroAnalysis = keyMacroAnalysis
        self.javaScriptReview = javaScriptReview
    }
}
