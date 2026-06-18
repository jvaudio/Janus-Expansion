import Testing
@testable import JanusCore

@Suite("Action execution safety")
struct ActionExecutionServiceTests {
    @Test("denies untrusted package actions")
    func deniesUntrustedAction() {
        let snippet = Snippet(
            title: "Shell",
            triggers: [SnippetTrigger(kind: .prefix, value: "run", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .packageReviewRequired,
            action: ActionDefinition(kind: .shell, source: "date")
        )

        let result = ActionExecutionService.validate(ActionExecutionRequest(snippet: snippet))

        #expect(result.status == .denied)
    }

    @Test("allows trusted actions to reach constrained execution")
    func allowsTrustedAction() {
        let snippet = Snippet(
            title: "Shell",
            triggers: [SnippetTrigger(kind: .prefix, value: "run", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(kind: .shell, source: "date")
        )

        let result = ActionExecutionService.validate(ActionExecutionRequest(snippet: snippet))

        #expect(result.status == .succeeded)
    }
}
