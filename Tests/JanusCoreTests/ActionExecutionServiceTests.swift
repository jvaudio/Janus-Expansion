import Foundation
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
        let policy = ActionExecutionPolicy(allowedCapabilities: [.fullHostAccess, .shell])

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
        #expect(capabilities == [.fullHostAccess, .network, .shell])
    }

    @Test("explicit declarations cannot suppress inherent action capabilities")
    func explicitDeclarationsCannotSuppressCapabilities() {
        let snippet = Snippet(
            title: "Declared Shell",
            triggers: [],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(
                kind: .shell,
                source: "curl https://example.com",
                requestedCapabilities: [.shell]
            )
        )

        #expect(ActionExecutionService.requestedCapabilities(for: snippet) == [
            .fullHostAccess,
            .network,
            .shell
        ])
    }

    @Test("builds execution policy from persisted grants")
    func buildsExecutionPolicyFromPersistedGrants() {
        let snippet = Snippet(
            title: "Shell",
            triggers: [SnippetTrigger(kind: .prefix, value: "run", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(kind: .shell, source: "date")
        )
        var grants: [ActionPermissionGrant] = []

        let denied = ActionExecutionService.validate(ActionExecutionRequest(
            snippet: snippet,
            policy: ActionPermissionGrantService.policy(for: snippet, grants: grants)
        ))
        ActionPermissionGrantService.grant(
            snippetID: snippet.id,
            capabilities: [.fullHostAccess, .shell],
            grantedAt: Date(timeIntervalSince1970: 200),
            grants: &grants
        )
        let allowed = ActionExecutionService.validate(ActionExecutionRequest(
            snippet: snippet,
            policy: ActionPermissionGrantService.policy(for: snippet, grants: grants)
        ))

        #expect(denied.status == .denied)
        #expect(allowed.status == .succeeded)
        #expect(grants.first?.capabilities == [.fullHostAccess, .shell])
    }

    @Test("revokes persisted grants")
    func revokesPersistedGrants() {
        let snippetID = UUID()
        var grants = [
            ActionPermissionGrant(snippetID: snippetID, capabilities: [.javaScript]),
            ActionPermissionGrant(snippetID: UUID(), capabilities: [.shell])
        ]

        ActionPermissionGrantService.revoke(snippetID: snippetID, grants: &grants)

        #expect(grants.count == 1)
        #expect(grants.first?.capabilities == [ActionCapability.shell])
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
        #expect(summary.requestedCapabilities == [.appleScript, .fullHostAccess, .selectionRead])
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
            allowedCapabilities: [.fullHostAccess, .shell],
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

    @Test("grant can preserve reviewed high risk key macro approval")
    func grantCanPreserveReviewedHighRiskKeyMacroApproval() {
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
        var grants: [ActionPermissionGrant] = []
        ActionPermissionGrantService.grant(
            snippetID: snippet.id,
            capabilities: [.keyEvents],
            allowsReviewedHighRiskKeyMacros: true,
            grants: &grants
        )

        let result = ActionExecutionService.validate(ActionExecutionRequest(
            snippet: snippet,
            policy: ActionPermissionGrantService.policy(for: snippet, grants: grants)
        ))

        #expect(result.status == .succeeded)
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

    @Test("executes sandboxed JavaScript with expansion context")
    func executesSandboxedJavaScriptWithContext() {
        let snippet = Snippet(
            title: "Transform",
            triggers: [SnippetTrigger(kind: .prefix, value: "js", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(kind: .javaScript, source: "return Janus.uppercase(input.selection);")
        )
        let record = ActionExecutionService.executeWithLog(ActionExecutionRequest(
            snippet: snippet,
            policy: ActionExecutionPolicy(allowedCapabilities: [.javaScript, .selectionRead]),
            context: ExpansionContext(selectedText: "ship it")
        ))

        #expect(record.result.status == .succeeded)
        #expect(record.renderedInsertion?.text == "SHIP IT")
        #expect(record.log.status == .succeeded)
        #expect(record.log.redactedOutput == "Redacted")
    }

    @Test("does not execute ungranted JavaScript")
    func doesNotExecuteUngrantedJavaScript() {
        let snippet = Snippet(
            title: "Transform",
            triggers: [SnippetTrigger(kind: .prefix, value: "js", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(kind: .javaScript, source: "return 'should not run';")
        )

        let record = ActionExecutionService.executeWithLog(ActionExecutionRequest(snippet: snippet))

        #expect(record.result.status == .denied)
        #expect(record.renderedInsertion == nil)
    }

    @Test("executes granted shell actions")
    func executesGrantedShellActions() {
        let snippet = Snippet(
            title: "Shell",
            triggers: [SnippetTrigger(kind: .prefix, value: "run", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(kind: .shell, source: "printf 'hello shell'")
        )

        let record = ActionExecutionService.executeWithLog(ActionExecutionRequest(
            snippet: snippet,
            policy: ActionExecutionPolicy(allowedCapabilities: [.fullHostAccess, .shell])
        ))

        #expect(record.result.status == .succeeded)
        #expect(record.renderedInsertion?.text == "hello shell")
        #expect(record.log.redactedOutput == "Redacted")
    }

    @Test("drains verbose shell output without deadlocking")
    func drainsVerboseShellOutput() {
        let snippet = Snippet(
            title: "Verbose Shell",
            triggers: [],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(
                kind: .shell,
                source: "yes x | head -c 200000",
                timeoutSeconds: 2
            )
        )

        let record = ActionExecutionService.executeWithLog(ActionExecutionRequest(
            snippet: snippet,
            policy: ActionExecutionPolicy(
                allowedCapabilities: [.fullHostAccess, .shell],
                timeoutSeconds: 2
            )
        ))

        #expect(record.result.status == .succeeded)
        #expect(record.renderedInsertion?.text.count == 199_999)
    }

    @Test("rejects invalid action timeouts")
    func rejectsInvalidTimeouts() {
        for timeout in [-1, 0, .infinity, 301] as [TimeInterval] {
            let snippet = Snippet(
                title: "Invalid Timeout",
                triggers: [],
                markdown: "{{result}}",
                insertionMode: .action,
                trust: .trusted,
                action: ActionDefinition(kind: .shell, source: "date", timeoutSeconds: timeout)
            )
            let result = ActionExecutionService.validate(ActionExecutionRequest(
                snippet: snippet,
                policy: ActionExecutionPolicy(
                    allowedCapabilities: [.fullHostAccess, .shell],
                    timeoutSeconds: timeout == 301 ? 301 : 3
                )
            ))
            #expect(result.status == .denied)
        }
    }

    @Test("passes approved context to shell environment")
    func passesApprovedContextToShellEnvironment() {
        let snippet = Snippet(
            title: "Shell Selection",
            triggers: [SnippetTrigger(kind: .prefix, value: "sel", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(kind: .shell, source: "printf \"$JANUS_SELECTION\"")
        )

        let record = ActionExecutionService.executeWithLog(ActionExecutionRequest(
            snippet: snippet,
            policy: ActionExecutionPolicy(allowedCapabilities: [.fullHostAccess, .shell, .selectionRead]),
            context: ExpansionContext(selectedText: "selected text")
        ))

        #expect(record.result.status == .succeeded)
        #expect(record.renderedInsertion?.text == "selected text")
    }

    @Test("passes only explicitly requested environment values")
    func filtersShellEnvironment() {
        let snippet = Snippet(
            title: "Filtered Environment",
            triggers: [],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(
                kind: .shell,
                source: "printf \"$JANUS_ALLOWED:${JANUS_BLOCKED-unset}\"",
                environmentKeys: ["JANUS_ALLOWED"]
            )
        )

        let record = ActionExecutionService.executeWithLog(ActionExecutionRequest(
            snippet: snippet,
            environment: ["JANUS_ALLOWED": "yes", "JANUS_BLOCKED": "secret"],
            policy: ActionExecutionPolicy(allowedCapabilities: [.fullHostAccess, .shell])
        ))

        #expect(record.result.status == .succeeded)
        #expect(record.renderedInsertion?.text == "yes:unset")
    }

    @Test("times out long running shell actions")
    func timesOutLongRunningShellActions() {
        let snippet = Snippet(
            title: "Slow Shell",
            triggers: [SnippetTrigger(kind: .prefix, value: "slow", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(kind: .shell, source: "sleep 1", timeoutSeconds: 0.05)
        )

        let record = ActionExecutionService.executeWithLog(ActionExecutionRequest(
            snippet: snippet,
            policy: ActionExecutionPolicy(allowedCapabilities: [.fullHostAccess, .shell], timeoutSeconds: 0.05)
        ))

        #expect(record.result.status == .timedOut)
        #expect(record.renderedInsertion == nil)
    }

    @Test("executes granted AppleScript actions")
    func executesGrantedAppleScriptActions() {
        let snippet = Snippet(
            title: "AppleScript",
            triggers: [SnippetTrigger(kind: .prefix, value: "osa", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(
                kind: .script,
                source: #"return "hello applescript""#,
                timeoutSeconds: 10
            )
        )

        let record = ActionExecutionService.executeWithLog(ActionExecutionRequest(
            snippet: snippet,
            policy: ActionExecutionPolicy(allowedCapabilities: [.appleScript, .fullHostAccess], timeoutSeconds: 10)
        ))

        #expect(record.result.status == .succeeded)
        #expect(record.renderedInsertion?.text == "hello applescript")
    }

    @Test("keeps key macro executor disabled")
    func keepsKeyMacroExecutorDisabled() {
        let snippet = Snippet(
            title: "Tab",
            triggers: [SnippetTrigger(kind: .prefix, value: "tab", usesDefaultPrefix: true)],
            markdown: "",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(
                kind: .keyMacro,
                source: "tab",
                keyMacro: KeyMacroDefinition(steps: [KeyMacroStep(key: "tab")])
            )
        )

        let record = ActionExecutionService.executeWithLog(ActionExecutionRequest(
            snippet: snippet,
            policy: ActionExecutionPolicy(allowedCapabilities: [.keyEvents])
        ))

        #expect(record.result.status == .denied)
        #expect(record.result.message.contains("Key macro execution is not enabled"))
    }

    @Test("denies malformed key macros")
    func deniesMalformedKeyMacros() {
        let snippet = Snippet(
            title: "Bad Macro",
            triggers: [SnippetTrigger(kind: .prefix, value: "bad", usesDefaultPrefix: true)],
            markdown: "",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(kind: .keyMacro, source: "{ nope")
        )

        let result = ActionExecutionService.validate(ActionExecutionRequest(
            snippet: snippet,
            policy: ActionExecutionPolicy(allowedCapabilities: [.keyEvents])
        ))

        #expect(result.status == .denied)
        #expect(result.message.contains("could not be parsed"))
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
