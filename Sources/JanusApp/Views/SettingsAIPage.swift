import JanusCore
import SwiftUI

/// AI: the opt-in switch, provider setup, a connection check, the on-device engines, what Janus
/// keeps, and the review boundary.
struct AISettingsPage: View {
    @EnvironmentObject private var store: JanusStore
    var theme: JanusTheme
    @State private var checkedAt: Date?
    @StateObject private var engineStatus = OnDeviceEngineStatus()

    var body: some View {
        let isEnabled = ai.isEnabled

        VStack(alignment: .leading, spacing: 22) {
            SettingsToggleCard(
                title: "AI-assisted drafting",
                subtitle: "Off by default. Every draft or metadata change requires your approval.",
                isOn: Binding(
                    get: { store.library.manifest.settings.aiAssistance.isEnabled },
                    set: { store.setAIAssistanceEnabledWithDefaultProvider($0) }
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

                    if selectedProvider == .appleIntelligence {
                        SettingsRowRule(theme: theme)
                        readOnlyRow(label: "Model", value: "Foundation Model (on-device)")
                        SettingsRowRule(theme: theme)
                        readOnlyRow(label: "API endpoint", value: "On this Mac · no endpoint")
                        SettingsRowRule(theme: theme)
                        readOnlyRow(label: "Credential reference", value: "None needed")
                    } else {
                        let defaults = selectedProvider.defaults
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
                    }
                    Text("Janus stores only the credential reference — never the key. Resolved from Keychain or your environment at request time.")
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 18)
                        .padding(.bottom, 14)
                }

                connectionBanner
            }
            .opacity(isEnabled ? 1 : 0.4)
            .disabled(!isEnabled)
            .animation(.easeOut(duration: 0.2), value: isEnabled)

            enginesGroup

            retentionGroup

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
        .onAppear {
            engineStatus.refresh()
            store.applyAIDraftRetention()
        }
    }

    private var ai: AIAssistanceSettings {
        store.library.manifest.settings.aiAssistance
    }

    private var onDevice: OnDeviceAISettings {
        store.library.manifest.settings.onDeviceAI
    }

    /// Apple Intelligence is the default when no provider has been chosen.
    private var selectedProvider: AIProviderOption {
        AIProviderOption(providerName: ai.providerName) ?? .appleIntelligence
    }

    private var providerLabel: some View {
        Text("Provider")
            .janusFont(theme, .m)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var providerPicker: some View {
        CapsuleSegmented(
            options: AIProviderOption.allCases.map { SegmentOption(value: $0, label: $0.label) },
            selection: Binding(
                get: { selectedProvider },
                set: { selectProvider($0) }
            ),
            theme: theme,
            small: true,
            segmentHorizontalPadding: 12,
            accessibilityLabel: "AI provider"
        )
    }

    /// A value shown in the input well without being editable.
    private func readOnlyRow(label: String, value: String) -> some View {
        HStack(spacing: 14) {
            Text(label)
                .janusFont(theme, .m)
                .lineLimit(1)
                .frame(width: theme.s(160), alignment: .leading)
            Text(value)
                .janusFont(theme, .s, mono: true)
                .foregroundStyle(theme.text)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 9)
                .padding(.horizontal, 13)
                .janusSurface(theme.settingsField, cornerRadius: 10, border: theme.line)
                .accessibilityLabel("\(label), \(value)")
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 18)
    }

    /// Switching providers fills in that provider's defaults unless the fields were customized.
    private func selectProvider(_ option: AIProviderOption) {
        let previous = AIProviderOption(providerName: ai.providerName)
        store.selectAIProvider(option.providerName)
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
        if let problem = AIProviderPolicy.validationError(for: ai) {
            return ConnectionStatus(label: "Not allowed", subtitle: problem, color: theme.bad)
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
            .disabled(!ai.isConfigured || AIProviderPolicy.validationError(for: ai) != nil)
            .help("Check the provider configuration")
        }
        .padding(.vertical, 17)
        .padding(.horizontal, 19)
        .janusSurface(status.color.opacity(0.10), cornerRadius: 16, border: status.color.opacity(0.30))
    }

