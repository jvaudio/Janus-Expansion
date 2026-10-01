import Foundation
import Testing
@testable import JanusCore

@Suite("AI provider policy and draft retention")
struct AIProviderPolicyTests {
    private func ollama(endpoint: String, model: String) -> AIAssistanceSettings {
        AIAssistanceSettings(isEnabled: true, providerName: "Ollama", modelName: model, endpointDescription: endpoint, apiKeyReference: "none")
    }

    @Test("Ollama endpoints must be loopback")
    func loopbackOnly() {
        #expect(AIProviderPolicy.isLoopbackEndpoint("http://localhost:11434/v1"))
        #expect(AIProviderPolicy.isLoopbackEndpoint("http://127.0.0.1:11434"))
        #expect(AIProviderPolicy.isLoopbackEndpoint("http://[::1]:11434/v1"))
        #expect(!AIProviderPolicy.isLoopbackEndpoint("https://ollama.com/v1"))
        #expect(!AIProviderPolicy.isLoopbackEndpoint("http://localhost.example.com:11434"))
        #expect(!AIProviderPolicy.isLoopbackEndpoint("http://192.168.1.20:11434"))
        #expect(!AIProviderPolicy.isLoopbackEndpoint("http://user@evil.com@localhost"))
        #expect(!AIProviderPolicy.isLoopbackEndpoint("ftp://localhost"))
        #expect(!AIProviderPolicy.isLoopbackEndpoint("127.0.0.1:11434"))

        #expect(AIProviderPolicy.validationError(for: ollama(endpoint: "http://localhost:11434/v1", model: "llama3.1")) == nil)
        #expect(AIProviderPolicy.validationError(for: ollama(endpoint: "https://api.example.com/v1", model: "llama3.1")) != nil)
    }

    @Test("Ollama cloud models are rejected")
    func rejectsCloudModels() {
        #expect(AIProviderPolicy.isCloudModelName("gpt-oss:120b-cloud"))
        #expect(AIProviderPolicy.isCloudModelName("glm-4.6:cloud"))
        #expect(AIProviderPolicy.isCloudModelName("deepseek-v3.1-cloud"))
        #expect(!AIProviderPolicy.isCloudModelName("llama3.1"))
        #expect(!AIProviderPolicy.isCloudModelName("qwen3:8b"))
        #expect(!AIProviderPolicy.isCloudModelName("cloudy-llama:7b"))

        let settings = ollama(endpoint: "http://localhost:11434/v1", model: "gpt-oss:120b-cloud")
        #expect(AIProviderPolicy.validationError(for: settings) == "Ollama cloud models send text off this Mac. Choose a local model.")
        let result = AIAssistanceService.createDraft(request: AIDraftRequest(kind: .snippetDraft, prompt: "Hello"), settings: settings)
        #expect(result == .blocked("Ollama cloud models send text off this Mac. Choose a local model."))
    }

    @Test("other providers are not restricted to loopback")
    func otherProviders() {
        let openAI = AIAssistanceSettings(isEnabled: true, providerName: "OpenAI", modelName: "gpt-4o", endpointDescription: "https://api.openai.com/v1", apiKeyReference: "$OPENAI_API_KEY")
        #expect(AIProviderPolicy.validationError(for: openAI) == nil)
        #expect(AIProviderPolicy.isOllama("Local (Ollama)"))
    }

    @Test("unreviewed drafts expire and source text is stripped")
    func retention() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let fresh = AIDraftRecord(kind: .rewriteSelection, prompt: "Shorter", inputPreview: "secret source", generatedTitle: "A", generatedMarkdown: "a", providerName: "p", modelName: "m", createdAt: now.addingTimeInterval(-3_600))
        let stale = AIDraftRecord(kind: .rewriteSelection, prompt: "Shorter", inputPreview: "old", generatedTitle: "B", generatedMarkdown: "b", providerName: "p", modelName: "m", createdAt: now.addingTimeInterval(-2 * 86_400))
        var reviewed = stale
        reviewed.id = UUID()
        reviewed.status = .saved

        var settings = OnDeviceAISettings(unreviewedDraftRetention: .oneDay)
        let kept = AIDraftRetentionPolicy.retainedDrafts([fresh, stale, reviewed], settings: settings, now: now)
        #expect(kept.map(\.id) == [fresh.id, reviewed.id])
        #expect(kept.allSatisfy { $0.inputPreview.isEmpty })

        settings.unreviewedDraftRetention = .untilReviewed
        settings.keepSourceTextWithDrafts = true
        let all = AIDraftRetentionPolicy.retainedDrafts([fresh, stale], settings: settings, now: now)
        #expect(all.count == 2)
        #expect(all.first?.inputPreview == "secret source")
    }

    @Test("draft records are left out of sync unless allowed")
    func syncExclusion() {
        var library = JanusLibrary()
        library.manifest.aiDrafts = [AIDraftRecord(kind: .snippetDraft, prompt: "p", generatedTitle: "t", generatedMarkdown: "m", providerName: "p", modelName: "m")]
        #expect(AIDraftRetentionPolicy.syncableCopy(of: library).manifest.aiDrafts.isEmpty)
        library.manifest.settings.onDeviceAI.syncAIDraftRecords = true
        #expect(AIDraftRetentionPolicy.syncableCopy(of: library).manifest.aiDrafts.count == 1)
    }
}
