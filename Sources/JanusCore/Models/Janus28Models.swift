import Foundation

// MARK: - Trigger behavior (C5)

/// When a typed trigger expands: as soon as it is complete, or only after a delimiter.
public enum TriggerExpandMode: String, Codable, CaseIterable, Sendable {
    case immediately
    case afterDelimiter
}

/// How letter case affects matching. `propagate` also carries the typed case into the output.
public enum TriggerCaseMode: String, Codable, CaseIterable, Sendable {
    case match
    case ignore
    case propagate
}

/// Characters that complete a trigger in `afterDelimiter` mode.
public enum TriggerDelimiter: String, Codable, CaseIterable, Sendable {
    case space
    case tab
    case `return`
    case punctuation

    public func matches(_ character: Character) -> Bool {
        switch self {
        case .space:
            return character == " "
        case .tab:
            return character == "\t"
        case .return:
            return character == "\n" || character == "\r"
        case .punctuation:
            return character.unicodeScalars.allSatisfy { CharacterSet.punctuationCharacters.contains($0) }
        }
    }
}

/// A named regex capture that feeds a template value, optionally validated.
public struct TriggerCapture: Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var label: String?
    /// A regular expression the captured text must match in full, or nil for any value.
    public var validationPattern: String?

    public init(name: String, label: String? = nil, validationPattern: String? = nil) {
        self.name = name
        self.label = label
        self.validationPattern = validationPattern
    }
}

/// A trigger's behavior after applying the Settings → Insertion defaults to its overrides.
public struct ResolvedTriggerBehavior: Equatable, Sendable {
    public var expandMode: TriggerExpandMode
    public var caseMode: TriggerCaseMode
    public var keepDelimiter: Bool
    public var wholeWord: Bool
    public var allowsLiteralBypass: Bool
    public var delimiters: Set<TriggerDelimiter>
    public var literalBypassCharacter: String

    public init(
        expandMode: TriggerExpandMode = .immediately,
        caseMode: TriggerCaseMode = .match,
        keepDelimiter: Bool = false,
        wholeWord: Bool = false,
        allowsLiteralBypass: Bool = true,
        delimiters: Set<TriggerDelimiter> = InsertionSettings.defaultDelimiters,
        literalBypassCharacter: String = InsertionSettings.defaultLiteralBypassCharacter
    ) {
        self.expandMode = expandMode
        self.caseMode = caseMode
        self.keepDelimiter = keepDelimiter
        self.wholeWord = wholeWord
        self.allowsLiteralBypass = allowsLiteralBypass
        self.delimiters = delimiters
        self.literalBypassCharacter = literalBypassCharacter
    }

    /// True when `character` completes a trigger under these delimiters.
    public func isDelimiter(_ character: Character) -> Bool {
        delimiters.contains { $0.matches(character) }
    }
}

public extension SnippetTrigger {
    /// Applies `defaults` to every behavior this trigger does not override.
    func resolvedBehavior(defaults: InsertionSettings) -> ResolvedTriggerBehavior {
        ResolvedTriggerBehavior(
            expandMode: expandMode ?? defaults.expandMode,
            caseMode: caseMode ?? defaults.caseMode,
            keepDelimiter: keepDelimiter ?? defaults.keepDelimiter,
            wholeWord: wordBoundary,
            allowsLiteralBypass: allowsLiteralBypass,
            delimiters: Set(defaults.delimiters),
            literalBypassCharacter: defaults.literalBypassCharacter
        )
    }

    /// The design's name for `wordBoundary`.
    var wholeWord: Bool {
        get { wordBoundary }
        set { wordBoundary = newValue }
    }
}

// MARK: - Insertion defaults and app profiles (C5, C7)

public enum AppInsertionMethod: String, Codable, CaseIterable, Sendable {
    case pasteRichText
    case pastePlainText
    case typeCharacters

    public var label: String {
        switch self {
        case .pasteRichText: "Paste · Rich text"
        case .pastePlainText: "Paste · Plain text"
        case .typeCharacters: "Type characters"
        }
    }
}

/// The result of the last compatibility check for an app, if any.
public enum AppInsertionTestStatus: Codable, Equatable, Sendable {
    case untested
    case tested
    case failures(Int)
}

