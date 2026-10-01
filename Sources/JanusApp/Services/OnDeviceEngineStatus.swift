import Foundation
#if canImport(Translation)
import Translation
#endif

/// Live availability of the on-device engines listed in Settings → AI.
@MainActor
final class OnDeviceEngineStatus: ObservableObject {
    @Published private(set) var foundationModel = AppleFoundationModelMaintenanceService.availability()
    @Published private(set) var translationAvailable = false
    /// Languages with an installed Apple Translation model, once counted.
    @Published private(set) var installedTranslationLanguages: Int?

    private var didRefreshTranslation = false

    func refresh() {
        foundationModel = AppleFoundationModelMaintenanceService.availability()
        guard !didRefreshTranslation else { return }
        didRefreshTranslation = true
#if canImport(Translation)
        if #available(macOS 15.0, *) {
            translationAvailable = true
            Task { [weak self] in
                let count = await Self.countInstalledLanguages()
                self?.installedTranslationLanguages = count
            }
        }
#endif
    }

#if canImport(Translation)
    @available(macOS 15.0, *)
    private nonisolated static func countInstalledLanguages() async -> Int {
        let availability = LanguageAvailability()
        let languages = await availability.supportedLanguages
        let english = Locale.Language(identifier: "en")
        // English counts once any pair is installed: macOS downloads it too and lists it among
        // the Translation languages.
        var installed = Set<String>()
        for language in languages where language.minimalIdentifier != english.minimalIdentifier {
            if await availability.status(from: language, to: english) == .installed {
                installed.insert(language.minimalIdentifier)
                installed.insert(english.minimalIdentifier)
            }
        }
        return installed.count
    }
#endif
}
