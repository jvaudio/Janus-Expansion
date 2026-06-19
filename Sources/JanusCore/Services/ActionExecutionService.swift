import Foundation

public struct ActionExecutionRequest: Sendable {
    public var snippet: Snippet
    public var environment: [String: String]
    public var policy: ActionExecutionPolicy
    public var focusedApplication: FocusedApplication?

    public init(
        snippet: Snippet,
        environment: [String: String] = [:],
        policy: ActionExecutionPolicy = ActionExecutionPolicy(),
        focusedApplication: FocusedApplication? = nil
    ) {
        self.snippet = snippet
        self.environment = environment
        self.policy = policy
        self.focusedApplication = focusedApplication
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