/// Per-app insertion behavior, usually written from an Expansion Diagnostics suggestion.
public struct AppInsertionProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var bundleIdentifier: String
    public var appName: String
    public var method: AppInsertionMethod
    /// Paste settle delay, or the per-character delay when typing characters.
    public var delayMilliseconds: Int
    public var status: AppInsertionTestStatus
    /// A method Diagnostics recommends after recorded failures, shown as a one-click fix.
    public var suggestedMethod: AppInsertionMethod?
    /// The recorded cause behind `suggestedMethod`, copied from telemetry. Never invented.
    public var suggestionReason: String?

    public init(
        id: UUID = UUID(),
        bundleIdentifier: String,
        appName: String,
        method: AppInsertionMethod,
        delayMilliseconds: Int = 40,
        status: AppInsertionTestStatus = .untested,
        suggestedMethod: AppInsertionMethod? = nil,
        suggestionReason: String? = nil
    ) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.method = method
        self.delayMilliseconds = delayMilliseconds
        self.status = status
        self.suggestedMethod = suggestedMethod
        self.suggestionReason = suggestionReason
    }
}

/// Settings → Insertion. Individual triggers can override the trigger defaults.
public struct InsertionSettings: Codable, Equatable, Sendable {
    public static let defaultDelimiters: Set<TriggerDelimiter> = [.space, .tab, .return]
    public static let defaultLiteralBypassCharacter = "\\"

    public var expandMode: TriggerExpandMode
    public var delimiters: [TriggerDelimiter]
    public var keepDelimiter: Bool
    public var caseMode: TriggerCaseMode
    public var literalBypassCharacter: String
    public var appProfiles: [AppInsertionProfile]
    public var undoLastExpansionEnabled: Bool
    public var matchIndentationInCodeEditors: Bool
    /// ⌥⇧C (Save Selection) and ⌥⇧R (Rewrite Selection) in every app. Those keys type
    /// characters such as Ç on some layouts, so they can be turned off.
    public var systemWideShortcutsEnabled: Bool
    /// ⌃1…⌃9 insert pinned snippets in every app.
    public var pinnedShortcutsEnabled: Bool

    public init(
        expandMode: TriggerExpandMode = .immediately,
        delimiters: [TriggerDelimiter] = TriggerDelimiter.allCases.filter { defaultDelimiters.contains($0) },
        keepDelimiter: Bool = false,
        caseMode: TriggerCaseMode = .match,
        literalBypassCharacter: String = InsertionSettings.defaultLiteralBypassCharacter,
        appProfiles: [AppInsertionProfile] = [],
        undoLastExpansionEnabled: Bool = true,
        matchIndentationInCodeEditors: Bool = false,
        systemWideShortcutsEnabled: Bool = true,
        pinnedShortcutsEnabled: Bool = true
    ) {
        self.expandMode = expandMode
        self.delimiters = delimiters
        self.keepDelimiter = keepDelimiter
        self.caseMode = caseMode
        self.literalBypassCharacter = literalBypassCharacter
        self.appProfiles = appProfiles
        self.undoLastExpansionEnabled = undoLastExpansionEnabled
        self.matchIndentationInCodeEditors = matchIndentationInCodeEditors
        self.systemWideShortcutsEnabled = systemWideShortcutsEnabled
        self.pinnedShortcutsEnabled = pinnedShortcutsEnabled
    }

    public static let `default` = InsertionSettings()

    private enum CodingKeys: String, CodingKey {
        case expandMode, delimiters, keepDelimiter, caseMode, literalBypassCharacter
        case appProfiles, undoLastExpansionEnabled, matchIndentationInCodeEditors
        case systemWideShortcutsEnabled, pinnedShortcutsEnabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = InsertionSettings.default
        expandMode = try container.decodeIfPresent(TriggerExpandMode.self, forKey: .expandMode) ?? fallback.expandMode
        delimiters = try container.decodeIfPresent([TriggerDelimiter].self, forKey: .delimiters) ?? fallback.delimiters
        keepDelimiter = try container.decodeIfPresent(Bool.self, forKey: .keepDelimiter) ?? fallback.keepDelimiter
        caseMode = try container.decodeIfPresent(TriggerCaseMode.self, forKey: .caseMode) ?? fallback.caseMode
        literalBypassCharacter = try container.decodeIfPresent(String.self, forKey: .literalBypassCharacter) ?? fallback.literalBypassCharacter
        appProfiles = try container.decodeIfPresent([AppInsertionProfile].self, forKey: .appProfiles) ?? []
        undoLastExpansionEnabled = try container.decodeIfPresent(Bool.self, forKey: .undoLastExpansionEnabled) ?? fallback.undoLastExpansionEnabled
        matchIndentationInCodeEditors = try container.decodeIfPresent(Bool.self, forKey: .matchIndentationInCodeEditors) ?? fallback.matchIndentationInCodeEditors
        systemWideShortcutsEnabled = try container.decodeIfPresent(Bool.self, forKey: .systemWideShortcutsEnabled) ?? fallback.systemWideShortcutsEnabled
        pinnedShortcutsEnabled = try container.decodeIfPresent(Bool.self, forKey: .pinnedShortcutsEnabled) ?? fallback.pinnedShortcutsEnabled
    }

