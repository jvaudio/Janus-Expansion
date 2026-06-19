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

    @Test("allows low risk tab macros with key event grant")
    func allowsLowRiskTabMacros() {
        let snippet = Snippet(
            title: "Next Field",
            triggers: [SnippetTrigger(kind: .prefix, value: "next", usesDefaultPrefix: true)],
            markdown: "",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(
                kind: .keyMacro,
                source: "tab",
                keyMacro: KeyMacroDefinition(steps: [KeyMacroStep(key: "tab")])
            )
        )
        let policy = ActionExecutionPolicy(allowedCapabilities: [.keyEvents])

        let result = ActionExecutionService.validate(ActionExecutionRequest(snippet: snippet, policy: policy))
        let summary = ActionExecutionService.reviewSummary(for: snippet, policy: policy)

        #expect(result.status == .succeeded)
        #expect(summary.keyMacroAnalysis?.risk == .low)
        #expect(summary.keyMacroAnalysis?.displaySequence == "Tab")
    }

    @Test("denies high risk key macros without reviewed policy")
    func deniesHighRiskKeyMacrosWithoutReview() {
        let snippet = Snippet(
            title: "Submit",
            triggers: [SnippetTrigger(kind: .prefix, value: "submit", usesDefaultPrefix: true)],
            markdown: "",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(
                kind: .keyMacro,
                source: "enter",
                keyMacro: KeyMacroDefinition(steps: [KeyMacroStep(key: "enter")])
            )
        )
        let policy = ActionExecutionPolicy(allowedCapabilities: [.keyEvents])

        let result = ActionExecutionService.validate(ActionExecutionRequest(snippet: snippet, policy: policy))
        let reviewedPolicy = ActionExecutionPolicy(
            allowedCapabilities: [.keyEvents],
            allowsReviewedHighRiskKeyMacros: true
        )
        let reviewedResult = ActionExecutionService.validate(ActionExecutionRequest(snippet: snippet, policy: reviewedPolicy))

        #expect(result.status == .denied)
        #expect(result.message.contains("Key macro requires review"))
        #expect(reviewedResult.status == .succeeded)
    }

    @Test("allows sandboxed JavaScript with capability grant")
    func allowsSandboxedJavaScript() {
        let snippet = Snippet(
            title: "Transform",
            triggers: [SnippetTrigger(kind: .prefix, value: "js", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(kind: .javaScript, source: "return Janus.uppercase(input.selection);")
        )
        let policy = ActionExecutionPolicy(allowedCapabilities: [.javaScript, .selectionRead])

        let result = ActionExecutionService.validate(ActionExecutionRequest(snippet: snippet, policy: policy))
        let summary = ActionExecutionService.reviewSummary(for: snippet, policy: policy)

        #expect(result.status == .succeeded)
        #expect(summary.javaScriptReview?.isAllowed == true)
    }

    @Test("denies unsafe JavaScript even with capability grant")
    func deniesUnsafeJavaScript() {
        let snippet = Snippet(
            title: "Fetch",
            triggers: [SnippetTrigger(kind: .prefix, value: "fetch", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(kind: .javaScript, source: #"return fetch("https://example.com");"#)
        )
        let policy = ActionExecutionPolicy(allowedCapabilities: [.javaScript])

        let result = ActionExecutionService.validate(ActionExecutionRequest(snippet: snippet, policy: policy))
        let summary = ActionExecutionService.reviewSummary(for: snippet, policy: policy)

        #expect(result.status == .denied)
        #expect(summary.javaScriptReview?.isAllowed == false)
        #expect(summary.javaScriptReview?.deniedPatterns.contains("fetch") == true)
    }
}
