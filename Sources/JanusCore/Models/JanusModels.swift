import Foundation

private func stableUnique<Element, Key: Hashable>(
    _ elements: [Element],
    keyedBy keyPath: KeyPath<Element, Key>
) -> [Element] {
    var seen = Set<Key>()
    return elements.filter { seen.insert($0[keyPath: keyPath]).inserted }
}

public struct JanusLibrary: Codable, Equatable, Sendable {
    public var manifest: LibraryManifest
    public var snippets: [Snippet]
    public var usageMetrics: [SnippetUsageMetric]
    public var organizationRevisions: [String: Date] = [:]
    public var snippetDeletions: [String: Date]

    public init(
        manifest: LibraryManifest = .default,
        snippets: [Snippet] = [],
        usageMetrics: [SnippetUsageMetric] = [],
        snippetDeletions: [String: Date] = [:]
    ) {
        self.manifest = manifest
        self.snippets = snippets
        self.usageMetrics = usageMetrics
        self.snippetDeletions = snippetDeletions
    }

    private enum CodingKeys: String, CodingKey {
        case manifest
        case snippets
        case usageMetrics
        case organizationRevisions
        case snippetDeletions
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.organizationRevisions = try container.decodeIfPresent([String: Date].self, forKey: .organizationRevisions) ?? [:]
        self.snippetDeletions = try container.decodeIfPresent([String: Date].self, forKey: .snippetDeletions) ?? [:]
        self.manifest = try container.decodeIfPresent(LibraryManifest.self, forKey: .manifest) ?? .default
        self.snippets = stableUnique(
            try container.decodeIfPresent([Snippet].self, forKey: .snippets) ?? [],
            keyedBy: \.id
        )
        self.usageMetrics = stableUnique(
            try container.decodeIfPresent([SnippetUsageMetric].self, forKey: .usageMetrics) ?? [],
            keyedBy: \.snippetID
        )
    }
}

public struct LibraryManifest: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var settings: JanusSettings
    public var folders: [SnippetFolder]
    public var tags: [SnippetTag]
    public var packages: [PackageRecord]
    public var appRules: [AppRule]
    public var channels: [LibraryChannel]
    public var reviewRecords: [SnippetReviewRecord]
    public var aiDrafts: [AIDraftRecord]
    public var packageRollbackSnapshots: [PackageRollbackSnapshot]
    public var actionPermissionGrants: [ActionPermissionGrant]
    public var smartCollections: [SmartCollection]
    public var choiceGroups: [ChoiceGroup]
    /// Profiles mirrored for sync when Settings → Profiles → Sync profiles is on. Never holds
    /// private values; the local profile store stays the source of truth.
    public var profiles: [JanusProfile]

    public init(
        schemaVersion: Int = 3,
        settings: JanusSettings = .default,
        folders: [SnippetFolder] = SnippetFolder.defaults,
        tags: [SnippetTag] = SnippetTag.defaults,
        packages: [PackageRecord] = [],
        appRules: [AppRule] = [],
        channels: [LibraryChannel] = [.personal],
        reviewRecords: [SnippetReviewRecord] = [],
        aiDrafts: [AIDraftRecord] = [],
        packageRollbackSnapshots: [PackageRollbackSnapshot] = [],
        actionPermissionGrants: [ActionPermissionGrant] = [],
        smartCollections: [SmartCollection] = [],
        choiceGroups: [ChoiceGroup] = [],
        profiles: [JanusProfile] = []
    ) {
        self.schemaVersion = schemaVersion
        self.settings = settings
        self.folders = folders
        self.tags = tags
        self.packages = packages
        self.appRules = appRules
        self.channels = channels
        self.reviewRecords = reviewRecords
        self.aiDrafts = aiDrafts
        self.packageRollbackSnapshots = packageRollbackSnapshots
        self.actionPermissionGrants = actionPermissionGrants
        self.smartCollections = smartCollections
        self.choiceGroups = choiceGroups
        self.profiles = profiles
    }

    public static let `default` = LibraryManifest()

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case settings
        case folders
        case tags
        case packages
        case appRules
        case channels
        case reviewRecords
        case aiDrafts
        case packageRollbackSnapshots
        case actionPermissionGrants
        case smartCollections
        case choiceGroups
        case profiles
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        self.settings = try container.decodeIfPresent(JanusSettings.self, forKey: .settings) ?? .default
        self.folders = stableUnique(try container.decodeIfPresent([SnippetFolder].self, forKey: .folders) ?? SnippetFolder.defaults, keyedBy: \.id)
        self.tags = stableUnique(try container.decodeIfPresent([SnippetTag].self, forKey: .tags) ?? SnippetTag.defaults, keyedBy: \.id)
        self.packages = stableUnique(try container.decodeIfPresent([PackageRecord].self, forKey: .packages) ?? [], keyedBy: \.id)
        self.appRules = stableUnique(try container.decodeIfPresent([AppRule].self, forKey: .appRules) ?? [], keyedBy: \.id)
        self.channels = stableUnique(try container.decodeIfPresent([LibraryChannel].self, forKey: .channels) ?? [.personal], keyedBy: \.id)
        self.reviewRecords = stableUnique(try container.decodeIfPresent([SnippetReviewRecord].self, forKey: .reviewRecords) ?? [], keyedBy: \.id)
        self.aiDrafts = stableUnique(try container.decodeIfPresent([AIDraftRecord].self, forKey: .aiDrafts) ?? [], keyedBy: \.id)
        self.packageRollbackSnapshots = stableUnique(try container.decodeIfPresent([PackageRollbackSnapshot].self, forKey: .packageRollbackSnapshots) ?? [], keyedBy: \.id)
        self.actionPermissionGrants = stableUnique(try container.decodeIfPresent([ActionPermissionGrant].self, forKey: .actionPermissionGrants) ?? [], keyedBy: \.snippetID)
        self.smartCollections = stableUnique(try container.decodeIfPresent([SmartCollection].self, forKey: .smartCollections) ?? [], keyedBy: \.id)
        self.choiceGroups = stableUnique(try container.decodeIfPresent([ChoiceGroup].self, forKey: .choiceGroups) ?? [], keyedBy: \.id)
        // Synced profiles never carry private values, even if another client wrote them.
        self.profiles = stableUnique(try container.decodeIfPresent([JanusProfile].self, forKey: .profiles) ?? [], keyedBy: \.id)
            .map(\.withoutPrivateValues)
    }
}

