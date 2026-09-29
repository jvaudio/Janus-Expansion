import JanusCore
import SwiftUI

/// AI: the opt-in switch, provider setup, a connection check, and the review boundary.
struct AISettingsPage: View {
    @EnvironmentObject private var store: JanusStore
    var theme: JanusTheme
    @State private var checkedAt: Date?

    var body: some View {
        let isEnabled = ai.isEnabled

        VStack(alignment: .leading, spacing: 22) {
            SettingsToggleCard(
                title: "AI-assisted drafting",
                subtitle: "Off by default. Every draft or metadata change requires your approval.",
                isOn: Binding(
                    get: { store.library.manifest.settings.aiAssistance.isEnabled },
                    set: { store.setAIAssistanceEnabled($0) }
                ),
                theme: theme
            )

            VStack(alignment: .leading, spacing: 22) {
                SettingsGroup(title: "Provider", theme: theme) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) {
                            providerLabel
                            providerPicker
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            providerLabel
                            providerPicker
                        }
                    }
                    .padding(.vertical, 12)
                    .padding(.horizontal, 18)

                    if ai.usesAppleFoundationModels {
                        SettingsRowRule(theme: theme)
                        readOnlyRow(label: "Model", value: AppleFoundationModelDraftingService.modelName)
                        SettingsRowRule(theme: theme)
                        readOnlyRow(label: "Runs on", value: "This Mac")
                        Text(store.aiProviderAvailabilityDescription)
                            .janusFont(theme, .xs)
                            .foregroundStyle(theme.faint)
                            .padding(.horizontal, 18)
                            .padding(.bottom, 14)
                    } else {
                        let defaults = AIProviderOption(providerName: ai.providerName)?.defaults
                        SettingsRowRule(theme: theme)
                        SettingsFieldRow(
                            label: "Model",
                            labelWidth: 160,
                            text: Binding(get: { ai.modelName }, set: { store.updateAIModelName($0) }),
                            placeholder: defaults?.model ?? "gpt-4o",
                            theme: theme
                        )
                        SettingsRowRule(theme: theme)
                        SettingsFieldRow(
                            label: "API endpoint",
                            labelWidth: 160,
                            text: Binding(get: { ai.endpointDescription }, set: { store.updateAIEndpointDescription($0) }),
                            placeholder: defaults?.endpoint ?? "https://api.openai.com/v1",
                            theme: theme
                        )
                        SettingsRowRule(theme: theme)
                        SettingsFieldRow(
                            label: "Credential reference",
                            labelWidth: 160,
                            text: Binding(get: { ai.apiKeyReference ?? "" }, set: { store.updateAIKeyReference($0) }),
                            placeholder: defaults?.credential ?? "$OPENAI_API_KEY",
                            theme: theme
                        )
                        Text("Janus stores only the credential reference — never the key. Resolved from Keychain or your environment at request time.")
                            .janusFont(theme, .xs)
                            .foregroundStyle(theme.faint)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 18)
                            .padding(.bottom, 14)
                    }
                }

                connectionBanner
            }
            .opacity(isEnabled ? 1 : 0.4)
            .disabled(!isEnabled)
            .animation(.easeOut(duration: 0.2), value: isEnabled)

            VStack(alignment: .leading, spacing: 5) {
                Text("AI output always passes through you")
                    .janusFont(theme, .m, .bold)
                Text("Drafts are stored separately, and Library Health proposals show exact before-and-after values before applying. Resolve with AI uses Apple Intelligence on device and never rewrites snippet bodies. Deterministic expansion, templates, and trigger matching never depend on AI.")
                    .janusFont(theme, .s, lineHeight: 1.5)
                    .foregroundStyle(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 17)
            .padding(.horizontal, 19)
            .janusSurface(theme.tint, cornerRadius: 16, border: theme.tintLine)
        }
        .onChange(of: ai) { _, _ in
            checkedAt = nil
        }
    }

    private var ai: AIAssistanceSettings {
        store.library.manifest.settings.aiAssistance
    }

    private var providerLabel: some View {
        Text("Provider")
            .janusFont(theme, .m)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var providerPicker: some View {
        CapsuleSegmented(
            options: AIProviderOption.allCases.map { SegmentOption(value: Optional($0), label: $0.label) },
            selection: Binding(
                get: { AIProviderOption(providerName: ai.providerName) },
                set: { option in
                    if let option {
                        selectProvider(option)
                    }
                }
            ),
            theme: theme,
            small: true,
            segmentHorizontalPadding: 12,
            accessibilityLabel: "AI provider"
        )
    }

    private func readOnlyRow(label: String, value: String) -> some View {
        HStack(spacing: 14) {
            Text(label)
                .janusFont(theme, .m)
                .frame(width: theme.s(160), alignment: .leading)
            Text(value)
                .janusFont(theme, .s, mono: true)
                .foregroundStyle(theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 18)
    }

    /// Switching providers fills in that provider's defaults unless the fields were customized.
    private func selectProvider(_ option: AIProviderOption) {
        let previous = AIProviderOption(providerName: ai.providerName)
        store.updateAIProviderName(option.providerName)
        guard let defaults = option.defaults else { return }

        let knownModels = Set(AIProviderOption.allCases.compactMap { $0.defaults?.model } + [AppleFoundationModelDraftingService.modelName])
        let knownEndpoints = Set(AIProviderOption.allCases.compactMap { $0.defaults?.endpoint } + ["On device"])
        let knownCredentials = Set(AIProviderOption.allCases.compactMap { $0.defaults?.credential })

        let settings = store.library.manifest.settings.aiAssistance
        if settings.modelName.isEmpty || knownModels.contains(settings.modelName) || previous == .appleIntelligence {
            store.updateAIModelName(defaults.model)
        }
        if settings.endpointDescription.isEmpty || knownEndpoints.contains(settings.endpointDescription) {
            store.updateAIEndpointDescription(defaults.endpoint)
        }
        let credential = settings.apiKeyReference ?? ""
        if credential.isEmpty || knownCredentials.contains(credential) {
            store.updateAIKeyReference(defaults.credential)
        }
    }

    // MARK: Connection

    private struct ConnectionStatus {
        var label: String
        var subtitle: String
        var color: Color
    }

    private var connection: ConnectionStatus {
        guard ai.isEnabled else {
            return ConnectionStatus(label: "Off", subtitle: "Turn on AI-assisted drafting to configure a provider.", color: theme.muted)
        }
        guard ai.isConfigured else {
            return ConnectionStatus(
                label: "Incomplete",
                subtitle: ai.usesAppleFoundationModels
                    ? "Apple Intelligence needs its on-device model."
                    : "Add a model and credential reference to finish setup.",
                color: theme.warn
            )
        }
        guard checkedAt != nil else {
            return ConnectionStatus(label: "Ready to test", subtitle: "Configuration looks complete. Run a test to confirm.", color: theme.accent)
        }
        if ai.usesAppleFoundationModels {
            let description = store.aiProviderAvailabilityDescription
            let isAvailable = description.hasPrefix("Available")
            return ConnectionStatus(label: isAvailable ? "Available" : "Unavailable", subtitle: description, color: isAvailable ? theme.ok : theme.warn)
        }
        return ConnectionStatus(
            label: "Configuration complete",
            subtitle: "Checked just now · \(ai.modelName)",
            color: theme.ok
        )
    }

    private var connectionBanner: some View {
        let status = connection
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(status.label)
                    .janusFont(theme, .m, .bold)
                    .foregroundStyle(status.color)
                Text(status.subtitle)
                    .janusFont(theme, .s)
                    .foregroundStyle(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Test Connection") {
                store.aiDraftStatus = store.aiProviderAvailabilityDescription
                checkedAt = Date()
            }
            .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .emphasized, horizontalPadding: 16, verticalPadding: 8))
            .disabled(!ai.isConfigured)
            .help("Check the provider configuration")
        }
        .padding(.vertical, 17)
        .padding(.horizontal, 19)
        .janusSurface(status.color.opacity(0.10), cornerRadius: 16, border: status.color.opacity(0.30))
    }
}