    public func appProfile(for bundleIdentifier: String?) -> AppInsertionProfile? {
        guard let bundleIdentifier else { return nil }
        return appProfiles.first { $0.bundleIdentifier.caseInsensitiveCompare(bundleIdentifier) == .orderedSame }
    }
}

// MARK: - Choice groups (C6)

public enum ChoiceGroupRanking: String, Codable, CaseIterable, Sendable {
    /// Trusted choices are ranked by the focused app and recent use.
    case contextAndRecency
    /// Choices keep the order the user set.
    case manualOrder
}

/// One trigger that intentionally offers several snippets. Members are excluded from
/// duplicate-trigger warnings for that trigger.
public struct ChoiceGroup: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// The effective trigger, for example `:sig`.
    public var trigger: String
    public var name: String
    public var memberIDs: [UUID]
    public var ranking: ChoiceGroupRanking

    public init(
        id: UUID = UUID(),
        trigger: String,
        name: String = "",
        memberIDs: [UUID],
        ranking: ChoiceGroupRanking = .contextAndRecency
    ) {
        self.id = id
        self.trigger = trigger
        self.name = name
        self.memberIDs = memberIDs
        self.ranking = ranking
    }
}

// MARK: - Smart collections (C8)

/// One predicate of a smart collection rule.
public enum SmartCollectionCondition: Codable, Equatable, Hashable, Sendable {
    case tag(UUID)
    case folder(UUID)
    /// Scoped to, or recently used in, the app with this bundle identifier.
    case app(String)
    case channel(UUID)
    case trust([TrustState])
    case hasAction
    case reviewPending
    /// No expansions in the last N days.
    case unusedForDays(Int)
    /// At least N expansions in total.
    case usedAtLeast(Int)
}

public struct SmartCollectionRule: Codable, Equatable, Sendable {
    public var conditions: [SmartCollectionCondition]
    /// True: every condition must hold. False: any condition may hold.
    public var matchesAll: Bool

    public init(conditions: [SmartCollectionCondition], matchesAll: Bool = true) {
        self.conditions = conditions
        self.matchesAll = matchesAll
    }
}

/// A saved filter over the library, optionally with a prefix that makes its snippets
/// expand as prefix + trigger.
public struct SmartCollection: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var rule: SmartCollectionRule
    public var prefix: String?

    public init(id: UUID = UUID(), name: String, rule: SmartCollectionRule, prefix: String? = nil) {
        self.id = id
        self.name = name
        self.rule = rule
        self.prefix = prefix
    }
}

// MARK: - Profiles and sessions (C4)

public struct ProfileVariable: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// The key after `profile.`, for example `name` in `{{profile.name}}`.
    public var key: String
    public var value: String
    /// Private values stay on this Mac and never sync.
    public var isPrivate: Bool

    public init(id: UUID = UUID(), key: String, value: String, isPrivate: Bool = false) {
        self.id = id
        self.key = key
        self.value = value
        self.isPrivate = isPrivate
    }

    public var token: String { "{{profile.\(key)}}" }
}

