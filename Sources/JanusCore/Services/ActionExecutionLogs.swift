import Foundation

public struct ActionExecutionRecord: Equatable, Sendable {
    public var result: ActionExecutionResult
    public var log: ActionExecutionLog
    public var renderedInsertion: RenderedInsertion?

    public init(
        result: ActionExecutionResult,
        log: ActionExecutionLog,
        renderedInsertion: RenderedInsertion? = nil
    ) {
        self.result = result
        self.log = log
        self.renderedInsertion = renderedInsertion
    }
}

public struct ActionExecutionLogBuffer: Equatable, Sendable {
    public private(set) var logs: [ActionExecutionLog]
    public var capacity: Int

    public init(capacity: Int = 100, logs: [ActionExecutionLog] = []) {
        self.capacity = max(1, capacity)
        self.logs = Array(logs.suffix(self.capacity))
    }

    public mutating func append(_ log: ActionExecutionLog) {
        logs.append(log)
        if logs.count > capacity {
            logs.removeFirst(logs.count - capacity)
        }
    }

    public mutating func clear() {
        logs.removeAll()
    }
}

public enum ActionExecutionLogFactory {
    public static func make(
        request: ActionExecutionRequest,
        result: ActionExecutionResult,
        durationMilliseconds: Int? = nil
    ) -> ActionExecutionLog {
        let isError = result.status == .failed || result.status == .timedOut
        return ActionExecutionLog(
            snippetID: request.snippet.id,
            snippetTitle: request.snippet.title,
            actionKind: request.snippet.action?.kind,
            requestedCapabilities: ActionExecutionService.requestedCapabilities(for: request.snippet),
            status: result.status,
            message: redactedMessage(result.message),
            redactedOutput: result.status == .succeeded ? "Redacted" : nil,
            redactedError: isError ? redactedMessage(result.message) : nil,
            durationMilliseconds: durationMilliseconds,
            focusedApplication: request.focusedApplication,
            executedAt: result.executedAt
        )
    }

    private static func redactedMessage(_ message: String) -> String {
        message
            .replacingOccurrences(of: #""[^"]{24,}""#, with: #""Redacted""#, options: .regularExpression)
            .replacingOccurrences(of: #"https?://\S+"#, with: "Redacted URL", options: .regularExpression)
    }
}