/// Providers offered in the segmented picker, with the design's default model, endpoint, and credential.
private enum AIProviderOption: CaseIterable, Hashable {
    case openAI
    case anthropic
    case google
    case local
    case appleIntelligence

    init?(providerName: String) {
        let name = providerName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch name {
        case "openai": self = .openAI
        case "anthropic": self = .anthropic
        case "google": self = .google
        case "local", "local (ollama)", "ollama": self = .local
        case AIAssistanceSettings.appleFoundationModelsProviderName.lowercased(): self = .appleIntelligence
        default: return nil
        }
    }

    var label: String {
        switch self {
        case .openAI: "OpenAI"
        case .anthropic: "Anthropic"
        case .google: "Google"
        case .local: "Local (Ollama)"
        case .appleIntelligence: "Apple Intelligence"
        }
    }

    var providerName: String {
        self == .appleIntelligence ? AIAssistanceSettings.appleFoundationModelsProviderName : label
    }

    var defaults: (model: String, endpoint: String, credential: String)? {
        switch self {
        case .openAI: ("gpt-4o", "https://api.openai.com/v1", "$OPENAI_API_KEY")
        case .anthropic: ("claude-sonnet-5", "https://api.anthropic.com/v1", "keychain:janus.anthropic")
        case .google: ("gemini-2.0-flash", "https://generativelanguage.googleapis.com/v1", "$GEMINI_API_KEY")
        case .local: ("llama3.1", "http://localhost:11434/v1", "none")
        case .appleIntelligence: nil
        }
    }
}