/// Reusable details for a client, project, or person. Profiles are separate from channels.
public struct JanusProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var colorHex: String
    /// The card subtitle, for example "Client · Priya Shah".
    public var subtitle: String
    public var variables: [ProfileVariable]
    /// Bundle identifiers of apps where this profile is suggested first.
    public var suggestInBundleIDs: [String]
    public var isDefault: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        colorHex: String,
        subtitle: String = "",
        variables: [ProfileVariable] = [],
        suggestInBundleIDs: [String] = [],
        isDefault: Bool = false
    ) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.subtitle = subtitle
        self.variables = variables
        self.suggestInBundleIDs = suggestInBundleIDs
        self.isDefault = isDefault
    }

    /// Up to two initials from the name, for the avatar.
    public var initials: String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "-" }).prefix(2)
        let letters = words.compactMap(\.first).map { String($0).uppercased() }
        return letters.isEmpty ? "?" : letters.joined()
    }

    /// `profile.<key>` → value, for template rendering.
    public var templateVariables: [String: String] {
        var values: [String: String] = [:]
        for variable in variables where !variable.key.isEmpty {
            values["profile.\(variable.key)"] = variable.value
        }
        return values
    }

    /// A copy without private values, safe to sync.
    public var withoutPrivateValues: JanusProfile {
        var copy = self
        copy.variables = variables.filter { !$0.isPrivate }
        return copy
    }
}

public struct ProfileSettings: Codable, Equatable, Sendable {
    public static let sessionLengthChoices = [5, 10, 30]

    public var shareValuesAcrossSnippets: Bool
    public var sessionLengthMinutes: Int
    public var syncProfiles: Bool

    public init(shareValuesAcrossSnippets: Bool = true, sessionLengthMinutes: Int = 10, syncProfiles: Bool = false) {
        self.shareValuesAcrossSnippets = shareValuesAcrossSnippets
        self.sessionLengthMinutes = sessionLengthMinutes
        self.syncProfiles = syncProfiles
    }

    public static let `default` = ProfileSettings()
}

/// Where a form value came from, in precedence order: earlier sources win.
public enum FormValueSource: Int, Codable, CaseIterable, Comparable, Sendable {
    case typed = 1
    case captured = 2
    case profile = 3
    case remembered = 4
    case fieldDefault = 5

    public static func < (lhs: FormValueSource, rhs: FormValueSource) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Values shared across snippets for a short time. Kept in memory only.
public struct InvocationSession: Equatable, Sendable {
    public var values: [String: String]
    public var expiresAt: Date

    public init(values: [String: String] = [:], expiresAt: Date) {
        self.values = values
        self.expiresAt = expiresAt
    }

    public func isActive(at date: Date = Date()) -> Bool {
        date < expiresAt
    }
}

// MARK: - History, trash, and backups (C9)

public enum SnippetVersionSource: Codable, Equatable, Sendable {
    case thisMac
    case synced(deviceName: String)
    case imported(sourceName: String)
    case restored

    public var label: String {
        switch self {
        case .thisMac: "This Mac"
        case let .synced(deviceName): "Synced from \(deviceName)"
        case let .imported(sourceName): "Imported from \(sourceName)"
        case .restored: "Restored on this Mac"
        }
    }
}

/// What kind of change a version records, which also picks its timeline dot.
public enum SnippetVersionChange: String, Codable, CaseIterable, Sendable {
    case created
    case edited
    case synced
    case restored
}

/// A point-in-time copy of one snippet. Action grants live in the manifest, not here,
/// so restoring a version can never restore an execution grant.
public struct SnippetVersion: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var snippetID: UUID
    public var date: Date
    public var source: SnippetVersionSource
    public var change: SnippetVersionChange
    /// Plain-language summary, for example "Added a second trigger".
    public var summary: String
    public var snapshot: Snippet

    public init(
        id: UUID = UUID(),
        snippetID: UUID,
        date: Date = Date(),
        source: SnippetVersionSource = .thisMac,
        change: SnippetVersionChange = .edited,
        summary: String,
        snapshot: Snippet
    ) {
        self.id = id
        self.snippetID = snippetID
        self.date = date
        self.source = source
        self.change = change
        self.summary = summary
        self.snapshot = snapshot
    }
}

/// A snippet in Recently Deleted.
public struct DeletedSnippet: Codable, Equatable, Identifiable, Sendable {
    public var snippet: Snippet
    public var deletedAt: Date
    /// The folder or channel name it was deleted from, for the row's meta line.
    public var originName: String?

    public init(snippet: Snippet, deletedAt: Date = Date(), originName: String? = nil) {
        self.snippet = snippet
        self.deletedAt = deletedAt
        self.originName = originName
    }

