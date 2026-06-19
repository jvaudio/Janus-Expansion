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
        let policy = ActionExecutionPolicy(allowedCapabilities: [.shell])

        let result = ActionExecutionService.validate(ActionExecutionRequest(snippet: snippet, policy: policy))

        #expect(result.status == .succeeded)
    }

    @Test("denies inferred capabilities until granted")
    func deniesInferredCapabilitiesUntilGranted() {
        let snippet = Snippet(
            title: "Shell",
            triggers: [SnippetTrigger(kind: .prefix, value: "run", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(kind: .shell, source: "curl https://example.com")
        )

        let result = ActionExecutionService.validate(ActionExecutionRequest(snippet: snippet))
        let capabilities = ActionExecutionService.requestedCapabilities(for: snippet)

        #expect(result.status == .denied)
        #expect(capabilities == [.network, .shell])
    }

    @Test("summarizes action review state")
    func summarizesActionReviewState() {
        let snippet = Snippet(
            title: "Script",
            triggers: [SnippetTrigger(kind: .prefix, value: "script", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            packageProvenance: PackageProvenance(packageName: "demo"),
            trust: .packageReviewRequired,
            action: ActionDefinition(kind: .script, source: "return selected_text")
        )

        let summary = ActionExecutionService.reviewSummary(for: snippet)

        #expect(summary.isImported)
        #expect(summary.actionKind == .script)
        #expect(summary.requestedCapabilities == [.appleScript, .selectionRead])
        #expect(summary.validation.status == .denied)
    }

    @Test("can relax snippet trust without relaxing imported package trust")
    func importedPackageTrustIsSeparatePolicyGate() {
        let snippet = Snippet(
            title: "Package Shell",
            triggers: [SnippetTrigger(kind: .prefix, value: "pkg", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            packageProvenance: PackageProvenance(packageName: "demo"),
            trust: .packageReviewRequired,
            action: ActionDefinition(kind: .shell, source: "date")
        )
        let policy = ActionExecutionPolicy(
            allowedCapabilities: [.shell],
            requiresTrustedSnippet: false,
            requiresTrustedPackage: true
        )

        let result = ActionExecutionService.validate(ActionExecutionRequest(snippet: snippet, policy: policy))

        #expect(result.status == .denied)
        #expect(result.message.contains("package trust"))
    }
}
