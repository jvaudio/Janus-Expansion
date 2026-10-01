import AppKit
import Combine
import Foundation
import JanusCore

/// Profiles (reusable client, project, and person details) and the in-memory invocation
/// session. Stored separately from the library; private values never sync.
///
/// Files, in `~/Library/Application Support/Janus/`:
/// - `profiles.json`: profiles and their monthly usage.
/// - `form-values.json`: remembered non-sensitive form values, per snippet.
/// The invocation session is memory only.
@MainActor
final class ProfileStore: ObservableObject {
    /// Settable from outside (for example a backup restore); every change is saved and, when
    /// "Sync profiles" is on, mirrored without private values.
    @Published var profiles: [JanusProfile] = [] {
        didSet {
            guard profiles != oldValue, !isLoading else { return }
            // Keep exactly one default, whoever assigned the list. (Assigning inside didSet
            // doesn't re-run the observer.)
            let normalized = ProfileSelection.normalizedDefaults(profiles)
            if normalized != profiles {
                profiles = normalized
            }
            saveProfiles()
            mirrorForSync()
        }
    }
    @Published private(set) var usage: [ProfileUsageRecord] = []
    /// Values shared across snippets. Never written to disk.
    @Published private(set) var session: InvocationSession?
    @Published private(set) var lastSaveError: String?

    /// Set by Quick Insert's ⌥↩ so the form it opens runs Fill from Selection with this text.
    var pendingSelectionFill: PendingSelectionFill?

    private var sessionProfile: UUID?

    private var remembered: [String: [String: String]] = [:]
    private var rememberDisabledSnippetIDs: Set<String> = []
    private var isLoading = false
    private let directory: URL
    private let writeQueue = DispatchQueue(label: "com.janusapp.profile-persistence", qos: .utility)

    private weak var store: JanusStore?
    private var librarySubscription: AnyCancellable?
    private var lastMirror: [JanusProfile]?

