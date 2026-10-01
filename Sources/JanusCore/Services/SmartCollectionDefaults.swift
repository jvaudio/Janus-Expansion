import Foundation

/// Smart collections Janus adds once, on the first launch of Janus 28 (C8). They describe
/// library state, never the user's own folders or apps.
public enum SmartCollectionDefaults {
    public static let needsReviewID = UUID(uuidString: "00000000-0000-0000-0000-00000000C801")!
    public static let unusedID = UUID(uuidString: "00000000-0000-0000-0000-00000000C802")!

    public static var collections: [SmartCollection] {
        [
            SmartCollection(
                id: needsReviewID,
                name: "Needs Review",
                rule: SmartCollectionRule(conditions: [.trust([.packageReviewRequired]), .hasAction], matchesAll: false)
            ),
            SmartCollection(
                id: unusedID,
                name: "Unused 90 Days",
                rule: SmartCollectionRule(conditions: [.unusedForDays(90)])
            )
        ]
    }

    /// Adds the defaults that are not in the library yet (by ID). Returns true when it changed
    /// anything.
    @discardableResult
    public static func seed(into library: inout JanusLibrary) -> Bool {
        let existing = Set(library.manifest.smartCollections.map(\.id))
        let missing = collections.filter { !existing.contains($0.id) }
        guard !missing.isEmpty else { return false }
        library.manifest.smartCollections.append(contentsOf: missing)
        return true
    }
}

/// Editing metadata for smart-collection conditions: the kinds a rule can use and a default
/// condition for each.
public enum SmartCollectionConditionKind: String, CaseIterable, Identifiable, Sendable {
    case tag
    case folder
    case app
    case channel
    case trust
    case hasAction
    case reviewPending
    case unused
    case usedAtLeast

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .tag: "Tag"
        case .folder: "Folder"
        case .app: "App"
        case .channel: "Channel"
        case .trust: "Trust"
        case .hasAction: "Has an action"
        case .reviewPending: "Review pending"
        case .unused: "Unused for"
        case .usedAtLeast: "Used at least"
        }
    }

    public init(_ condition: SmartCollectionCondition) {
        switch condition {
        case .tag: self = .tag
        case .folder: self = .folder
        case .app: self = .app
        case .channel: self = .channel
        case .trust: self = .trust
        case .hasAction: self = .hasAction
        case .reviewPending: self = .reviewPending
        case .unusedForDays: self = .unused
        case .usedAtLeast: self = .usedAtLeast
        }
    }

    /// A reasonable first value for this kind in `library`, or nil when the library has nothing
    /// to pick (no tags, for example).
    public func defaultCondition(in library: JanusLibrary) -> SmartCollectionCondition? {
        switch self {
        case .tag:
            return library.manifest.tags.first.map { .tag($0.id) }
        case .folder:
            return library.manifest.folders.first.map { .folder($0.id) }
        case .app:
            return SmartCollectionEditing.knownApps(in: library).first.map { .app($0) } ?? .app("com.apple.mail")
        case .channel:
            return library.manifest.channels.first.map { .channel($0.id) }
        case .trust:
            return .trust([.packageReviewRequired])
        case .hasAction:
            return .hasAction
        case .reviewPending:
            return .reviewPending
        case .unused:
            return .unusedForDays(90)
        case .usedAtLeast:
            return .usedAtLeast(10)
        }
    }
}

public enum SmartCollectionEditing {
    public static let unusedDayChoices = [30, 60, 90, 180, 365]
    public static let usageCountChoices = [1, 5, 10, 25, 50, 100]

    /// Bundle identifiers the library already knows: app scopes and usage, most used first.
    public static func knownApps(in library: JanusLibrary) -> [String] {
        var counts: [String: Int] = [:]
        for metric in library.usageMetrics {
            for (app, count) in metric.appUsageSummary where app.contains(".") {
                counts[app.lowercased(), default: 0] += count
            }
        }
        for snippet in library.snippets {
            for scope in snippet.appScopes {
                if let bundleIdentifier = scope.bundleIdentifier?.lowercased() {
                    counts[bundleIdentifier, default: 0] += 0
                }
            }
        }
        return counts
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map(\.key)
    }

    /// A trimmed prefix, or nil when it is empty or contains whitespace.
    public static func normalizedPrefix(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        return String(trimmed.prefix(8))
    }
}

/// Pinned favorites (C8): ⌃1…⌃9 insert the first nine in order.
public enum PinnedSnippetService {
    public static let maximumShortcuts = 9

    /// The sidebar header's shortcut range: "⌃1" for one pin, "⌃1–3" for three, up to "⌃1–9".
    public static func shortcutRangeLabel(count: Int) -> String? {
        let shortcuts = min(count, maximumShortcuts)
        switch shortcuts {
        case ..<1: return nil
        case 1: return "⌃1"
        default: return "⌃1–\(shortcuts)"
        }
    }

    /// Pinned snippets that still exist, in pin order.
    public static func pinnedSnippets(in library: JanusLibrary) -> [Snippet] {
        let byID = Dictionary(library.snippets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return library.manifest.settings.pinnedSnippetIDs.compactMap { byID[$0] }
    }

    /// The pinned snippet ⌃`number` inserts (1-based), if any.
    public static func snippet(forShortcut number: Int, in library: JanusLibrary) -> Snippet? {
        guard (1...maximumShortcuts).contains(number) else { return nil }
        let pinned = pinnedSnippets(in: library)
        return pinned.indices.contains(number - 1) ? pinned[number - 1] : nil
    }
}
