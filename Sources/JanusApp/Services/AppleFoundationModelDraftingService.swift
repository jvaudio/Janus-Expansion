#if canImport(FoundationModels)
import Foundation
import FoundationModels
import JanusCore

enum AppleFoundationModelDraftingService {
    static let modelName = "System Language Model"

    static func availabilityDescription() -> String {
        guard #available(macOS 26.0, *) else {
            return "Requires macOS 26 or later."
        }

        switch SystemLanguageModel.default.availability {
        case .available:
            return "Available on this Mac. Requests run on device."
        case .unavailable(.deviceNotEligible):
            return "This Mac does not support the on-device model."
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Turn on Apple Intelligence in System Settings."
        case .unavailable(.modelNotReady):
            return "The on-device model is still downloading or preparing."
        @unknown default:
            return "The on-device model is currently unavailable."
        }
    }

    static func createDraft(request: AIDraftRequest) async -> AIDraftGenerationStatus {
        guard #available(macOS 26.0, *) else {
            return .blocked("Apple Intelligence drafting requires macOS 26 or later.")
        }

        let model = SystemLanguageModel.default
        guard model.isAvailable else {
            return .blocked(availabilityDescription())
        }

        let prompt = request.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else {
            return .blocked("Enter a prompt before creating an AI draft.")
        }

        let input = String(request.inputText.prefix(12_000))
        let session = LanguageModelSession(
            model: model,
            instructions: "Draft reusable text for explicit human review. Return only the proposed draft. Never claim to execute actions or modify data."
        )
        let requestText = input.isEmpty
            ? prompt
            : "Task:\n\(prompt)\n\nUser-provided source text:\n\(input)"

        do {
            let response = try await session.respond(to: requestText)
            return AIAssistanceService.reviewDraft(
                request: request,
                generatedMarkdown: response.content,
                providerName: AIAssistanceSettings.appleFoundationModelsProviderName,
                modelName: modelName
            )
        } catch is CancellationError {
            return .blocked("On-device draft generation was canceled.")
        } catch {
            return .blocked("The on-device model could not create a draft. Try again after it becomes available.")
        }
    }
}
#else
import JanusCore

enum AppleFoundationModelDraftingService {
    static let modelName = "System Language Model"

    static func availabilityDescription() -> String {
        "Apple Intelligence drafting is unavailable in this build."
    }
}
#endif
