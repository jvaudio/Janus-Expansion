import Foundation
import Testing
@testable import JanusCore

@Suite("Snippet preview service")
struct SnippetPreviewServiceTests {
    @Test("reports trigger matches and misses")
    func reportsTriggerMatchesAndMisses() {
        let snippet = Snippet(
            title: "Greeting",
            triggers: [SnippetTrigger(kind: .prefix, value: "gm", usesDefaultPrefix: true)],
            markdown: "Good morning"
        )

        let matched = SnippetPreviewService.preview(
            snippet: snippet,
            defaultPrefix: ":",
            triggerInput: "hello :gm"
        )
        let missed = SnippetPreviewService.preview(
            snippet: snippet,
            defaultPrefix: ":",
            triggerInput: "hello :gn"
        )

        #expect(matched.status == .ready)
        #expect(matched.matchedTrigger == ":gm")
        #expect(missed.status == .triggerMismatch)
        #expect(missed.messages.contains("Typed trigger input does not match this snippet."))
    }

    @Test("reports trust and app scope denials")
    func reportsTrustAndAppScopeDenials() {
        let scoped = Snippet(
            title: "Scoped",
            triggers: [SnippetTrigger(kind: .prefix, value: "scope", usesDefaultPrefix: true)],
            appScopes: [AppScopeRule(bundleIdentifier: "com.apple.Terminal", isEnabled: false)],
            markdown: "Hidden"
        )
        let terminal = ExpansionContext(
            focusedApplication: FocusedApplication(bundleIdentifier: "com.apple.Terminal", processName: "Terminal")
        )
        let untrusted = ExpansionContext(trustState: .packageReviewRequired)

        let scopedReport = SnippetPreviewService.preview(snippet: scoped, context: terminal)
        let trustReport = SnippetPreviewService.preview(snippet: scoped, context: untrusted)

        #expect(scopedReport.status == .appScopeDenied)
        #expect(scopedReport.messages.contains("Snippet is disabled for Terminal."))
        #expect(trustReport.status == .trustDenied)
        #expect(trustReport.messages.contains("Snippet requires trust before insertion."))
    }

    @Test("reports action policy denial")
    func reportsActionPolicyDenial() {
        let snippet = Snippet(
            title: "Shell",
            triggers: [SnippetTrigger(kind: .prefix, value: "run", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(kind: .shell, source: "date", requestedCapabilities: [.shell])
        )

        let report = SnippetPreviewService.preview(snippet: snippet)

        #expect(report.status == .actionDenied)
        #expect(report.actionReview?.requestedCapabilities == [.fullHostAccess, .shell])
        #expect(report.messages.contains("Action requires ungranted capabilities: fullHostAccess, shell."))
    }

    @Test("honors paste mode during rendering")
    func honorsPasteModeDuringRendering() {
        let snippet = Snippet(
            title: "Rich",
            triggers: [SnippetTrigger(kind: .prefix, value: "rich", usesDefaultPrefix: true)],
            markdown: "# Hello",
            insertionMode: .richText
        )

        let report = SnippetPreviewService.preview(
            snippet: snippet,
            context: ExpansionContext(pasteMode: .richText)
        )

        #expect(report.pasteMode == .richText)
        #expect(report.rendered.html?.contains("<h1>Hello</h1>") == true)
    }
}
