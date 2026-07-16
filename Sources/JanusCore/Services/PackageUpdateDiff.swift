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
    public var introducesDynamicContent: Bool
    public var introducesAppScope: Bool

    public init(snippet: Snippet, defaultPrefix: String) {
        self.id = snippet.id
        self.title = snippet.title
        self.triggerSummary = snippet.triggers.map {
            CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: defaultPrefix)
        }
        self.trust = snippet.trust
        self.introducesAction = snippet.action != nil || snippet.insertionMode == .action
        self.introducesRegex = snippet.triggers.contains { $0.kind == .regex }
        self.introducesDynamicContent = !PackageUpdateDiff.dynamicMarkers(in: snippet.markdown).isEmpty
        self.introducesAppScope = !snippet.appScopes.isEmpty
    }

    public var reviewReasons: [String] {
        var reasons: [String] = []
        if trust != .trusted {
            reasons.append("Review")
        }
        if introducesAction {
            reasons.append("Action")
        }
        if introducesRegex {
            reasons.append("Regex")
        }
        if introducesDynamicContent {
            reasons.append("Dynamic")
        }
        if introducesAppScope {
            reasons.append("Scope")
        }
        return reasons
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
    public var dynamicContentChanged: Bool
    public var provenanceChanged: Bool

    public init(before: Snippet, after: Snippet) {
        self.id = before.id
        self.before = before
        self.after = after
        self.trustChanged = before.trust != after.trust
        self.actionChanged = before.action != after.action || before.insertionMode != after.insertionMode
        self.regexChanged = before.triggers.contains { $0.kind == .regex } != after.triggers.contains { $0.kind == .regex }
        self.appScopeChanged = before.appScopes != after.appScopes
        self.dynamicContentChanged = PackageUpdateDiff.dynamicMarkers(in: before.markdown) != PackageUpdateDiff.dynamicMarkers(in: after.markdown)
        self.provenanceChanged = PackageUpdateDiff.provenanceMarker(for: before.packageProvenance) != PackageUpdateDiff.provenanceMarker(for: after.packageProvenance)
    }

    public var reviewReasons: [String] {
        var reasons: [String] = []
        if trustChanged {
            reasons.append("Trust")
        }
        if actionChanged {
            reasons.append("Action")
        }
        if regexChanged {
            reasons.append("Regex")
        }
        if dynamicContentChanged {
            reasons.append("Dynamic")
        }
        if appScopeChanged {
            reasons.append("Scope")
        }
        if provenanceChanged {
            reasons.append("Provenance")
        }
        return reasons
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
        added.contains {
            $0.introducesAction
                || $0.introducesRegex
                || $0.introducesDynamicContent
                || $0.introducesAppScope
                || $0.trust != .trusted
        }
            || changed.contains {
                $0.trustChanged
                    || $0.actionChanged
                    || $0.regexChanged
                    || $0.dynamicContentChanged
                    || $0.appScopeChanged
                    || $0.provenanceChanged
            }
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
                guard let before = installedByKey[key],
                      let after = importedByKey[key],
                      !packageEquivalent(before, after)
                else {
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

    private static func packageEquivalent(_ before: Snippet, _ after: Snippet) -> Bool {
        before.title == after.title
            && before.folderID == after.folderID
            && before.tagIDs == after.tagIDs
            && before.triggers == after.triggers
            && before.appScopes == after.appScopes
            && before.markdown == after.markdown
            && before.insertionMode == after.insertionMode
            && provenanceMarker(for: before.packageProvenance) == provenanceMarker(for: after.packageProvenance)
            && before.trust == after.trust
            && before.action == after.action
    }

    static func provenanceMarker(for provenance: PackageProvenance?) -> String {
        guard let provenance else { return "" }
        return [
            provenance.packageName,
            provenance.sourcePath ?? ""
        ].joined(separator: "|")
    }

    static func dynamicMarkers(in markdown: String) -> [String] {
        let parsed = TemplateParser.parse(markdown)
        return dynamicMarkers(in: parsed.tokens) + parsed.issues.map { "issue:\($0.message)" }
    }

    private static func dynamicMarkers(in tokens: [SnippetToken]) -> [String] {
        tokens.flatMap { token -> [String] in
            switch token {
            case .text, .cursor:
                return []
            case let .variable(name):
                return ["variable:\(name)"]
            case let .formField(field):
                return ["field:\(field.id):\(field.kind.rawValue):\(field.isRequired)"]
            case let .optionalSection(section):
                return ["optional:\(section.id)"] + dynamicMarkers(in: section.tokens)
            case let .date(definition):
                return ["date:\(definition.format):\(definition.relativeOffsetDays)"]
            case .clipboard:
                return ["clipboard"]
            case .selection:
                return ["selection"]
            case let .nestedSnippet(reference):
                return ["snippet:\(reference.trigger ?? reference.snippetID?.uuidString ?? "")"]
            case let .randomChoice(choices):
                return ["random:\(choices.joined(separator: "|"))"]
            case let .counter(name):
                return ["counter:\(name)"]
            case let .image(id):
                return ["image:\(id.uuidString)"]
            case let .formula(expression):
                return ["formula:\(expression)"]
            case let .conditional(expression, thenTokens, elseTokens):
                return ["if:\(expression)"] + dynamicMarkers(in: thenTokens) + dynamicMarkers(in: elseTokens)
            case let .repeatSection(expression, variable, repeatedTokens):
                return ["repeat:\(expression):\(variable)"] + dynamicMarkers(in: repeatedTokens)
            case let .validation(expression, message):
                return ["validate:\(expression):\(message)"]
            }
        }
    }
}

public struct PackageRollbackSnapshot: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID { snapshotID }
    public var snapshotID: UUID
    public var package: PackageRecord
    public var channel: LibraryChannel?
    public var snippets: [Snippet]
    public var capturedAt: Date

    public init(
        snapshotID: UUID = UUID(),
        package: PackageRecord,
        channel: LibraryChannel? = nil,
        snippets: [Snippet],
        capturedAt: Date = Date()
    ) {
        self.snapshotID = snapshotID
        self.package = package
        self.channel = channel
        self.snippets = snippets
        self.capturedAt = capturedAt
    }

    private enum CodingKeys: String, CodingKey {
        case snapshotID
        case package
        case channel
        case snippets
        case capturedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.snapshotID = try container.decodeIfPresent(UUID.self, forKey: .snapshotID) ?? UUID()
        self.package = try container.decode(PackageRecord.self, forKey: .package)
        self.channel = try container.decodeIfPresent(LibraryChannel.self, forKey: .channel)
        self.snippets = try container.decodeIfPresent([Snippet].self, forKey: .snippets) ?? []
        self.capturedAt = try container.decodeIfPresent(Date.self, forKey: .capturedAt) ?? Date()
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
        snapshots.removeAll { $0.id == snapshot.id }
        snapshots.insert(snapshot, at: 0)
        snapshots.sort { $0.capturedAt > $1.capturedAt }
        if snapshots.count > limit {
            snapshots.removeLast(snapshots.count - limit)
        }
    }
}