    static let colorPalette = ["#0A84FF", "#30B0C7", "#BF5AF2", "#FF9F0A", "#30D158", "#FF375F", "#AC8E68", "#5E5CE6"]

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Janus", isDirectory: true)
        load()
    }

    // MARK: Profiles

    var defaultProfile: JanusProfile? {
        profiles.first(where: \.isDefault) ?? profiles.first
    }

    func profile(id: UUID?) -> JanusProfile? {
        guard let id else { return nil }
        return profiles.first { $0.id == id }
    }

    /// The profile a form opens with for `bundleIdentifier`.
    func initialProfile(for bundleIdentifier: String?) -> JanusProfile? {
        ProfileSelection.initialProfile(profiles, bundleIdentifier: bundleIdentifier)
    }

    @discardableResult
    func addProfile() -> JanusProfile {
        let name = ProfileSelection.uniqueName("New Profile", existing: profiles.map(\.name))
        let profile = JanusProfile(
            name: name,
            colorHex: Self.colorPalette[profiles.count % Self.colorPalette.count],
            subtitle: "",
            variables: [ProfileVariable(key: "name", value: "")],
            isDefault: profiles.isEmpty
        )
        profiles.append(profile)
        return profile
    }

    func update(_ profile: JanusProfile) {
        guard let index = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        profiles[index] = profile
    }

    func update(_ id: UUID, _ change: (inout JanusProfile) -> Void) {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        var profile = profiles[index]
        change(&profile)
        profiles[index] = profile
    }

    @discardableResult
    func duplicate(_ id: UUID) -> JanusProfile? {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return nil }
        let source = profiles[index]
        var copy = source
        copy.id = UUID()
        copy.name = ProfileSelection.uniqueName("\(source.name) Copy", existing: profiles.map(\.name))
        copy.isDefault = false
        copy.variables = source.variables.map { ProfileVariable(key: $0.key, value: $0.value, isPrivate: $0.isPrivate) }
        profiles.insert(copy, at: index + 1)
        return copy
    }

    func delete(_ id: UUID) {
        profiles = ProfileSelection.normalizedDefaults(profiles.filter { $0.id != id })
        usage.removeAll { $0.profileID == id }
        saveProfiles()
    }

    func makeDefault(_ id: UUID) {
        profiles = profiles.map { profile in
            var copy = profile
            copy.isDefault = profile.id == id
            return copy
        }
    }

    func addVariable(to id: UUID) {
        update(id) { $0.variables.append(ProfileVariable(key: "", value: "")) }
    }

    func updateVariable(_ variableID: UUID, in id: UUID, _ change: (inout ProfileVariable) -> Void) {
        update(id) { profile in
            guard let index = profile.variables.firstIndex(where: { $0.id == variableID }) else { return }
            change(&profile.variables[index])
        }
    }

    func removeVariable(_ variableID: UUID, from id: UUID) {
        update(id) { $0.variables.removeAll { $0.id == variableID } }
    }

    func addSuggestedApp(_ bundleIdentifier: String, to id: UUID) {
        update(id) { profile in
            guard !profile.suggestInBundleIDs.contains(where: { $0.caseInsensitiveCompare(bundleIdentifier) == .orderedSame }) else { return }
            profile.suggestInBundleIDs.append(bundleIdentifier)
        }
    }

    func removeSuggestedApp(_ bundleIdentifier: String, from id: UUID) {
        update(id) { $0.suggestInBundleIDs.removeAll { $0 == bundleIdentifier } }
    }

    // MARK: Usage

    func recordUse(of profileID: UUID, at date: Date = Date()) {
        usage = ProfileUsage.pruned(usage + [ProfileUsageRecord(profileID: profileID, date: date)], now: date)
        saveProfiles()
    }

    func monthlyUseCount(for profileID: UUID, now: Date = Date()) -> Int {
        ProfileUsage.monthlyCount(usage, profileID: profileID, now: now)
    }

    // MARK: Invocation session

    /// Values shared from earlier forms, when sharing is on and the session hasn't expired.
    func sessionValues(settings: ProfileSettings, now: Date = Date()) -> [String: String] {
        guard settings.shareValuesAcrossSnippets, let session else { return [:] }
        // Expired values are dropped the next time the session is extended.
        return session.activeValues(at: now)
    }

    /// The profile the session's last form used, while the session is active. The next form
    /// opens with it, so profile values carry over along with typed ones.
    func sessionProfileID(settings: ProfileSettings, now: Date = Date()) -> UUID? {
        guard settings.shareValuesAcrossSnippets, let session, session.isActive(at: now),
              let id = sessionProfile, profile(id: id) != nil
        else { return nil }
        return id
    }

    /// Keeps `values` (and the profile in use) for the next snippets; the session lasts the
    /// Settings length from now.
    func keepForSession(_ values: [String: String], profileID: UUID?, settings: ProfileSettings, now: Date = Date()) {
        guard settings.shareValuesAcrossSnippets, !values.isEmpty || profileID != nil else { return }
        let current = session ?? InvocationSession(expiresAt: now)
        session = current.extended(with: values, minutes: settings.sessionLengthMinutes, at: now)
        sessionProfile = profileID
    }

    func clearSession() {
        session = nil
        sessionProfile = nil
    }

    // MARK: Remembered values

    func rememberedValues(for snippetID: UUID) -> [String: String] {
        remembered[snippetID.uuidString] ?? [:]
    }

    func isRememberingEnabled(for snippetID: UUID) -> Bool {
        !rememberDisabledSnippetIDs.contains(snippetID.uuidString)
    }

    /// Stores the remembered values for a snippet, or forgets them when remembering is off.
    func setRemembered(_ values: [String: String], for snippetID: UUID, enabled: Bool) {
        let key = snippetID.uuidString
        if enabled {
            rememberDisabledSnippetIDs.remove(key)
            let kept = values.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            remembered[key] = kept.isEmpty ? nil : kept
        } else {
            rememberDisabledSnippetIDs.insert(key)
            remembered[key] = nil
        }
        saveFormValues()
    }

    // MARK: Sync

    /// Connects to the library so profiles mirror into it when "Sync profiles" is on, and synced
    /// profiles from other Macs merge in. Safe to call more than once.
    func attach(to store: JanusStore) {
        guard librarySubscription == nil else { return }
        self.store = store
        librarySubscription = store.$library
            .map { ($0.manifest.settings.profiles.syncProfiles, $0.manifest.profiles) }
            .removeDuplicates { $0.0 == $1.0 && $0.1 == $1.1 }
            // `@Published` emits before the property changes; act once the change has landed.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] syncProfiles, incoming in
                self?.libraryDidChange(syncProfiles: syncProfiles, incoming: incoming)
            }
    }

    private func libraryDidChange(syncProfiles: Bool, incoming: [JanusProfile]) {
        guard let store else { return }
        guard syncProfiles else {
            lastMirror = nil
            // Stop sharing: remove the mirrored copies from the synced library.
            if !store.library.manifest.profiles.isEmpty {
                store.library.manifest.profiles = []
            }
            return
        }
        if incoming != lastMirror, !incoming.isEmpty {
            let merged = ProfileSync.merge(local: profiles, incoming: incoming)
            if merged != profiles {
                profiles = merged
            }
        }
        mirrorForSync()
    }

    private func mirrorForSync() {
        guard let store, store.library.manifest.settings.profiles.syncProfiles else { return }
        let mirror = ProfileSync.mirror(profiles)
        lastMirror = mirror
        if store.library.manifest.profiles != mirror {
            store.library.manifest.profiles = mirror
        }
    }

    // MARK: Persistence

    private var profilesURL: URL { directory.appendingPathComponent("profiles.json") }
    private var formValuesURL: URL { directory.appendingPathComponent("form-values.json") }

    private struct ProfilesFile: Codable {
        var version = 1
        var profiles: [JanusProfile]
        var usage: [ProfileUsageRecord]

        init(profiles: [JanusProfile], usage: [ProfileUsageRecord]) {
            self.profiles = profiles
            self.usage = usage
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
            profiles = try container.decodeIfPresent([JanusProfile].self, forKey: .profiles) ?? []
            usage = try container.decodeIfPresent([ProfileUsageRecord].self, forKey: .usage) ?? []
        }
    }

    private struct FormValuesFile: Codable {
        var version = 1
        var remembered: [String: [String: String]]
        var rememberDisabled: [String]

        init(remembered: [String: [String: String]], rememberDisabled: [String]) {
            self.remembered = remembered
            self.rememberDisabled = rememberDisabled
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
            remembered = try container.decodeIfPresent([String: [String: String]].self, forKey: .remembered) ?? [:]
            rememberDisabled = try container.decodeIfPresent([String].self, forKey: .rememberDisabled) ?? []
        }
    }

    private func load() {
        isLoading = true
        defer { isLoading = false }

        if let data = try? Data(contentsOf: profilesURL) {
            do {
                let file = try JSONDecoder.profileStore.decode(ProfilesFile.self, from: data)
                profiles = ProfileSelection.normalizedDefaults(file.profiles)
                usage = ProfileUsage.pruned(file.usage)
            } catch {
                lastSaveError = "Janus could not read profiles.json: \(error.localizedDescription)"
                NSLog("Janus could not load profiles: \(error.localizedDescription)")
            }
        } else {
            profiles = [Self.seedProfile()]
            isLoading = false
            saveProfiles()
        }

        if let data = try? Data(contentsOf: formValuesURL),
           let file = try? JSONDecoder.profileStore.decode(FormValuesFile.self, from: data) {
            remembered = file.remembered
            rememberDisabledSnippetIDs = Set(file.rememberDisabled)
        }
    }

    /// The first-run profile, from this Mac's account: "Personal", "You · <full name>".
    private static func seedProfile() -> JanusProfile {
        let fullName = NSFullUserName().trimmingCharacters(in: .whitespaces)
        let name = fullName.isEmpty ? NSUserName() : fullName
        return JanusProfile(
            name: "Personal",
            colorHex: "#BF5AF2",
            subtitle: "You · \(name)",
            variables: [ProfileVariable(key: "name", value: name)],
            isDefault: true
        )
    }

    private func saveProfiles() {
        let file = ProfilesFile(profiles: profiles, usage: usage)
        write(file, to: profilesURL)
    }

    private func saveFormValues() {
        let file = FormValuesFile(remembered: remembered, rememberDisabled: rememberDisabledSnippetIDs.sorted())
        write(file, to: formValuesURL)
    }

    private func write<Value: Encodable>(_ value: Value, to url: URL) {
        let data: Data
        do {
            data = try JSONEncoder.profileStore.encode(value)
        } catch {
            lastSaveError = error.localizedDescription
            return
        }
        let directory = directory
        writeQueue.async { [weak self] in
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
                try data.write(to: url, options: [.atomic, .completeFileProtection])
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            } catch {
                let message = error.localizedDescription
                NSLog("Janus could not save \(url.lastPathComponent): \(message)")
                Task { @MainActor in
                    self?.lastSaveError = message
                }
            }
        }
    }
}

/// A Fill from Selection request waiting for its snippet's form to open.
struct PendingSelectionFill {
    var snippetID: UUID
    /// The selection Quick Insert captured, or nil to read it when the form opens.
    var selection: String?
    var requestedAt: Date
}

private extension JSONEncoder {
    static var profileStore: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension JSONDecoder {
    static var profileStore: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