    public var id: UUID { snippet.id }
}

/// Why a backup was taken. Older records without a kind decode as `.manual`.
public enum BackupKind: String, Codable, CaseIterable, Sendable {
    case automatic
    case manual
    /// The safety copy of the current library taken just before a backup is restored.
    case beforeRestore
}

public struct BackupRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var date: Date
    public var snippetCount: Int
    public var assetCount: Int
    public var byteSize: Int64
    public var path: String
    public var kind: BackupKind

    public init(
        id: UUID = UUID(),
        date: Date,
        snippetCount: Int,
        assetCount: Int,
        byteSize: Int64,
        path: String,
        kind: BackupKind = .manual
    ) {
        self.id = id
        self.date = date
        self.snippetCount = snippetCount
        self.assetCount = assetCount
        self.byteSize = byteSize
        self.path = path
        self.kind = kind
    }

    enum CodingKeys: String, CodingKey {
        case id, date, snippetCount, assetCount, byteSize, path, kind
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        date = try container.decode(Date.self, forKey: .date)
        snippetCount = try container.decodeIfPresent(Int.self, forKey: .snippetCount) ?? 0
        assetCount = try container.decodeIfPresent(Int.self, forKey: .assetCount) ?? 0
        byteSize = try container.decodeIfPresent(Int64.self, forKey: .byteSize) ?? 0
        path = try container.decodeIfPresent(String.self, forKey: .path) ?? ""
        kind = try container.decodeIfPresent(BackupKind.self, forKey: .kind) ?? .manual
    }
}

public enum BackupFrequency: String, Codable, CaseIterable, Sendable {
    case hourly
    case daily
    case weekly

    public var label: String {
        switch self {
        case .hourly: "Hourly"
        case .daily: "Daily"
        case .weekly: "Weekly"
        }
    }

    public var interval: TimeInterval {
        switch self {
        case .hourly: 3_600
        case .daily: 86_400
        case .weekly: 604_800
        }
    }
}

public struct BackupSettings: Codable, Equatable, Sendable {
    public static let keepDayChoices = [7, 30, 90]
    /// nil means unlimited.
    public static let versionLimitChoices: [Int?] = [25, 50, nil]
    /// nil means never empty automatically.
    public static let trashRetentionChoices: [Int?] = [7, 30, nil]

    public var automaticBackups: Bool
    public var frequency: BackupFrequency
    public var keepDays: Int
    public var versionsPerSnippet: Int?
    public var trashRetentionDays: Int?

    public init(
        automaticBackups: Bool = true,
        frequency: BackupFrequency = .daily,
        keepDays: Int = 30,
        versionsPerSnippet: Int? = 50,
        trashRetentionDays: Int? = 30
    ) {
        self.automaticBackups = automaticBackups
        self.frequency = frequency
        self.keepDays = keepDays
        self.versionsPerSnippet = versionsPerSnippet
        self.trashRetentionDays = trashRetentionDays
    }

    public static let `default` = BackupSettings()

    enum CodingKeys: String, CodingKey {
        case automaticBackups, frequency, keepDays, versionsPerSnippet, trashRetentionDays
    }
}

// MARK: - Writing commands and style (A4, A6)

public enum WritingCommandKind: Codable, Equatable, Hashable, Sendable {
    case shorter
    case clearer
    case moreDiplomatic
    case fixGrammar
    case notesToBullets
    case bulletsToEmail
    /// Translate into the language with this BCP 47 identifier, for example `es`.
    case translate(languageIdentifier: String)
    /// A user-written instruction.
    case custom(instruction: String)

    public var isTranslation: Bool {
        if case .translate = self { return true }
        return false
    }
}

