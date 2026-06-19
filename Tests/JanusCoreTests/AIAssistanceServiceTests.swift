import Foundation
import Testing
@testable import JanusCore

@Suite("AI assistance service")
struct AIAssistanceServiceTests {
    @Test("blocks drafts when AI is disabled or incomplete")
    func blocksDisabledAndIncompleteDrafts() {
        let request = AIDraftRequest(kind: .snippetDraft, prompt: "Create a greeting")

        #expect(AIAssistanceService.createDraft(request: request, settings: .disabled) == .blocked("AI assistance is disabled."))

        let incomplete = AIAssistanceSettings(isEnabled: true, providerName: "Provider", modelName: "model")
        #expect(AIAssistanceService.createDraft(request: request, settings: incomplete) == .blocked("Configure a provider, model, and key reference before creating AI drafts."))
    }

    @Test("creates review required drafts with provider metadata")
    func createsReviewDrafts() {
        let settings = AIAssistanceSettings(
            isEnabled: true,
            providerName: "Local Provider",
            modelName: "draft-model",
            endpointDescription: "Configured externally",
            apiKeyReference: "JANUS_AI_KEY"
        )
        let result = AIAssistanceService.createDraft(
            request: AIDraftRequest(
                kind: .snippetDraft,
                prompt: "follow up email",
                inputText: "Thanks for your time.",
                defaultPrefix: ":"
            ),
            settings: settings,
            now: Date(timeIntervalSince1970: 100)
        )

        guard case let .ready(draft) = result else {
            Issue.record("Expected ready draft")
            return
        }

        #expect(draft.status == .reviewRequired)
        #expect(draft.providerName == "Local Provider")
        #expect(draft.modelName == "draft-model")
        #expect(draft.generatedTitle == "Follow Up Email")
        #expect(draft.generatedMarkdown.contains("Thanks for your time."))
        #expect(draft.suggestedTriggers == [":fue"])
    }

    @Test("saving a draft creates an explicit snippet")
    func savingDraftCreatesSnippet() {
        let draft = AIDraftRecord(
            kind: .snippetDraft,
            prompt: "support reply",
            generatedTitle: "Support Reply",
            generatedMarkdown: "We received your request.",
            suggestedTriggers: [":sr"],
            providerName: "Provider",
            modelName: "model"
        )

        let snippet = AIAssistanceService.snippet(from: draft)
        let saved = AIAssistanceService.mark(draft, status: .saved, now: Date(timeIntervalSince1970: 200))

        #expect(snippet.title == "Support Reply")
        #expect(snippet.triggers.first?.value == "sr")
        #expect(snippet.markdown == "We received your request.")
        #expect(saved.status == .saved)
        #expect(saved.reviewedAt == Date(timeIntervalSince1970: 200))
    }
}
