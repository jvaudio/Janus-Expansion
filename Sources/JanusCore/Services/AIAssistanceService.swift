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

        if let problem = AIProviderPolicy.validationError(for: settings) {
            return .blocked(problem)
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

// MARK: - Provider policy

/// Rules a provider configuration must meet before any request is made. Ollama is allowed only
/// on this Mac: its endpoint must be a loopback address and its model must not be one of
/// Ollama's cloud-hosted models, which send text off the Mac.
public enum AIProviderPolicy {
    public static let ollamaProviderName = "Ollama"
    public static let ollamaDefaultEndpoint = "http://localhost:11434/v1"

    public static func isOllama(_ providerName: String) -> Bool {
        let name = providerName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return name == "ollama" || name == "local" || name == "local (ollama)"
    }

    /// True for `localhost`, `127.0.0.0/8`, and `::1`, with an http(s) scheme.
    public static func isLoopbackEndpoint(_ endpoint: String) -> Bool {
        let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              components.user == nil, components.password == nil,
              var host = components.host?.lowercased(), !host.isEmpty
        else { return false }
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if host == "localhost" || host == "::1" || host == "0:0:0:0:0:0:0:1" {
            return true
        }
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4, octets[0] == "127" else { return false }
        return octets.allSatisfy { octet in
            guard let value = Int(octet), String(value) == octet else { return false }
            return (0...255).contains(value)
        }
    }

    /// Ollama's hosted models are named like `gpt-oss:120b-cloud` or `glm-4.6:cloud`.
    public static func isCloudModelName(_ model: String) -> Bool {
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !name.isEmpty else { return false }
        if name.hasSuffix("-cloud") || name.hasSuffix(":cloud") { return true }
        if let tag = name.split(separator: ":").last, name.contains(":") {
            return tag == "cloud" || tag.hasSuffix("-cloud") || tag.hasPrefix("cloud-")
        }
        return false
    }

    /// Why the configuration can't be used, or nil when it can.
    public static func validationError(for settings: AIAssistanceSettings) -> String? {
        guard isOllama(settings.providerName) else { return nil }
        let endpoint = settings.endpointDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if !endpoint.isEmpty, !isLoopbackEndpoint(endpoint) {
            return "Ollama runs on this Mac only. Use a localhost endpoint such as \(ollamaDefaultEndpoint)."
        }
        if isCloudModelName(settings.modelName) {
            return "Ollama cloud models send text off this Mac. Choose a local model."
        }
        return nil
    }
}

// MARK: - Draft retention

/// Applies Settings → AI → Privacy & retention to AI draft records: source text is kept only
/// when allowed, unreviewed drafts expire after the chosen time, and draft records stay out of
/// GitHub Sync unless syncing them is on.
public enum AIDraftRetentionPolicy {
    public static func maximumAge(_ retention: DraftRetention) -> TimeInterval? {
        switch retention {
        case .oneDay: 86_400
        case .sevenDays: 7 * 86_400
        case .untilReviewed: nil
        }
    }

    /// The draft as it may be stored.
    public static func retained(_ draft: AIDraftRecord, settings: OnDeviceAISettings) -> AIDraftRecord {
        guard !settings.keepSourceTextWithDrafts, !draft.inputPreview.isEmpty else { return draft }
        var copy = draft
        copy.inputPreview = ""
        return copy
    }

    /// Drafts after pruning expired unreviewed drafts and stripping source text.
    public static func retainedDrafts(_ drafts: [AIDraftRecord], settings: OnDeviceAISettings, now: Date = Date()) -> [AIDraftRecord] {
        let limit = maximumAge(settings.unreviewedDraftRetention)
        return drafts
            .filter { draft in
                guard draft.status == .reviewRequired, let limit else { return true }
                return now.timeIntervalSince(draft.createdAt) < limit
            }
            .map { retained($0, settings: settings) }
    }

    /// A copy for GitHub Sync: AI draft records are left out unless syncing them is on.
    public static func syncableCopy(of library: JanusLibrary) -> JanusLibrary {
        guard !library.manifest.settings.onDeviceAI.syncAIDraftRecords else { return library }
        var copy = library
        copy.manifest.aiDrafts = []
        return copy
    }
}
