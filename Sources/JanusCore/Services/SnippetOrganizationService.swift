import Foundation

public enum SnippetOrganizationService {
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
}
