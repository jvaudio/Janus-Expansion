import Foundation

public struct SnippetSearchMetadata: Equatable, Sendable {
    public var snippetID: UUID
    public var title: String

    public init(snippetID: UUID, title: String) {
        self.snippetID = snippetID
        self.title = title
    }
}

public enum SystemSearchMetadataService {
    public static func searchableSnippets(in library: JanusLibrary) -> [SnippetSearchMetadata] {
        library.snippets.compactMap { snippet in
            let title = snippet.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard snippet.trust == .trusted,
                  snippet.insertionMode != .action,
                  !title.isEmpty
            else {
                return nil
            }
            return SnippetSearchMetadata(snippetID: snippet.id, title: title)
        }
    }
}

public struct SearchMetadataDelta: Equatable, Sendable {
    public var removedIDs: [UUID]
    public var changed: [SnippetSearchMetadata]

    public init(previous: [SnippetSearchMetadata], current: [SnippetSearchMetadata]) {
        let old = Dictionary(previous.map { ($0.snippetID, $0) }, uniquingKeysWith: { a, _ in a })
        let newIDs = Set(current.map(\.snippetID))
        removedIDs = previous.filter { !newIDs.contains($0.snippetID) }.map(\.snippetID)
        changed = current.filter { old[$0.snippetID] != $0 }
    }
}