public struct JanusSettings: Codable, Equatable, Sendable {
    public var defaultPrefix: String
    public var expansionEnabled: Bool
    public var githubRemote: String?
    public var githubBranch: String
    public var richPasteEnabled: Bool
    public var packageActionsRequireTrust: Bool
    public var appearanceMode: AppearanceMode
    public var accentColorHex: String
    public var accentName: JanusAccentName
    public var uiTextScale: Double
    public var editorFontFamily: EditorFontFamily
    public var editorFontSize: Double
    public var editorFontAffectsPreview: Bool
    public var uiFontFamily: EditorFontFamily
    public var uiFontSize: Double
    public var usageTrackingEnabled: Bool
    public var snippetSuggestionsEnabled: Bool
    public var contextualRecommendationsEnabled: Bool
    public var clipboardRecommendationsEnabled: Bool
    public var spotlightIndexingEnabled: Bool
    public var systemDiagnosticsEnabled: Bool
    public var dismissedSuggestionIDs: [String]
    public var aiAssistance: AIAssistanceSettings
    public var builtInDateFormat: String
    public var builtInTimeFormat: String
    public var installedBuiltInSnippetCatalogVersion: Int
    public var insertion: InsertionSettings
    /// Ordered; ⌃1…⌃9 insert them in this order.
    public var pinnedSnippetIDs: [UUID]
    public var profiles: ProfileSettings
    public var backup: BackupSettings
    public var writingCommands: [WritingCommand]
    public var styleProfiles: [StyleProfile]
    public var onDeviceAI: OnDeviceAISettings

    public init(
        defaultPrefix: String = ":",
        expansionEnabled: Bool = true,
        githubRemote: String? = nil,
        githubBranch: String = "main",
        richPasteEnabled: Bool = true,
        packageActionsRequireTrust: Bool = true,
        appearanceMode: AppearanceMode = .system,
        accentColorHex: String = "#7C6DFF",
        accentName: JanusAccentName? = nil,
        uiTextScale: Double = UITextScale.defaultValue,
        editorFontFamily: EditorFontFamily = .automatic,
        editorFontSize: Double = EditorFontSizeValidator.defaultSize,
        editorFontAffectsPreview: Bool = true,
        uiFontFamily: EditorFontFamily = .system,
        uiFontSize: Double = UIFontSizeValidator.defaultSize,
        usageTrackingEnabled: Bool = true,
        snippetSuggestionsEnabled: Bool = true,
        contextualRecommendationsEnabled: Bool = true,
        clipboardRecommendationsEnabled: Bool = false,
        spotlightIndexingEnabled: Bool = false,
        systemDiagnosticsEnabled: Bool = false,
        dismissedSuggestionIDs: [String] = [],
        aiAssistance: AIAssistanceSettings = .disabled,
        builtInDateFormat: String = BuiltInSnippetCatalog.defaultDateFormat,
        builtInTimeFormat: String = BuiltInSnippetCatalog.defaultTimeFormat,
        installedBuiltInSnippetCatalogVersion: Int = 0,
        insertion: InsertionSettings = .default,
        pinnedSnippetIDs: [UUID] = [],
        profiles: ProfileSettings = .default,
        backup: BackupSettings = .default,
        writingCommands: [WritingCommand] = WritingCommand.defaults,
        styleProfiles: [StyleProfile] = [],
        onDeviceAI: OnDeviceAISettings = .default
    ) {
        self.defaultPrefix = defaultPrefix
        self.expansionEnabled = expansionEnabled
        self.githubRemote = githubRemote
        self.githubBranch = githubBranch
        self.richPasteEnabled = richPasteEnabled
        self.packageActionsRequireTrust = packageActionsRequireTrust
        self.appearanceMode = appearanceMode
        self.accentColorHex = accentColorHex
        self.accentName = accentName ?? JanusAccentName.nearest(toHex: accentColorHex)
        self.uiTextScale = UITextScale.normalized(uiTextScale)
        self.editorFontFamily = editorFontFamily
        self.editorFontSize = EditorFontSizeValidator.clamped(editorFontSize)
        self.editorFontAffectsPreview = editorFontAffectsPreview
        self.uiFontFamily = uiFontFamily
        self.uiFontSize = UIFontSizeValidator.clamped(uiFontSize)
        self.usageTrackingEnabled = usageTrackingEnabled
        self.snippetSuggestionsEnabled = snippetSuggestionsEnabled
        self.contextualRecommendationsEnabled = contextualRecommendationsEnabled
        self.clipboardRecommendationsEnabled = clipboardRecommendationsEnabled
        self.spotlightIndexingEnabled = spotlightIndexingEnabled
        self.systemDiagnosticsEnabled = systemDiagnosticsEnabled
        self.dismissedSuggestionIDs = dismissedSuggestionIDs
        self.aiAssistance = aiAssistance
        self.builtInDateFormat = builtInDateFormat
        self.builtInTimeFormat = builtInTimeFormat
        self.installedBuiltInSnippetCatalogVersion = installedBuiltInSnippetCatalogVersion
        self.insertion = insertion
        self.pinnedSnippetIDs = pinnedSnippetIDs
        self.profiles = profiles
        self.backup = backup
        self.writingCommands = writingCommands
        self.styleProfiles = styleProfiles
        self.onDeviceAI = onDeviceAI
    }