public struct WritingCommand: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var kind: WritingCommandKind
    /// Display shortcut, for example "⌥1".
    public var shortcut: String?
    public var styleProfileID: UUID?

    public init(id: UUID = UUID(), name: String, kind: WritingCommandKind, shortcut: String? = nil, styleProfileID: UUID? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.shortcut = shortcut
        self.styleProfileID = styleProfileID
    }

    public static let defaults: [WritingCommand] = [
        WritingCommand(id: UUID(uuidString: "00000000-0000-0000-0000-000000000401")!, name: "Shorter", kind: .shorter, shortcut: "⌥1"),
        WritingCommand(id: UUID(uuidString: "00000000-0000-0000-0000-000000000402")!, name: "Clearer", kind: .clearer, shortcut: "⌥2"),
        WritingCommand(id: UUID(uuidString: "00000000-0000-0000-0000-000000000403")!, name: "More diplomatic", kind: .moreDiplomatic, shortcut: "⌥3"),
        WritingCommand(id: UUID(uuidString: "00000000-0000-0000-0000-000000000404")!, name: "Fix grammar", kind: .fixGrammar, shortcut: "⌥4"),
        WritingCommand(id: UUID(uuidString: "00000000-0000-0000-0000-000000000405")!, name: "Notes → bullets", kind: .notesToBullets),
        WritingCommand(id: UUID(uuidString: "00000000-0000-0000-0000-000000000406")!, name: "Bullets → email", kind: .bulletsToEmail),
        WritingCommand(id: UUID(uuidString: "00000000-0000-0000-0000-000000000407")!, name: "Translate → Spanish", kind: .translate(languageIdentifier: "es"))
    ]
}

/// A short local description of the user's voice, built from examples they chose.
/// No fine-tuning and no continuous reading of the user's text.
public struct StyleProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// For example "friendly, concise".
    public var styleDescription: String
    public var exampleSnippetIDs: [UUID]
    public var isEnabled: Bool

    public init(id: UUID = UUID(), name: String, styleDescription: String, exampleSnippetIDs: [UUID] = [], isEnabled: Bool = true) {
        self.id = id
        self.name = name
        self.styleDescription = styleDescription
        self.exampleSnippetIDs = exampleSnippetIDs
        self.isEnabled = isEnabled
    }
}

// MARK: - On-device engines and retention (§5)

public enum DraftRetention: String, Codable, CaseIterable, Sendable {
    case oneDay
    case sevenDays
    case untilReviewed

    public var label: String {
        switch self {
        case .oneDay: "1 day"
        case .sevenDays: "7 days"
        case .untilReviewed: "Until reviewed"
        }
    }
}

public struct OnDeviceAISettings: Codable, Equatable, Sendable {
    public var semanticSearchEnabled: Bool
    public var writingCommandsEnabled: Bool
    public var translationEnabled: Bool
    public var textRecognitionEnabled: Bool
    public var keepSourceTextWithDrafts: Bool
    public var unreviewedDraftRetention: DraftRetention
    public var indexSensitiveChannels: Bool
    public var syncAIDraftRecords: Bool

    public init(
        semanticSearchEnabled: Bool = true,
        writingCommandsEnabled: Bool = true,
        translationEnabled: Bool = true,
        textRecognitionEnabled: Bool = false,
        keepSourceTextWithDrafts: Bool = false,
        unreviewedDraftRetention: DraftRetention = .untilReviewed,
        indexSensitiveChannels: Bool = false,
        syncAIDraftRecords: Bool = false
    ) {
        self.semanticSearchEnabled = semanticSearchEnabled
        self.writingCommandsEnabled = writingCommandsEnabled
        self.translationEnabled = translationEnabled
        self.textRecognitionEnabled = textRecognitionEnabled
        self.keepSourceTextWithDrafts = keepSourceTextWithDrafts
        self.unreviewedDraftRetention = unreviewedDraftRetention
        self.indexSensitiveChannels = indexSensitiveChannels
        self.syncAIDraftRecords = syncAIDraftRecords
    }

    public static let `default` = OnDeviceAISettings()
}

// MARK: - Lenient decoding

// Settings structs decode missing keys as their defaults, so libraries written by older or
// newer builds still load.

extension ProfileSettings {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = ProfileSettings.default
        self.init(
            shareValuesAcrossSnippets: try container.decodeIfPresent(Bool.self, forKey: .shareValuesAcrossSnippets) ?? fallback.shareValuesAcrossSnippets,
            sessionLengthMinutes: try container.decodeIfPresent(Int.self, forKey: .sessionLengthMinutes) ?? fallback.sessionLengthMinutes,
            syncProfiles: try container.decodeIfPresent(Bool.self, forKey: .syncProfiles) ?? fallback.syncProfiles
        )
    }
}

