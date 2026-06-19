import Foundation

public struct PackageUpdateCheck: Equatable, Sendable {
    public var package: PackageRecord
    public var imported: EspansoImportResult
    public var checkedAt: Date

    public init(package: PackageRecord, imported: EspansoImportResult, checkedAt: Date = Date()) {
        self.package = package
        self.imported = imported
        self.checkedAt = checkedAt
    }
}

public struct PackageSnippetChange: Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var triggerSummary: [String]
    public var trust: TrustState
    public var introducesAction: Bool
    public var introducesRegex: Bool

    public init(snippet: Snippet, defaultPrefix: String) {
        self.id = snippet.id
        self.title = snippet.title
        self.triggerSummary = snippet.triggers.map {
            CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: defaultPrefix)
        }
        self.trust = snippet.trust
        self.introducesAction = snippet.action != nil || snippet.insertionMode == .action
        self.introducesRegex = snippet.triggers.contains { $0.kind == .regex }
    }
}

public struct PackageChangedSnippet: Equatable, Identifiable, Sendable {
    public var id: UUID
    public var before: Snippet
    public var after: Snippet
    public var trustChanged: Bool
    public var actionChanged: Bool
    public var regexChanged: Bool
    public var appScopeChanged: Bool

    public init(before: Snippet, after: Snippet) {
        self.id = before.id
        self.before = before
        self.after = after
        self.trustChanged = before.trust != after.trust
        self.actionChanged = before.action != after.action || before.insertionMode != after.insertionMode
        self.regexChanged = before.triggers.contains { $0.kind == .regex } != after.triggers.contains { $0.kind == .regex }
        self.appScopeChanged = before.appScopes != after.appScopes
    }
}

public struct PackageUpdateDiff: Equatable, Sendable {
    public var added: [PackageSnippetChange]
    public var removed: [PackageSnippetChange]
    public var changed: [PackageChangedSnippet]
    public var warnings: [String]

    public init(
        added: [PackageSnippetChange] = [],
        removed: [PackageSnippetChange] = [],
        changed: [PackageChangedSnippet] = [],
        warnings: [String] = []
    ) {
        self.added = added
        self.removed = removed
        self.changed = changed
        self.warnings = warnings
    }

    public var hasUnsafeChanges: Bool {
        added.contains { $0.introducesAction || $0.introducesRegex || $0.trust != .trusted }
            || changed.contains { $0.trustChanged || $0.actionChanged || $0.regexChanged || $0.appScopeChanged }
    }

    public static func compare(
        installed: [Snippet],
        imported: [Snippet],
        defaultPrefix: String
    ) -> PackageUpdateDiff {
        let installedByKey = Dictionary(grouping: installed, by: packageComparisonKey)
            .compactMapValues(\.first)
        let importedByKey = Dictionary(grouping: imported, by: packageComparisonKey)
            .compactMapValues(\.first)

        let installedKeys = Set(installedByKey.keys)
        let importedKeys = Set(importedByKey.keys)

        let added = importedKeys.subtracting(installedKeys)
            .compactMap { importedByKey[$0] }
            .map { PackageSnippetChange(snippet: $0, defaultPrefix: defaultPrefix) }
            .sorted { $0.title < $1.title }

        let removed = installedKeys.subtracting(importedKeys)
            .compactMap { installedByKey[$0] }
            .map { PackageSnippetChange(snippet: $0, defaultPrefix: defaultPrefix) }
            .sorted { $0.title < $1.title }

        let changed = installedKeys.intersection(importedKeys)
            .compactMap { key -> PackageChangedSnippet? in
                guard let before = installedByKey[key], let after = importedByKey[key], before != after else {
                    return nil
                }
                return PackageChangedSnippet(before: before, after: after)
            }
            .sorted { $0.before.title < $1.before.title }

        return PackageUpdateDiff(added: added, removed: removed, changed: changed)
    }

    private static func packageComparisonKey(_ snippet: Snippet) -> String {
        let source = snippet.packageProvenance?.sourcePath ?? ""
        return "\(source)|\(snippet.title)"
    }
}

public struct PackageRollbackSnapshot: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID { package.id }
    public var package: PackageRecord
    public var channel: LibraryChannel?
    public var snippets: [Snippet]
    public var capturedAt: Date

    public init(
        package: PackageRecord,
        channel: LibraryChannel? = nil,
        snippets: [Snippet],
        capturedAt: Date = Date()
    ) {
        self.package = package
        self.channel = channel
        self.snippets = snippets
        self.capturedAt = capturedAt
    }
}

public enum PackageRollbackService {
    public static func snapshot(
        package: PackageRecord,
        channel: LibraryChannel?,
        snippets: [Snippet],
        capturedAt: Date = Date()
    ) -> PackageRollbackSnapshot {
        PackageRollbackSnapshot(
            package: package,
            channel: channel,
            snippets: snippets,
            capturedAt: capturedAt
        )
    }

    public static func latestSnapshot(
        for packageID: UUID,
        in snapshots: [PackageRollbackSnapshot]
    ) -> PackageRollbackSnapshot? {
        snapshots
            .filter { $0.package.id == packageID }
            .sorted { $0.capturedAt > $1.capturedAt }
            .first
    }

    public static func upsert(
        _ snapshot: PackageRollbackSnapshot,
        into snapshots: inout [PackageRollbackSnapshot],
        limit: Int = 20
    ) {
        snapshots.removeAll { $0.package.id == snapshot.package.id }
        snapshots.insert(snapshot, at: 0)
        if snapshots.count > limit {
            snapshots.removeLast(snapshots.count - limit)
        }
    }
}