    public static let `default` = JanusSettings()

    private enum CodingKeys: String, CodingKey {
        case defaultPrefix
        case expansionEnabled
        case githubRemote
        case githubBranch
        case richPasteEnabled
        case packageActionsRequireTrust
        case appearanceMode
        case accentColorHex
        case accentName
        case uiTextScale
        case editorFontFamily
        case editorFontSize
        case editorFontAffectsPreview
        case uiFontFamily
        case uiFontSize
        case usageTrackingEnabled
        case snippetSuggestionsEnabled
        case contextualRecommendationsEnabled
        case clipboardRecommendationsEnabled
        case spotlightIndexingEnabled
        case systemDiagnosticsEnabled
        case dismissedSuggestionIDs
        case aiAssistance
        case builtInDateFormat
        case builtInTimeFormat
        case installedBuiltInSnippetCatalogVersion
        case insertion
        case pinnedSnippetIDs
        case profiles
        case backup
        case writingCommands
        case styleProfiles
        case onDeviceAI
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.defaultPrefix = try container.decodeIfPresent(String.self, forKey: .defaultPrefix) ?? ":"
        self.expansionEnabled = try container.decodeIfPresent(Bool.self, forKey: .expansionEnabled) ?? true
        self.githubRemote = try container.decodeIfPresent(String.self, forKey: .githubRemote)
        self.githubBranch = try container.decodeIfPresent(String.self, forKey: .githubBranch) ?? "main"
        self.richPasteEnabled = try container.decodeIfPresent(Bool.self, forKey: .richPasteEnabled) ?? true
        self.packageActionsRequireTrust = try container.decodeIfPresent(Bool.self, forKey: .packageActionsRequireTrust) ?? true
        self.appearanceMode = try container.decodeIfPresent(AppearanceMode.self, forKey: .appearanceMode) ?? .system
        self.accentColorHex = try container.decodeIfPresent(String.self, forKey: .accentColorHex) ?? "#7C6DFF"
        self.accentName = try container.decodeIfPresent(JanusAccentName.self, forKey: .accentName)
            ?? JanusAccentName.nearest(toHex: accentColorHex)
        self.uiTextScale = UITextScale.normalized(
            try container.decodeIfPresent(Double.self, forKey: .uiTextScale) ?? UITextScale.defaultValue
        )
        self.editorFontFamily = try container.decodeIfPresent(EditorFontFamily.self, forKey: .editorFontFamily) ?? .automatic
        self.editorFontSize = EditorFontSizeValidator.clamped(
            try container.decodeIfPresent(Double.self, forKey: .editorFontSize) ?? EditorFontSizeValidator.defaultSize
        )
        self.editorFontAffectsPreview = try container.decodeIfPresent(Bool.self, forKey: .editorFontAffectsPreview) ?? true
        self.uiFontFamily = try container.decodeIfPresent(EditorFontFamily.self, forKey: .uiFontFamily) ?? .system
        self.uiFontSize = UIFontSizeValidator.clamped(
            try container.decodeIfPresent(Double.self, forKey: .uiFontSize) ?? UIFontSizeValidator.defaultSize
        )
        self.usageTrackingEnabled = try container.decodeIfPresent(Bool.self, forKey: .usageTrackingEnabled) ?? true
        self.snippetSuggestionsEnabled = try container.decodeIfPresent(Bool.self, forKey: .snippetSuggestionsEnabled) ?? true
        self.contextualRecommendationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .contextualRecommendationsEnabled) ?? true
        self.clipboardRecommendationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .clipboardRecommendationsEnabled) ?? false
        self.spotlightIndexingEnabled = try container.decodeIfPresent(Bool.self, forKey: .spotlightIndexingEnabled) ?? false
        self.systemDiagnosticsEnabled = try container.decodeIfPresent(Bool.self, forKey: .systemDiagnosticsEnabled) ?? false
        self.dismissedSuggestionIDs = try container.decodeIfPresent([String].self, forKey: .dismissedSuggestionIDs) ?? []
        self.aiAssistance = try container.decodeIfPresent(AIAssistanceSettings.self, forKey: .aiAssistance) ?? .disabled
        self.builtInDateFormat = try container.decodeIfPresent(String.self, forKey: .builtInDateFormat) ?? BuiltInSnippetCatalog.defaultDateFormat
        self.builtInTimeFormat = try container.decodeIfPresent(String.self, forKey: .builtInTimeFormat) ?? BuiltInSnippetCatalog.defaultTimeFormat
        self.installedBuiltInSnippetCatalogVersion = try container.decodeIfPresent(Int.self, forKey: .installedBuiltInSnippetCatalogVersion) ?? 0
        self.insertion = try container.decodeIfPresent(InsertionSettings.self, forKey: .insertion) ?? .default
        self.pinnedSnippetIDs = stableUnique(try container.decodeIfPresent([UUID].self, forKey: .pinnedSnippetIDs) ?? [], keyedBy: \.self)
        self.profiles = try container.decodeIfPresent(ProfileSettings.self, forKey: .profiles) ?? .default
        self.backup = try container.decodeIfPresent(BackupSettings.self, forKey: .backup) ?? .default
        self.writingCommands = stableUnique(try container.decodeIfPresent([WritingCommand].self, forKey: .writingCommands) ?? WritingCommand.defaults, keyedBy: \.id)
        self.styleProfiles = stableUnique(try container.decodeIfPresent([StyleProfile].self, forKey: .styleProfiles) ?? [], keyedBy: \.id)
        self.onDeviceAI = try container.decodeIfPresent(OnDeviceAISettings.self, forKey: .onDeviceAI) ?? .default
    }
}

