import Foundation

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
        case .shell, .script, .keyMacro, .form, .variable:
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
           action.kind == .keyMacro,
           let definition = KeyMacroSemantics.definition(for: action) {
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
              timeout <= request.policy.timeoutSeconds
        else {
            return ActionExecutionResult(status: .denied, message: "Action timeout exceeds the execution policy.")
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
        if !action.requestedCapabilities.isEmpty {
            return stable(action.requestedCapabilities)
        }
        return inferredCapabilities(for: action)
    }

    public static func inferredCapabilities(for action: ActionDefinition) -> [ActionCapability] {
        var capabilities: [ActionCapability] = []

        switch action.kind {
        case .shell:
            capabilities.append(.shell)
        case .script:
            capabilities.append(.appleScript)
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
