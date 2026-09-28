import Foundation

public enum SnippetSortOption: String, CaseIterable, Identifiable, Sendable {
    case updatedNewest
    case nameAscending
    case folderAscending
    case tagAscending
    case triggerAscending
    case trustAscending

    public var id: String { rawValue }
}

public enum SnippetOrganizationService {
    public static func sortedSnippets(
        _ snippets: [Snippet],
        in library: JanusLibrary,
        by option: SnippetSortOption
    ) -> [Snippet] {
        let foldersByID = Dictionary(library.manifest.folders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let tagsByID = Dictionary(library.manifest.tags.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let defaultPrefix = library.manifest.settings.defaultPrefix

        return snippets.sorted { lhs, rhs in
            switch option {
            case .updatedNewest:
                if lhs.updatedAt != rhs.updatedAt {
                    return lhs.updatedAt > rhs.updatedAt
                }
            case .nameAscending:
                if let result = orderedText(lhs.title, rhs.title) {
                    return result
                }
            case .folderAscending:
                if let result = orderedOptionalText(
                    folderName(for: lhs, foldersByID: foldersByID),
                    folderName(for: rhs, foldersByID: foldersByID)
                ) {
                    return result
                }
            case .tagAscending:
                if let result = orderedOptionalText(
                    tagSummary(for: lhs, tagsByID: tagsByID),
                    tagSummary(for: rhs, tagsByID: tagsByID)
                ) {
                    return result
                }
            case .triggerAscending:
                if let result = orderedOptionalText(
                    triggerSummary(for: lhs, defaultPrefix: defaultPrefix),
                    triggerSummary(for: rhs, defaultPrefix: defaultPrefix)
                ) {
                    return result
                }
            case .trustAscending:
                if let result = orderedText(lhs.trust.rawValue, rhs.trust.rawValue) {
                    return result
                }
            }

            return fallbackOrder(lhs, rhs)
        }
    }

    @discardableResult
    public static func deleteSnippets(
        _ snippetIDs: Set<UUID>,
        in library: inout JanusLibrary
    ) -> Int {
        guard !snippetIDs.isEmpty else { return 0 }
        let deletedIDs = Set(library.snippets.map(\.id)).intersection(snippetIDs)
        guard !deletedIDs.isEmpty else { return 0 }

        library.snippets.removeAll { deletedIDs.contains($0.id) }
        library.usageMetrics.removeAll { deletedIDs.contains($0.snippetID) }
        library.manifest.reviewRecords.removeAll { record in
            record.snippetID.map(deletedIDs.contains) == true
        }
        library.manifest.actionPermissionGrants.removeAll { deletedIDs.contains($0.snippetID) }
        return deletedIDs.count
    }

    @discardableResult
    public static func moveSnippets(
        _ snippetIDs: Set<UUID>,
        toFolder folderID: UUID?,
        in library: inout JanusLibrary,
        now: Date = Date()
    ) -> Int {
        guard !snippetIDs.isEmpty else { return 0 }
        if let folderID, !library.manifest.folders.contains(where: { $0.id == folderID }) {
            return 0
        }

        var changedCount = 0
        for index in library.snippets.indices where snippetIDs.contains(library.snippets[index].id) {
            guard library.snippets[index].folderID != folderID else { continue }
            library.snippets[index].folderID = folderID
            library.snippets[index].updatedAt = now
            changedCount += 1
        }
        return changedCount
    }

    @discardableResult
    public static func addTag(
        _ tagID: UUID,
        to snippetIDs: Set<UUID>,
        in library: inout JanusLibrary,
        now: Date = Date()
    ) -> Int {
        guard !snippetIDs.isEmpty,
              library.manifest.tags.contains(where: { $0.id == tagID })
        else { return 0 }

        var changedCount = 0
        for index in library.snippets.indices where snippetIDs.contains(library.snippets[index].id) {
            guard !library.snippets[index].tagIDs.contains(tagID) else { continue }
            library.snippets[index].tagIDs.append(tagID)
            library.snippets[index].updatedAt = now
            changedCount += 1
        }
        return changedCount
    }

    @discardableResult
    public static func removeTag(
        _ tagID: UUID,
        from snippetIDs: Set<UUID>,
        in library: inout JanusLibrary,
        now: Date = Date()
    ) -> Int {
        guard !snippetIDs.isEmpty,
              library.manifest.tags.contains(where: { $0.id == tagID })
        else { return 0 }

        var changedCount = 0
        for index in library.snippets.indices where snippetIDs.contains(library.snippets[index].id) {
            guard library.snippets[index].tagIDs.contains(tagID) else { continue }
            library.snippets[index].tagIDs.removeAll { $0 == tagID }
            library.snippets[index].updatedAt = now
            changedCount += 1
        }
        return changedCount
    }

    @discardableResult
    public static func deleteTag(
        _ tagID: UUID,
        in library: inout JanusLibrary,
        now: Date = Date()
    ) -> Int {
        guard library.manifest.tags.contains(where: { $0.id == tagID }) else { return 0 }

        library.manifest.tags.removeAll { $0.id == tagID }
        var changedCount = 0
        for index in library.snippets.indices where library.snippets[index].tagIDs.contains(tagID) {
            library.snippets[index].tagIDs.removeAll { $0 == tagID }
            library.snippets[index].updatedAt = now
            changedCount += 1
        }
        return changedCount
    }

    @discardableResult
    public static func deleteFolder(
        _ folderID: UUID,
        in library: inout JanusLibrary,
        now: Date = Date()
    ) -> Int {
        guard library.manifest.folders.contains(where: { $0.id == folderID }) else { return 0 }

        let deletedIDs = Set([folderID] + descendantFolderIDs(of: folderID, in: library.manifest.folders))
        library.manifest.folders.removeAll { deletedIDs.contains($0.id) }

        var changedCount = 0
        for index in library.snippets.indices where library.snippets[index].folderID.map(deletedIDs.contains) == true {
            library.snippets[index].folderID = nil
            library.snippets[index].updatedAt = now
            changedCount += 1
        }
        return changedCount
    }

    private static func descendantFolderIDs(of folderID: UUID, in folders: [SnippetFolder]) -> [UUID] {
        let children = folders.filter { $0.parentID == folderID }.map(\.id)
        return children + children.flatMap { descendantFolderIDs(of: $0, in: folders) }
    }

    private static func folderName(for snippet: Snippet, foldersByID: [UUID: SnippetFolder]) -> String? {
        guard let folderID = snippet.folderID else { return nil }
        return foldersByID[folderID]?.name
    }

    private static func tagSummary(for snippet: Snippet, tagsByID: [UUID: SnippetTag]) -> String? {
        let names = snippet.tagIDs.compactMap { tagsByID[$0]?.name }.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
        guard !names.isEmpty else { return nil }
        return names.joined(separator: ", ")
    }

    private static func triggerSummary(for snippet: Snippet, defaultPrefix: String) -> String? {
        let triggers = snippet.triggers
            .map { CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: defaultPrefix) }
            .filter { !$0.isEmpty }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        guard !triggers.isEmpty else { return nil }
        return triggers.joined(separator: ", ")
    }

    private static func orderedOptionalText(_ lhs: String?, _ rhs: String?) -> Bool? {
        switch (normalized(lhs), normalized(rhs)) {
        case (nil, nil):
            return nil
        case (nil, _?):
            return false
        case (_?, nil):
            return true
        case let (lhs?, rhs?):
            return orderedText(lhs, rhs)
        }
    }

    private static func orderedText(_ lhs: String, _ rhs: String) -> Bool? {
        let comparison = lhs.localizedCaseInsensitiveCompare(rhs)
        guard comparison != .orderedSame else { return nil }
        return comparison == .orderedAscending
    }

    private static func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func fallbackOrder(_ lhs: Snippet, _ rhs: Snippet) -> Bool {
        if let result = orderedText(lhs.title, rhs.title) {
            return result
        }
        if lhs.updatedAt != rhs.updatedAt {
            return lhs.updatedAt > rhs.updatedAt
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
