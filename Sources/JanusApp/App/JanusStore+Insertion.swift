import AppKit
import Foundation
import JanusCore
import UniformTypeIdentifiers

extension JanusStore {
    // MARK: Undo (C7)

    /// Undo Last Expansion (⌥⌘Z). Only removes text Janus can verify; otherwise offers Copy Original.
    func undoLastExpansion() {
        expansionService.undoLastExpansion(settings: library.manifest.settings.insertion)
    }

    /// Copy Original: puts the last expansion's typed trigger on the clipboard.
    func copyOriginalOfLastExpansion() {
        expansionService.copyOriginalOfLastExpansion()
    }

    // MARK: Trigger behavior (C5)

    /// Writes a Trigger Behavior override to every trigger of the selected snippet.
    func updateSelectedSnippetTriggerBehavior(_ update: (inout SnippetTrigger) -> Void) {
        updateSelectedSnippet { snippet in
            for index in snippet.triggers.indices {
                update(&snippet.triggers[index])
            }
        }
    }

    /// The selected snippet's first trigger behavior, resolved against Settings → Insertion.
    func resolvedTriggerBehavior(for snippet: Snippet) -> ResolvedTriggerBehavior {
        let defaults = library.manifest.settings.insertion
        return snippet.triggers.first?.resolvedBehavior(defaults: defaults)
            ?? SnippetTrigger(kind: .prefix, value: "").resolvedBehavior(defaults: defaults)
    }

    func updateInsertionSettings(_ update: (inout InsertionSettings) -> Void) {
        update(&library.manifest.settings.insertion)
    }

    // MARK: App insertion profiles (C7)

    /// The method an app uses when it has no profile.
    var defaultInsertionMethod: AppInsertionMethod {
        library.manifest.settings.richPasteEnabled ? .pasteRichText : .pastePlainText
    }

    /// Use Type Characters: writes (or updates) the app's insertion profile with `method`.
    func applyInsertionFix(bundleIdentifier: String, appName: String, method: AppInsertionMethod = .typeCharacters) {
        let verified = method == .typeCharacters
            && InsertionTelemetry.typingVerified(in: expansionService.telemetry.records, bundleIdentifier: bundleIdentifier)
        updateInsertionSettings { settings in
            if let index = settings.appProfiles.firstIndex(where: {
                $0.bundleIdentifier.caseInsensitiveCompare(bundleIdentifier) == .orderedSame
            }) {
                settings.appProfiles[index].method = method
                settings.appProfiles[index].delayMilliseconds = method.defaultDelayMilliseconds
                settings.appProfiles[index].status = verified ? .tested : .untested
                settings.appProfiles[index].suggestedMethod = nil
                settings.appProfiles[index].suggestionReason = nil
            } else {
                settings.appProfiles.append(AppInsertionProfile(
                    bundleIdentifier: bundleIdentifier,
                    appName: appName,
                    method: method,
                    delayMilliseconds: method.defaultDelayMilliseconds,
                    status: verified ? .tested : .untested
                ))
            }
        }
    }

    func updateInsertionProfile(_ profileID: UUID, update: (inout AppInsertionProfile) -> Void) {
        updateInsertionSettings { settings in
            guard let index = settings.appProfiles.firstIndex(where: { $0.id == profileID }) else { return }
            update(&settings.appProfiles[index])
        }
    }

    func removeInsertionProfile(_ profileID: UUID) {
        updateInsertionSettings { settings in
            settings.appProfiles.removeAll { $0.id == profileID }
        }
    }

    /// + Add App: picks an application and adds a profile that pastes like every other app.
    func chooseAppForInsertionProfile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Add App"
        panel.message = "Choose an app to give its own insertion profile."
        guard panel.runModal() == .OK,
              let url = panel.url,
              let bundleIdentifier = Bundle(url: url)?.bundleIdentifier
        else {
            return
        }
        let appName = FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "", options: [.anchored, .backwards])
        addInsertionProfile(bundleIdentifier: bundleIdentifier, appName: appName)
    }

    func addInsertionProfile(bundleIdentifier: String, appName: String) {
        guard library.manifest.settings.insertion.appProfile(for: bundleIdentifier) == nil else { return }
        let method = defaultInsertionMethod
        updateInsertionSettings { settings in
            settings.appProfiles.append(AppInsertionProfile(
                bundleIdentifier: bundleIdentifier,
                appName: appName,
                method: method,
                delayMilliseconds: method.defaultDelayMilliseconds
            ))
        }
    }

    /// Run Compatibility Test / Test in <App>: inserts a test text into the app's focused field
    /// with `method` (the profile's method by default), then records the verified result.
    func runInsertionCompatibilityTest(bundleIdentifier: String, appName: String, method: AppInsertionMethod? = nil) {
        let profile = library.manifest.settings.insertion.appProfile(for: bundleIdentifier)
        let testMethod = method ?? profile?.method ?? defaultInsertionMethod
        let delay = testMethod == profile?.method
            ? (profile?.delayMilliseconds ?? testMethod.defaultDelayMilliseconds)
            : testMethod.defaultDelayMilliseconds
        expansionService.runCompatibilityTest(
            bundleIdentifier: bundleIdentifier,
            appName: appName,
            method: testMethod,
            delayMilliseconds: delay
        ) { [weak self] passed in
            guard let self, let passed else { return }
            guard let profile = self.library.manifest.settings.insertion.appProfile(for: bundleIdentifier),
                  profile.method == testMethod
            else {
                return
            }
            let failures = InsertionTelemetry.outstandingFailures(
                in: self.expansionService.telemetry.records,
                bundleIdentifier: bundleIdentifier,
                method: testMethod
            ).count
            self.updateInsertionProfile(profile.id) {
                $0.status = passed ? .tested : .failures(max(1, failures))
            }
        }
    }
}
