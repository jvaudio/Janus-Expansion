import Foundation
import Testing
@testable import JanusCore

@Suite("Action execution logs")
struct ActionExecutionLogTests {
    @Test("action log buffer stays bounded and clearable")
    func actionLogBufferIsBounded() {
        var buffer = ActionExecutionLogBuffer(capacity: 2)
        let first = ActionExecutionLog(snippetID: UUID(), status: .denied, message: "one")
        let second = ActionExecutionLog(snippetID: UUID(), status: .failed, message: "two")
        let third = ActionExecutionLog(snippetID: UUID(), status: .succeeded, message: "three")

        buffer.append(first)
        buffer.append(second)
        buffer.append(third)

        #expect(buffer.logs.count == 2)
        #expect(buffer.logs.first?.message == "two")

        buffer.clear()

        #expect(buffer.logs.isEmpty)
    }

    @Test("validation record includes redacted log details")
    func validationRecordIncludesRedactedLogDetails() {
        let snippet = Snippet(
            title: "Unsafe JS",
            triggers: [SnippetTrigger(kind: .prefix, value: "js", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(kind: .javaScript, source: #"return fetch("https://secret.example/token");"#)
        )
        let request = ActionExecutionRequest(
            snippet: snippet,
            policy: ActionExecutionPolicy(allowedCapabilities: [.javaScript]),
            focusedApplication: FocusedApplication(bundleIdentifier: "com.example.App", processName: "Example")
        )

        let record = ActionExecutionService.validateWithLog(request)

        #expect(record.result.status == .denied)
        #expect(record.log.snippetTitle == "Unsafe JS")
        #expect(record.log.actionKind == .javaScript)
        #expect(record.log.requestedCapabilities == [.javaScript, .network])
        #expect(record.log.focusedApplication?.processName == "Example")
        #expect(!record.log.message.contains("https://secret.example/token"))
    }

    @Test("decodes older action logs with defaults")
    func decodesOlderActionLogsWithDefaults() throws {
        let id = UUID()
        let json = """
        {
          "id": "\(id.uuidString)",
          "snippetID": "\(UUID().uuidString)",
          "status": "denied",
          "message": "Action denied"
        }
        """.data(using: .utf8)!

        let log = try JSONDecoder().decode(ActionExecutionLog.self, from: json)

        #expect(log.id == id)
        #expect(log.status == .denied)
        #expect(log.requestedCapabilities.isEmpty)
        #expect(log.actionKind == nil)
    }
}