public struct AIAssistanceSettings: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var providerName: String
    public var modelName: String
    public var endpointDescription: String
    public var apiKeyReference: String?

    public init(
        isEnabled: Bool = false,
        providerName: String = "",
        modelName: String = "",
        endpointDescription: String = "",
        apiKeyReference: String? = nil
    ) {
        self.isEnabled = isEnabled
        self.providerName = providerName
        self.modelName = modelName
        self.endpointDescription = endpointDescription
        self.apiKeyReference = apiKeyReference
    }

    public static let disabled = AIAssistanceSettings()
}

public extension AIAssistanceSettings {
    static let appleFoundationModelsProviderName = "Apple Intelligence"

    var usesAppleFoundationModels: Bool {
        providerName.caseInsensitiveCompare(Self.appleFoundationModelsProviderName) == .orderedSame
    }

    var isConfigured: Bool {
        isEnabled
            && !providerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (usesAppleFoundationModels
                || apiKeyReference?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
    }
}

public enum AppearanceMode: String, Codable, CaseIterable, Sendable {
    case system
    case light
    case dark
}

public enum EditorFontFamily: String, Codable, CaseIterable, Sendable {
    case automatic
    case system
    case serif
    case monospaced
    case rounded
}

public struct Snippet: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var folderID: UUID?
    public var tagIDs: [UUID]
    public var triggers: [SnippetTrigger]
    public var appScopes: [AppScopeRule]
    public var channelID: UUID?
    public var markdown: String
    public var insertionMode: InsertionMode
    public var packageProvenance: PackageProvenance?
    public var trust: TrustState
    public var action: ActionDefinition?
    public var updatedAt: Date
    public var builtInKind: BuiltInSnippetKind?
    public var assets: [SnippetAsset]

    public init(
        id: UUID = UUID(),
        title: String,
        folderID: UUID? = nil,
        tagIDs: [UUID] = [],
        triggers: [SnippetTrigger],
        appScopes: [AppScopeRule] = [],
        channelID: UUID? = nil,
        markdown: String,
        insertionMode: InsertionMode = .plainText,
        packageProvenance: PackageProvenance? = nil,
        trust: TrustState = .trusted,
        action: ActionDefinition? = nil,
        updatedAt: Date = Date(),
        builtInKind: BuiltInSnippetKind? = nil,
        assets: [SnippetAsset] = []
    ) {
        self.id = id
        self.title = title
        self.folderID = folderID
        self.tagIDs = tagIDs
        self.triggers = triggers
        self.appScopes = appScopes
        self.channelID = channelID
        self.markdown = markdown
        self.insertionMode = insertionMode
        self.packageProvenance = packageProvenance
        self.trust = trust
        self.action = action
        self.updatedAt = updatedAt
        self.builtInKind = builtInKind
        self.assets = assets
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, folderID, tagIDs, triggers, appScopes, channelID, markdown
        case insertionMode, packageProvenance, trust, action, updatedAt, builtInKind, assets
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        folderID = try container.decodeIfPresent(UUID.self, forKey: .folderID)
        tagIDs = try container.decodeIfPresent([UUID].self, forKey: .tagIDs) ?? []
        triggers = stableUnique(try container.decodeIfPresent([SnippetTrigger].self, forKey: .triggers) ?? [], keyedBy: \.id)
        appScopes = try container.decodeIfPresent([AppScopeRule].self, forKey: .appScopes) ?? []
        channelID = try container.decodeIfPresent(UUID.self, forKey: .channelID)
        markdown = try container.decodeIfPresent(String.self, forKey: .markdown) ?? ""
        insertionMode = try container.decodeIfPresent(InsertionMode.self, forKey: .insertionMode) ?? .plainText
        packageProvenance = try container.decodeIfPresent(PackageProvenance.self, forKey: .packageProvenance)
        trust = try container.decodeIfPresent(TrustState.self, forKey: .trust) ?? .trusted
        action = try container.decodeIfPresent(ActionDefinition.self, forKey: .action)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        builtInKind = try container.decodeIfPresent(BuiltInSnippetKind.self, forKey: .builtInKind)
        assets = stableUnique(try container.decodeIfPresent([SnippetAsset].self, forKey: .assets) ?? [], keyedBy: \.id)
    }
}

public struct SnippetAsset: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var contentHash: String
    public var mediaType: String
    public var originalFilename: String
    public var byteSize: Int
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    public var accessibilityDescription: String

    public init(id: UUID = UUID(), contentHash: String, mediaType: String, originalFilename: String,
                byteSize: Int, pixelWidth: Int? = nil, pixelHeight: Int? = nil,
                accessibilityDescription: String) {
        self.id = id
        self.contentHash = contentHash
        self.mediaType = mediaType
        self.originalFilename = originalFilename
        self.byteSize = byteSize
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.accessibilityDescription = accessibilityDescription
    }
}

public enum BuiltInSnippetKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case date
    case time
    case tomorrow
    case yesterday
    case nextWeek
    case lastWeek
    case nextMonth
    case lastMonth

    public var id: String { rawValue }
}

