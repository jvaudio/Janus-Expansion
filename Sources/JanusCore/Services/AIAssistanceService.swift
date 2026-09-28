import Foundation

public struct AIDraftRequest: Equatable, Sendable {
    public var kind: AIDraftKind
    public var prompt: String
    public var inputText: String
    public var sourceSnippetID: UUID?
    public var defaultPrefix: String

    public init(
        kind: AIDraftKind,
        prompt: String,
        inputText: String = "",
        sourceSnippetID: UUID? = nil,
        defaultPrefix: String = ":"
    ) {
        self.kind = kind
        self.prompt = prompt
        self.inputText = inputText
        self.sourceSnippetID = sourceSnippetID
        self.defaultPrefix = defaultPrefix
    }
}

public enum AIDraftGenerationStatus: Equatable, Sendable {
    case ready(AIDraftRecord)
    case blocked(String)
}

public enum AIAssistanceService {
    public static func reviewDraft(
        request: AIDraftRequest,
        generatedMarkdown: String,
        providerName: String,
        modelName: String,
        now: Date = Date()
    ) -> AIDraftGenerationStatus {
        let prompt = request.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else {
            return .blocked("Enter a prompt before creating an AI draft.")
        }

        let markdown = generatedMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !markdown.isEmpty else {
            return .blocked("The AI provider returned an empty draft.")
        }

        let title = generatedTitle(for: request)
        return .ready(AIDraftRecord(
            kind: request.kind,
            sourceSnippetID: request.sourceSnippetID,
            prompt: prompt,
            inputPreview: preview(request.inputText),
            generatedTitle: title,
            generatedMarkdown: markdown,
            suggestedTriggers: suggestedTriggers(for: title, defaultPrefix: request.defaultPrefix),
            providerName: providerName,
            modelName: modelName,
            createdAt: now
        ))
    }

    public static func createDraft(
        request: AIDraftRequest,
        settings: AIAssistanceSettings,
        now: Date = Date()
    ) -> AIDraftGenerationStatus {
        guard settings.isEnabled else {
            return .blocked("AI assistance is disabled.")
        }

        guard settings.isConfigured else {
            return .blocked("Configure a provider, model, and key reference before creating AI drafts.")
        }

        let prompt = request.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else {
            return .blocked("Enter a prompt before creating an AI draft.")
        }

        let title = generatedTitle(for: request)
        let markdown = generatedMarkdown(for: request)
        return .ready(AIDraftRecord(
            kind: request.kind,
            sourceSnippetID: request.sourceSnippetID,
            prompt: prompt,
            inputPreview: preview(request.inputText),
            generatedTitle: title,
            generatedMarkdown: markdown,
            suggestedTriggers: suggestedTriggers(for: title, defaultPrefix: request.defaultPrefix),
            providerName: settings.providerName,
            modelName: settings.modelName,
            createdAt: now
        ))
    }

    public static func snippet(from draft: AIDraftRecord, defaultPrefix: String = ":") -> Snippet {
        Snippet(
            title: draft.generatedTitle,
            triggers: draft.suggestedTriggers.prefix(1).map {
                SnippetTrigger(kind: .prefix, value: normalizedTriggerValue($0, defaultPrefix: defaultPrefix), usesDefaultPrefix: true)
            },
            markdown: draft.generatedMarkdown,
            trust: .trusted
        )
    }

    public static func mark(_ draft: AIDraftRecord, status: AIDraftStatus, now: Date = Date()) -> AIDraftRecord {
        var copy = draft
        copy.status = status
        copy.reviewedAt = now
        return copy
    }

    private static func generatedTitle(for request: AIDraftRequest) -> String {
        let promptWords = request.prompt
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        let base = promptWords.prefix(4).joined(separator: " ")
        let fallback: String
        switch request.kind {
        case .snippetDraft:
            fallback = "AI Snippet Draft"
        case .rewriteSelection:
            fallback = "AI Rewrite Draft"
        case .summarizeSelection:
            fallback = "AI Summary Draft"
        case .variants:
            fallback = "AI Variant Draft"
        case .triggerSuggestions:
            fallback = "AI Trigger Draft"
        }
        return base.isEmpty ? fallback : base.capitalized
    }

    private static func generatedMarkdown(for request: AIDraftRequest) -> String {
        let input = request.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = request.prompt.trimmingCharacters(in: .whitespacesAndNewlines)

        switch request.kind {
        case .snippetDraft:
            return input.isEmpty ? prompt : "\(prompt)\n\n\(input)"
        case .rewriteSelection:
            return input.isEmpty ? prompt : "\(prompt)\n\n\(input)"
        case .summarizeSelection:
            return input.isEmpty ? "Summary: \(prompt)" : "Summary: \(input)"
        case .variants:
            return "- \(prompt)\n- \(input.isEmpty ? prompt : input)"
        case .triggerSuggestions:
            return suggestedTriggers(for: prompt, defaultPrefix: request.defaultPrefix).joined(separator: "\n")
        }
    }

    private static func suggestedTriggers(for title: String, defaultPrefix: String) -> [String] {
        guard let trigger = SnippetSuggestionService.suggestedTrigger(from: title, defaultPrefix: defaultPrefix) else {
            return []
        }
        return [trigger]
    }

    private static func normalizedTriggerValue(_ trigger: String, defaultPrefix: String) -> String {
        trigger.hasPrefix(defaultPrefix) ? String(trigger.dropFirst(defaultPrefix.count)) : trigger
    }

    private static func preview(_ value: String) -> String {
        let cleaned = value
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return String(cleaned.prefix(240))
    }
}