    // MARK: On-device engines

    /// "Ready" only when at least one language model is installed; with none installed,
    /// translation asks to download one first.
    private var translationStatus: String {
        guard engineStatus.translationAvailable else { return "Unavailable" }
        return engineStatus.installedTranslationLanguages == 0 ? "No languages" : "Ready"
    }

    private var translationStatusHelp: String {
        guard engineStatus.translationAvailable else { return "Apple Translation requires macOS 15 or later." }
        return engineStatus.installedTranslationLanguages == 0
            ? "Download languages in System Settings → General → Language & Region → Translation Languages."
            : ""
    }

    private var enginesGroup: some View {
        let fm = engineStatus.foundationModel
        let translationSub = engineStatus.installedTranslationLanguages.map {
            "Apple Translation · \($0) \($0 == 1 ? "language" : "languages") installed"
        } ?? "Apple Translation"

        return SettingsGroup(title: "On-device engines", theme: theme) {
            EngineRow(
                glyph: "⌕",
                tile: "#0A84FF",
                name: "Semantic search",
                subtitle: "Finds snippets by meaning in Quick Insert · on-device MiniLM embeddings",
                status: store.semanticIndexStatusText,
                statusColor: theme.ok,
                isOn: onDeviceBinding(\.semanticSearchEnabled),
                theme: theme
            )
            .contextMenu {
                Button("Rebuild Index") { store.rebuildSemanticIndex() }
                    .disabled(!onDevice.semanticSearchEnabled)
                Button("Delete Index", role: .destructive) { store.deleteSemanticIndex() }
            }
            SettingsRowRule(theme: theme)
            EngineRow(
                glyph: "✦",
                tile: "#BF5AF2",
                name: "Writing commands & templates",
                subtitle: "Apple Foundation Model · rewrite, template proposals, form assist",
                status: fm.isAvailable ? "Available" : "Unavailable",
                statusColor: fm.isAvailable ? theme.ok : theme.warn,
                statusHelp: fm.message,
                isOn: onDeviceBinding(\.writingCommandsEnabled),
                theme: theme
            )
            SettingsRowRule(theme: theme)
            EngineRow(
                glyph: "文",
                tile: "#30B0C7",
                name: "Translation",
                subtitle: translationSub,
                status: translationStatus,
                statusColor: translationStatus == "Ready" ? theme.ok : theme.warn,
                statusHelp: translationStatusHelp,
                isOn: onDeviceBinding(\.translationEnabled),
                theme: theme
            )
            SettingsRowRule(theme: theme)
            EngineRow(
                glyph: "◎",
                tile: "#FF9F0A",
                name: "Text recognition",
                subtitle: "Vision OCR for images and PDFs you drop into Janus",
                status: "Ready",
                statusColor: theme.ok,
                isOn: onDeviceBinding(\.textRecognitionEnabled),
                theme: theme
            )
            SettingsRowRule(theme: theme)
            Text("Expansion never waits on AI. These engines only run when you invoke search, a command, or a form assist.")
                .janusFont(theme, .xs)
                .foregroundStyle(theme.faint)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
                .padding(.horizontal, 18)
        }
    }

    // MARK: Privacy and retention