public struct SnippetTrigger: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var kind: TriggerKind
    public var value: String
    public var usesDefaultPrefix: Bool
    public var wordBoundary: Bool
    /// Per-trigger overrides of the Settings → Insertion defaults; nil inherits the default.
    public var expandMode: TriggerExpandMode?
    public var caseMode: TriggerCaseMode?
    public var keepDelimiter: Bool?
    /// Typing the literal bypass character before this trigger types it without expanding.
    public var allowsLiteralBypass: Bool
    /// Named regex captures that feed template values, for example `(?<id>\d+)` → `{{id}}`.
    public var captures: [TriggerCapture]

    public init(
        id: UUID = UUID(),
        kind: TriggerKind,
        value: String,
        usesDefaultPrefix: Bool = false,
        wordBoundary: Bool = false,
        propagateCase: Bool = false,
        expandMode: TriggerExpandMode? = nil,
        caseMode: TriggerCaseMode? = nil,
        keepDelimiter: Bool? = nil,
        allowsLiteralBypass: Bool = true,
        captures: [TriggerCapture] = []
    ) {
        self.id = id
        self.kind = kind
        self.value = value
        self.usesDefaultPrefix = usesDefaultPrefix
        self.wordBoundary = wordBoundary
        self.expandMode = expandMode
        self.caseMode = caseMode ?? (propagateCase ? .propagate : nil)
        self.keepDelimiter = keepDelimiter
        self.allowsLiteralBypass = allowsLiteralBypass
        self.captures = captures
    }

    /// Legacy flag, kept for imports and older libraries: `caseMode == .propagate`.
    public var propagateCase: Bool {
        get { caseMode == .propagate }
        set {
            if newValue {
                caseMode = .propagate
            } else if caseMode == .propagate {
                caseMode = nil
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, value, usesDefaultPrefix, wordBoundary, propagateCase
        case expandMode, caseMode, keepDelimiter, allowsLiteralBypass, captures
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        kind = try container.decode(TriggerKind.self, forKey: .kind)
        value = try container.decode(String.self, forKey: .value)
        usesDefaultPrefix = try container.decodeIfPresent(Bool.self, forKey: .usesDefaultPrefix) ?? false
        wordBoundary = try container.decodeIfPresent(Bool.self, forKey: .wordBoundary) ?? false
        expandMode = try container.decodeIfPresent(TriggerExpandMode.self, forKey: .expandMode)
        let legacyPropagate = try container.decodeIfPresent(Bool.self, forKey: .propagateCase) ?? false
        caseMode = try container.decodeIfPresent(TriggerCaseMode.self, forKey: .caseMode)
            ?? (legacyPropagate ? .propagate : nil)
        keepDelimiter = try container.decodeIfPresent(Bool.self, forKey: .keepDelimiter)
        allowsLiteralBypass = try container.decodeIfPresent(Bool.self, forKey: .allowsLiteralBypass) ?? true
        captures = try container.decodeIfPresent([TriggerCapture].self, forKey: .captures) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(value, forKey: .value)
        try container.encode(usesDefaultPrefix, forKey: .usesDefaultPrefix)
        try container.encode(wordBoundary, forKey: .wordBoundary)
        // Older builds read this flag, so it is written alongside `caseMode`.
        try container.encode(propagateCase, forKey: .propagateCase)
        try container.encodeIfPresent(expandMode, forKey: .expandMode)
        try container.encodeIfPresent(caseMode, forKey: .caseMode)
        try container.encodeIfPresent(keepDelimiter, forKey: .keepDelimiter)
        if !allowsLiteralBypass {
            try container.encode(allowsLiteralBypass, forKey: .allowsLiteralBypass)
        }
        if !captures.isEmpty {
            try container.encode(captures, forKey: .captures)
        }
    }
}

public enum TriggerKind: String, Codable, CaseIterable, Sendable {
    case prefix
    case exact
    case regex
}

public enum InsertionMode: String, Codable, CaseIterable, Sendable {
    case plainText
    case markdown
    case richText
    case action
}

public enum TrustState: String, Codable, CaseIterable, Sendable {
    case trusted
    case untrusted
    case packageReviewRequired
    case disabled
}

public struct SnippetFolder: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var parentID: UUID?
    public var sortOrder: Int

    public init(id: UUID = UUID(), name: String, parentID: UUID? = nil, sortOrder: Int = 0) {
        self.id = id
        self.name = name
        self.parentID = parentID
        self.sortOrder = sortOrder
    }

    public static let defaults: [SnippetFolder] = [
        SnippetFolder(id: UUID(uuidString: "00000000-0000-0000-0000-000000000101")!, name: "Work", sortOrder: 0),
        SnippetFolder(id: UUID(uuidString: "00000000-0000-0000-0000-000000000102")!, name: "Programming", sortOrder: 1),
        SnippetFolder(id: UUID(uuidString: "00000000-0000-0000-0000-000000000103")!, name: "Personal", sortOrder: 2)
    ]
}

public struct SnippetTag: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var colorHex: String

    public init(id: UUID = UUID(), name: String, colorHex: String) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
    }

    public static let defaults: [SnippetTag] = [
        SnippetTag(id: UUID(uuidString: "00000000-0000-0000-0000-000000000201")!, name: "Red", colorHex: "#D92D20"),
        SnippetTag(id: UUID(uuidString: "00000000-0000-0000-0000-000000000202")!, name: "Orange", colorHex: "#F79009"),
        SnippetTag(id: UUID(uuidString: "00000000-0000-0000-0000-000000000203")!, name: "Yellow", colorHex: "#FEC84B"),
        SnippetTag(id: UUID(uuidString: "00000000-0000-0000-0000-000000000204")!, name: "Green", colorHex: "#12B76A"),
        SnippetTag(id: UUID(uuidString: "00000000-0000-0000-0000-000000000205")!, name: "Teal", colorHex: "#15B8A6"),
        SnippetTag(id: UUID(uuidString: "00000000-0000-0000-0000-000000000206")!, name: "Blue", colorHex: "#2E90FA"),
        SnippetTag(id: UUID(uuidString: "00000000-0000-0000-0000-000000000207")!, name: "Indigo", colorHex: "#6172F3"),
        SnippetTag(id: UUID(uuidString: "00000000-0000-0000-0000-000000000208")!, name: "Pink", colorHex: "#EE46BC")
    ]
}

