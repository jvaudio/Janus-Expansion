import Foundation

public struct ActionExecutionRequest: Sendable {
    public var snippet: Snippet
    public var environment: [String: String]
    public var policy: ActionExecutionPolicy

    public init(
        snippet: Snippet,
        environment: [String: String] = [:],
        policy: ActionExecutionPolicy = ActionExecutionPolicy()
    ) {
        self.snippet = snippet
        self.environment = environment
        self.policy = policy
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

        let requested = request.snippet.action?.requestedCapabilities ?? []
        let deniedCapabilities = requested.filter { !request.policy.allowedCapabilities.contains($0) }
        guard deniedCapabilities.isEmpty else {
            let names = deniedCapabilities.map(\.rawValue).sorted().joined(separator: ", ")
            return ActionExecutionResult(status: .denied, message: "Action requires ungranted capabilities: \(names).")
        }

        guard let timeout = request.snippet.action?.timeoutSeconds,
              timeout <= request.policy.timeoutSeconds
        else {
            return ActionExecutionResult(status: .denied, message: "Action timeout exceeds the execution policy.")
        }

        return ActionExecutionResult(status: .succeeded, message: "Action is trusted and ready for constrained execution.")
    }
}
