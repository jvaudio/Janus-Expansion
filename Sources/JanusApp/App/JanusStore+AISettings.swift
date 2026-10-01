import Foundation
import JanusCore

/// Settings → AI: on-device engine switches and the privacy and retention rules for AI drafts.
extension JanusStore {
    var onDeviceAISettings: OnDeviceAISettings {
        library.manifest.settings.onDeviceAI
    }

    /// Changes on-device AI settings and applies the retention rules right away.
    func updateOnDeviceAI(_ update: (inout OnDeviceAISettings) -> Void) {
        let previous = library.manifest.settings.onDeviceAI
        var settings = previous
        update(&settings)
        guard settings != previous else { return }
        library.manifest.settings.onDeviceAI = settings
        applyAIDraftRetention()

        if settings.semanticSearchEnabled != previous.semanticSearchEnabled {
            settings.semanticSearchEnabled ? rebuildSemanticIndex() : deleteSemanticIndex()
        } else if settings.semanticSearchEnabled, settings.indexSensitiveChannels != previous.indexSensitiveChannels {
            rebuildSemanticIndex()
        }
    }

    /// The draft as it may be stored under the current retention settings.
    func retainedAIDraft(_ draft: AIDraftRecord) -> AIDraftRecord {
        AIDraftRetentionPolicy.retained(draft, settings: library.manifest.settings.onDeviceAI)
    }

    /// Drops unreviewed drafts past their retention and strips source text when it isn't kept.
    func applyAIDraftRetention(now: Date = Date()) {
        let drafts = library.manifest.aiDrafts
        guard !drafts.isEmpty else { return }
        let retained = AIDraftRetentionPolicy.retainedDrafts(drafts, settings: library.manifest.settings.onDeviceAI, now: now)
        if retained != drafts {
            library.manifest.aiDrafts = retained
        }
    }

    /// Selecting a provider fills in its defaults. Apple Intelligence is the default provider.
    func selectAIProvider(_ providerName: String) {
        updateAIProviderName(providerName)
        if AIProviderPolicy.isOllama(providerName) {
            let endpoint = library.manifest.settings.aiAssistance.endpointDescription
            if endpoint.isEmpty || !AIProviderPolicy.isLoopbackEndpoint(endpoint) {
                updateAIEndpointDescription(AIProviderPolicy.ollamaDefaultEndpoint)
            }
        }
    }

    /// Turning AI drafting on with no provider chosen picks Apple Intelligence.
    func setAIAssistanceEnabledWithDefaultProvider(_ enabled: Bool) {
        setAIAssistanceEnabled(enabled)
        if enabled, library.manifest.settings.aiAssistance.providerName.trimmingCharacters(in: .whitespaces).isEmpty {
            updateAIProviderName(AIAssistanceSettings.appleFoundationModelsProviderName)
        }
    }
}