public struct AppScopeRule: Codable, Equatable, Hashable, Sendable {
    public var bundleIdentifier: String?
    public var processNameRegex: String?
    public var windowTitleRegex: String?
    public var isEnabled: Bool

    public init(
        bundleIdentifier: String? = nil,
        processNameRegex: String? = nil,
        windowTitleRegex: String? = nil,
        isEnabled: Bool = true
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.processNameRegex = processNameRegex
        self.windowTitleRegex = windowTitleRegex
        self.isEnabled = isEnabled
    }
}

public struct AppRule: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var scope: AppScopeRule

    public init(id: UUID = UUID(), name: String, scope: AppScopeRule) {
        self.id = id
        self.name = name
        self.scope = scope
    }
}

public enum LibraryChannelKind: String, Codable, CaseIterable, Sendable {
    case personal
    case team
    case package
}

public enum LibraryChannelTrustPolicy: String, Codable, CaseIterable, Sendable {
    case inheritSnippetTrust
    case reviewRequired
    case disabledByDefault
}

public enum LibraryChannelEditRights: String, Codable, CaseIterable, Sendable {
    case readWrite
    case readOnly
}

public enum LibraryChannelUpdatePolicy: String, Codable, CaseIterable, Sendable {
    case manual
    case pinned
    case autoCheck
}

public struct LibraryChannelOwner: Codable, Equatable, Sendable {
    public var name: String
    public var contact: String?

    public init(name: String, contact: String? = nil) {
        self.name = name
        self.contact = contact
    }
}

public struct LibraryChannel: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var kind: LibraryChannelKind
    public var source: PackageSource?
    public var trustPolicy: LibraryChannelTrustPolicy
    public var editRights: LibraryChannelEditRights
    public var updatePolicy: LibraryChannelUpdatePolicy
    public var scopeDefaults: [AppScopeRule]
    public var owner: LibraryChannelOwner?
    public var provenanceNote: String?
    public var isSubscribed: Bool
    public var subscribedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        kind: LibraryChannelKind,
        source: PackageSource? = nil,
        trustPolicy: LibraryChannelTrustPolicy = .reviewRequired,
        editRights: LibraryChannelEditRights = .readOnly,
        updatePolicy: LibraryChannelUpdatePolicy = .manual,
        scopeDefaults: [AppScopeRule] = [],
        owner: LibraryChannelOwner? = nil,
        provenanceNote: String? = nil,
        isSubscribed: Bool = true,
        subscribedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.source = source
        self.trustPolicy = trustPolicy
        self.editRights = editRights
        self.updatePolicy = updatePolicy
        self.scopeDefaults = scopeDefaults
        self.owner = owner
        self.provenanceNote = provenanceNote
        self.isSubscribed = isSubscribed
        self.subscribedAt = subscribedAt
    }

    public static let personal = LibraryChannel(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000301")!,
        name: "Personal",
        kind: .personal,
        trustPolicy: .inheritSnippetTrust,
        editRights: .readWrite,
        updatePolicy: .manual,
        provenanceNote: "Local snippets owned by this Mac.",
        subscribedAt: Date(timeIntervalSince1970: 0)
    )
}

public enum SnippetReviewKind: String, Codable, CaseIterable, Sendable {
    case snippetRequest
    case outdatedFlag
    case importedSnippetReview
    case promotionRequest
}

public enum SnippetReviewStatus: String, Codable, CaseIterable, Sendable {
    case pending
    case approved
    case rejected
}

public struct SnippetReviewNote: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var author: String
    public var body: String
    public var createdAt: Date

    public init(id: UUID = UUID(), author: String = "Local reviewer", body: String, createdAt: Date = Date()) {
        self.id = id
        self.author = author
        self.body = body
        self.createdAt = createdAt
    }
}

public struct SnippetReviewRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var kind: SnippetReviewKind
    public var status: SnippetReviewStatus
    public var snippetID: UUID?
    public var channelID: UUID?
    public var title: String
    public var body: String
    public var requester: String?
    public var reviewer: String?
    public var notes: [SnippetReviewNote]
    public var createdAt: Date
    public var updatedAt: Date
    public var resolvedAt: Date?

    public init(
        id: UUID = UUID(),
        kind: SnippetReviewKind,
        status: SnippetReviewStatus = .pending,
        snippetID: UUID? = nil,
        channelID: UUID? = nil,
        title: String,
        body: String = "",
        requester: String? = nil,
        reviewer: String? = nil,
        notes: [SnippetReviewNote] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        resolvedAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.status = status
        self.snippetID = snippetID
        self.channelID = channelID
        self.title = title
        self.body = body
        self.requester = requester
        self.reviewer = reviewer
        self.notes = notes
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.resolvedAt = resolvedAt
    }
}

public enum AIDraftKind: String, Codable, CaseIterable, Sendable {
    case snippetDraft
    case rewriteSelection
    case summarizeSelection
    case variants
    case triggerSuggestions
}

public enum AIDraftStatus: String, Codable, CaseIterable, Sendable {
    case reviewRequired
    case saved
    case inserted
    case dismissed
}

public struct AIDraftRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var kind: AIDraftKind
    public var status: AIDraftStatus
    public var sourceSnippetID: UUID?
    public var prompt: String
    public var inputPreview: String
    public var generatedTitle: String
    public var generatedMarkdown: String
    public var suggestedTriggers: [String]
    public var providerName: String
    public var modelName: String
    public var createdAt: Date
    public var reviewedAt: Date?

    public init(
        id: UUID = UUID(),
        kind: AIDraftKind,
        status: AIDraftStatus = .reviewRequired,
        sourceSnippetID: UUID? = nil,
        prompt: String,
        inputPreview: String = "",
        generatedTitle: String,
        generatedMarkdown: String,
        suggestedTriggers: [String] = [],
        providerName: String,
        modelName: String,
        createdAt: Date = Date(),
        reviewedAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.status = status
        self.sourceSnippetID = sourceSnippetID
        self.prompt = prompt
        self.inputPreview = inputPreview
        self.generatedTitle = generatedTitle
        self.generatedMarkdown = generatedMarkdown
        self.suggestedTriggers = suggestedTriggers
        self.providerName = providerName
        self.modelName = modelName
        self.createdAt = createdAt
        self.reviewedAt = reviewedAt
    }
}