extension BackupSettings {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = BackupSettings.default
        self.init(
            automaticBackups: try container.decodeIfPresent(Bool.self, forKey: .automaticBackups) ?? fallback.automaticBackups,
            frequency: try container.decodeIfPresent(BackupFrequency.self, forKey: .frequency) ?? fallback.frequency,
            keepDays: try container.decodeIfPresent(Int.self, forKey: .keepDays) ?? fallback.keepDays,
            versionsPerSnippet: container.contains(.versionsPerSnippet)
                ? try container.decodeIfPresent(Int.self, forKey: .versionsPerSnippet)
                : fallback.versionsPerSnippet,
            trashRetentionDays: container.contains(.trashRetentionDays)
                ? try container.decodeIfPresent(Int.self, forKey: .trashRetentionDays)
                : fallback.trashRetentionDays
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(automaticBackups, forKey: .automaticBackups)
        try container.encode(frequency, forKey: .frequency)
        try container.encode(keepDays, forKey: .keepDays)
        // nil means unlimited or never, so it is written explicitly rather than omitted.
        try container.encode(versionsPerSnippet, forKey: .versionsPerSnippet)
        try container.encode(trashRetentionDays, forKey: .trashRetentionDays)
    }
}

extension OnDeviceAISettings {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = OnDeviceAISettings.default
        self.init(
            semanticSearchEnabled: try container.decodeIfPresent(Bool.self, forKey: .semanticSearchEnabled) ?? fallback.semanticSearchEnabled,
            writingCommandsEnabled: try container.decodeIfPresent(Bool.self, forKey: .writingCommandsEnabled) ?? fallback.writingCommandsEnabled,
            translationEnabled: try container.decodeIfPresent(Bool.self, forKey: .translationEnabled) ?? fallback.translationEnabled,
            textRecognitionEnabled: try container.decodeIfPresent(Bool.self, forKey: .textRecognitionEnabled) ?? fallback.textRecognitionEnabled,
            keepSourceTextWithDrafts: try container.decodeIfPresent(Bool.self, forKey: .keepSourceTextWithDrafts) ?? fallback.keepSourceTextWithDrafts,
            unreviewedDraftRetention: try container.decodeIfPresent(DraftRetention.self, forKey: .unreviewedDraftRetention) ?? fallback.unreviewedDraftRetention,
            indexSensitiveChannels: try container.decodeIfPresent(Bool.self, forKey: .indexSensitiveChannels) ?? fallback.indexSensitiveChannels,
            syncAIDraftRecords: try container.decodeIfPresent(Bool.self, forKey: .syncAIDraftRecords) ?? fallback.syncAIDraftRecords
        )
    }
}

extension AppInsertionProfile {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            bundleIdentifier: try container.decode(String.self, forKey: .bundleIdentifier),
            appName: try container.decodeIfPresent(String.self, forKey: .appName) ?? "",
            method: try container.decodeIfPresent(AppInsertionMethod.self, forKey: .method) ?? .pastePlainText,
            delayMilliseconds: try container.decodeIfPresent(Int.self, forKey: .delayMilliseconds) ?? 40,
            status: try container.decodeIfPresent(AppInsertionTestStatus.self, forKey: .status) ?? .untested,
            suggestedMethod: try container.decodeIfPresent(AppInsertionMethod.self, forKey: .suggestedMethod),
            suggestionReason: try container.decodeIfPresent(String.self, forKey: .suggestionReason)
        )
    }
}

extension JanusProfile {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            name: try container.decode(String.self, forKey: .name),
            colorHex: try container.decodeIfPresent(String.self, forKey: .colorHex) ?? "#0A84FF",
            subtitle: try container.decodeIfPresent(String.self, forKey: .subtitle) ?? "",
            variables: try container.decodeIfPresent([ProfileVariable].self, forKey: .variables) ?? [],
            suggestInBundleIDs: try container.decodeIfPresent([String].self, forKey: .suggestInBundleIDs) ?? [],
            isDefault: try container.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
        )
    }
}

extension StyleProfile {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            name: try container.decode(String.self, forKey: .name),
            styleDescription: try container.decodeIfPresent(String.self, forKey: .styleDescription) ?? "",
            exampleSnippetIDs: try container.decodeIfPresent([UUID].self, forKey: .exampleSnippetIDs) ?? [],
            isEnabled: try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        )
    }
}
