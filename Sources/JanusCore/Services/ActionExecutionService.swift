import Foundation

public struct ActionExecutionRequest: Sendable {
    public var snippet: Snippet
    public var environment: [String: String]

    public init(snippet: Snippet, environment: [String: String] = [:]) {
        self.snippet = snippet
        self.environment = environment
    }
}

public enum ActionExecutionService {
    public static func validate(_ request: ActionExecutionRequest) -> ActionExecutionResult {
        guard request.snippet.insertionMode == .action, request.snippet.action != nil else {
            return ActionExecutionResult(status: .failed, message: "Snippet is not an action.")
        }

        guard request.snippet.trust == .trusted else {
            return ActionExecutionResult(status: .denied, message: "Action requires explicit trust before execution.")
        }

        return ActionExecutionResult(status: .succeeded, message: "Action is trusted and ready for constrained execution.")
    }
}