public struct PackageRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var channelID: UUID?
    public var name: String
    public var title: String
    public var packageDescription: String
    public var source: PackageSource
    public var version: String?
    public var author: String?
    public var tags: [String]
    public var homepage: String?
    public var readmeMarkdown: String?
    public var warnings: [String]
    public var trust: TrustState
    public var isPinned: Bool
    public var pinnedVersion: String?

    public init(
        id: UUID = UUID(),
        channelID: UUID? = nil,
        name: String,
        title: String? = nil,
        packageDescription: String = "",
        source: PackageSource,
        version: String? = nil,
        author: String? = nil,
        tags: [String] = [],
        homepage: String? = nil,
        readmeMarkdown: String? = nil,
        warnings: [String] = [],
        trust: TrustState = .packageReviewRequired,
        isPinned: Bool = false,
        pinnedVersion: String? = nil
    ) {
        self.id = id
        self.channelID = channelID
        self.name = name
        self.title = title ?? name
        self.packageDescription = packageDescription
        self.source = source
        self.version = version
        self.author = author
        self.tags = tags
        self.homepage = homepage
        self.readmeMarkdown = readmeMarkdown
        self.warnings = warnings
        self.trust = trust
        self.isPinned = isPinned
        self.pinnedVersion = pinnedVersion
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case channelID
        case name
        case title
        case packageDescription
        case source
        case version
        case author
        case tags
        case homepage
        case readmeMarkdown
        case warnings
        case trust
        case isPinned
        case pinnedVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.channelID = try container.decodeIfPresent(UUID.self, forKey: .channelID)
        self.name = try container.decode(String.self, forKey: .name)
        self.title = try container.decodeIfPresent(String.self, forKey: .title) ?? name
        self.packageDescription = try container.decodeIfPresent(String.self, forKey: .packageDescription) ?? ""
        self.source = try container.decode(PackageSource.self, forKey: .source)
        self.version = try container.decodeIfPresent(String.self, forKey: .version)
        self.author = try container.decodeIfPresent(String.self, forKey: .author)
        self.tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
        self.homepage = try container.decodeIfPresent(String.self, forKey: .homepage)
        self.readmeMarkdown = try container.decodeIfPresent(String.self, forKey: .readmeMarkdown)
        self.warnings = try container.decodeIfPresent([String].self, forKey: .warnings) ?? []
        self.trust = try container.decodeIfPresent(TrustState.self, forKey: .trust) ?? .packageReviewRequired
        self.isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        self.pinnedVersion = try container.decodeIfPresent(String.self, forKey: .pinnedVersion)
    }
}

public enum PackageSource: Codable, Equatable, Sendable {
    case espansoHub(name: String)
    case git(url: String)
    case local(path: String)
}

public struct PackageProvenance: Codable, Equatable, Sendable {
    public var packageID: UUID?
    public var channelID: UUID?
    public var packageName: String
    public var sourcePath: String?

    public init(packageID: UUID? = nil, channelID: UUID? = nil, packageName: String, sourcePath: String? = nil) {
        self.packageID = packageID
        self.channelID = channelID
        self.packageName = packageName
        self.sourcePath = sourcePath
    }
}

public struct ActionDefinition: Codable, Equatable, Sendable {
    public var kind: ActionKind
    public var source: String
    public var environmentKeys: [String]
    public var timeoutSeconds: TimeInterval
    public var requestedCapabilities: [ActionCapability]
    public var lastResult: ActionExecutionResult?
    public var keyMacro: KeyMacroDefinition?

    public init(
        kind: ActionKind,
        source: String,
        environmentKeys: [String] = [],
        timeoutSeconds: TimeInterval = 3,
        requestedCapabilities: [ActionCapability] = [],
        lastResult: ActionExecutionResult? = nil,
        keyMacro: KeyMacroDefinition? = nil
    ) {
        self.kind = kind
        self.source = source
        self.environmentKeys = environmentKeys
        self.timeoutSeconds = timeoutSeconds
        self.requestedCapabilities = requestedCapabilities
        self.lastResult = lastResult
        self.keyMacro = keyMacro
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case source
        case environmentKeys
        case timeoutSeconds
        case requestedCapabilities
        case lastResult
        case keyMacro
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = try container.decode(ActionKind.self, forKey: .kind)
        self.source = try container.decode(String.self, forKey: .source)
        self.environmentKeys = try container.decodeIfPresent([String].self, forKey: .environmentKeys) ?? []
        self.timeoutSeconds = try container.decodeIfPresent(TimeInterval.self, forKey: .timeoutSeconds) ?? 3
        self.requestedCapabilities = try container.decodeIfPresent([ActionCapability].self, forKey: .requestedCapabilities) ?? []
        self.lastResult = try container.decodeIfPresent(ActionExecutionResult.self, forKey: .lastResult)
        self.keyMacro = try container.decodeIfPresent(KeyMacroDefinition.self, forKey: .keyMacro)
    }
}

public enum ActionKind: String, Codable, CaseIterable, Sendable {
    case shell
    case script
    case form
    case variable
    case javaScript
    case keyMacro
}

public enum ActionCapability: String, Codable, CaseIterable, Sendable {
    case fullHostAccess
    case shell
    case appleScript
    case javaScript
    case fileRead
    case fileWrite
    case clipboardRead
    case clipboardWrite
    case selectionRead
    case network
    case keyEvents
}