    private var retentionGroup: some View {
        SettingsGroup(title: "Privacy & retention", theme: theme) {
            SettingsRow(title: "Keep source text with drafts", subtitle: Text("Off: Janus stores only the draft you review"), theme: theme) {
                JanusToggle(isOn: onDeviceBinding(\.keepSourceTextWithDrafts), theme: theme, accessibilityLabel: "Keep source text with drafts")
            }
            GroupedDivider(theme: theme)
            SettingsRow(title: "Keep unreviewed drafts for", subtitle: nil as String?, theme: theme) {
                CapsuleSegmented(
                    options: DraftRetention.allCases.map { SegmentOption(value: $0, label: $0.label) },
                    selection: onDeviceBinding(\.unreviewedDraftRetention),
                    theme: theme,
                    small: true,
                    segmentHorizontalPadding: 12,
                    accessibilityLabel: "Keep unreviewed drafts for"
                )
            }
            GroupedDivider(theme: theme)
            SettingsRow(title: "Index sensitive channels for search", subtitle: Text("The index lives on this Mac and can be rebuilt or deleted anytime"), theme: theme) {
                JanusToggle(isOn: onDeviceBinding(\.indexSensitiveChannels), theme: theme, accessibilityLabel: "Index sensitive channels for search")
            }
            GroupedDivider(theme: theme)
            SettingsRow(title: "Sync AI draft records", subtitle: nil as String?, theme: theme) {
                JanusToggle(isOn: onDeviceBinding(\.syncAIDraftRecords), theme: theme, accessibilityLabel: "Sync AI draft records")
            }
            SettingsRowRule(theme: theme)
            Text("Running on this Mac doesn’t mean nothing leaves it: snippets you save still sync if GitHub Sync is on.")
                .janusFont(theme, .xs, lineHeight: 1.45)
                .foregroundStyle(theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
                .padding(.horizontal, 18)
        }
    }

    private func onDeviceBinding<Value: Equatable>(_ keyPath: WritableKeyPath<OnDeviceAISettings, Value>) -> Binding<Value> {
        Binding(
            get: { store.library.manifest.settings.onDeviceAI[keyPath: keyPath] },
            set: { value in store.updateOnDeviceAI { $0[keyPath: keyPath] = value } }
        )
    }
}

/// One on-device engine: a colored glyph tile, name and detail, a status capsule, and a switch.
private struct EngineRow: View {
    var glyph: String
    var tile: String
    var name: String
    var subtitle: String
    var status: String
    var statusColor: Color
    var statusHelp = ""
    @Binding var isOn: Bool
    var theme: JanusTheme

    var body: some View {
        HStack(spacing: 14) {
            InitialTile(text: glyph, color: Color(hex: tile), size: theme.s(34), cornerRadius: 9, fontSize: theme.size(.m))
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .janusFont(theme, .m, .semibold)
                    .lineLimit(1)
                Text(subtitle)
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            StatusCapsule(
                label: isOn ? status : "Off",
                color: isOn ? statusColor : theme.muted,
                theme: theme,
                fillOpacity: 0.14,
                weight: .emphasized,
                horizontalPadding: 10,
                verticalPadding: 3,
                fill: isOn ? nil : theme.surface
            )
            .help(isOn ? statusHelp : "")
            JanusToggle(isOn: $isOn, theme: theme, accessibilityLabel: name)
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 18)
        .accessibilityElement(children: .contain)
    }
}

/// Providers offered in the segmented picker, Apple Intelligence first, with the design's
/// default model, endpoint, and credential.
private enum AIProviderOption: CaseIterable, Hashable {
    case appleIntelligence
    case openAI
    case anthropic
    case google
    case ollama

    init?(providerName: String) {
        let name = providerName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch name {
        case "openai": self = .openAI
        case "anthropic": self = .anthropic
        case "google": self = .google
        case "local", "local (ollama)", "ollama": self = .ollama
        case AIAssistanceSettings.appleFoundationModelsProviderName.lowercased(): self = .appleIntelligence
        default: return nil
        }
    }

    var label: String {
        switch self {
        case .appleIntelligence: "Apple Intelligence"
        case .openAI: "OpenAI"
        case .anthropic: "Anthropic"
        case .google: "Google"
        case .ollama: AIProviderPolicy.ollamaProviderName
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
        case .ollama: ("llama3.1", AIProviderPolicy.ollamaDefaultEndpoint, "none")
        case .appleIntelligence: nil
        }
    }
}
