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