public struct ActionExecutionPolicy: Codable, Equatable, Sendable {
    public var allowedCapabilities: [ActionCapability]
    public var timeoutSeconds: TimeInterval
    public var requiresTrustedSnippet: Bool
    public var requiresTrustedPackage: Bool
    public var allowsReviewedHighRiskKeyMacros: Bool

    public init(
        allowedCapabilities: [ActionCapability] = [],
        timeoutSeconds: TimeInterval = 3,
        requiresTrustedSnippet: Bool = true,
        requiresTrustedPackage: Bool = true,
        allowsReviewedHighRiskKeyMacros: Bool = false
    ) {
        self.allowedCapabilities = allowedCapabilities
        self.timeoutSeconds = timeoutSeconds
        self.requiresTrustedSnippet = requiresTrustedSnippet
        self.requiresTrustedPackage = requiresTrustedPackage
        self.allowsReviewedHighRiskKeyMacros = allowsReviewedHighRiskKeyMacros
    }
}

public struct ActionPermissionGrant: Codable, Equatable, Sendable {
    public var snippetID: UUID
    public var capabilities: [ActionCapability]
    public var grantedAt: Date
    public var allowsReviewedHighRiskKeyMacros: Bool

    public init(
        snippetID: UUID,
        capabilities: [ActionCapability],
        grantedAt: Date = Date(),
        allowsReviewedHighRiskKeyMacros: Bool = false
    ) {
        self.snippetID = snippetID
        self.capabilities = capabilities
        self.grantedAt = grantedAt
        self.allowsReviewedHighRiskKeyMacros = allowsReviewedHighRiskKeyMacros
    }

    private enum CodingKeys: String, CodingKey {
        case snippetID
        case capabilities
        case grantedAt
        case allowsReviewedHighRiskKeyMacros
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.snippetID = try container.decode(UUID.self, forKey: .snippetID)
        self.capabilities = try container.decodeIfPresent([ActionCapability].self, forKey: .capabilities) ?? []
        self.grantedAt = try container.decodeIfPresent(Date.self, forKey: .grantedAt) ?? Date()
        self.allowsReviewedHighRiskKeyMacros = try container.decodeIfPresent(Bool.self, forKey: .allowsReviewedHighRiskKeyMacros) ?? false
    }
}

public struct ActionExecutionLog: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var snippetID: UUID
    public var snippetTitle: String?
    public var actionKind: ActionKind?
    public var requestedCapabilities: [ActionCapability]
    public var status: ActionExecutionStatus
    public var message: String
    public var redactedOutput: String?
    public var redactedError: String?
    public var durationMilliseconds: Int?
    public var focusedApplication: FocusedApplication?
    public var executedAt: Date

    public init(
        id: UUID = UUID(),
        snippetID: UUID,
        snippetTitle: String? = nil,
        actionKind: ActionKind? = nil,
        requestedCapabilities: [ActionCapability] = [],
        status: ActionExecutionStatus,
        message: String,
        redactedOutput: String? = nil,
        redactedError: String? = nil,
        durationMilliseconds: Int? = nil,
        focusedApplication: FocusedApplication? = nil,
        executedAt: Date = Date()
    ) {
        self.id = id
        self.snippetID = snippetID
        self.snippetTitle = snippetTitle
        self.actionKind = actionKind
        self.requestedCapabilities = requestedCapabilities
        self.status = status
        self.message = message
        self.redactedOutput = redactedOutput
        self.redactedError = redactedError
        self.durationMilliseconds = durationMilliseconds
        self.focusedApplication = focusedApplication
        self.executedAt = executedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case snippetID
        case snippetTitle
        case actionKind
        case requestedCapabilities
        case status
        case message
        case redactedOutput
        case redactedError
        case durationMilliseconds
        case focusedApplication
        case executedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.snippetID = try container.decode(UUID.self, forKey: .snippetID)
        self.snippetTitle = try container.decodeIfPresent(String.self, forKey: .snippetTitle)
        self.actionKind = try container.decodeIfPresent(ActionKind.self, forKey: .actionKind)
        self.requestedCapabilities = try container.decodeIfPresent([ActionCapability].self, forKey: .requestedCapabilities) ?? []
        self.status = try container.decode(ActionExecutionStatus.self, forKey: .status)
        self.message = try container.decode(String.self, forKey: .message)
        self.redactedOutput = try container.decodeIfPresent(String.self, forKey: .redactedOutput)
        self.redactedError = try container.decodeIfPresent(String.self, forKey: .redactedError)
        self.durationMilliseconds = try container.decodeIfPresent(Int.self, forKey: .durationMilliseconds)
        self.focusedApplication = try container.decodeIfPresent(FocusedApplication.self, forKey: .focusedApplication)
        self.executedAt = try container.decodeIfPresent(Date.self, forKey: .executedAt) ?? Date()
    }
}

public struct ActionExecutionResult: Codable, Equatable, Sendable {
    public var status: ActionExecutionStatus
    public var message: String
    public var executedAt: Date

    public init(status: ActionExecutionStatus, message: String, executedAt: Date = Date()) {
        self.status = status
        self.message = message
        self.executedAt = executedAt
    }
}

public enum ActionExecutionStatus: String, Codable, Sendable {
    case succeeded
    case failed
    case denied
    case timedOut
}

public struct FocusedApplication: Codable, Equatable, Sendable {
    public var bundleIdentifier: String?
    public var processName: String
    public var windowTitle: String?

    public init(bundleIdentifier: String? = nil, processName: String, windowTitle: String? = nil) {
        self.bundleIdentifier = bundleIdentifier
        self.processName = processName
        self.windowTitle = windowTitle
    }
}
