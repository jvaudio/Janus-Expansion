import Foundation
import JanusCore

extension JanusStore {
    /// Settings → AI status for the semantic search engine, for example "Index ready · 84 snippets",
    /// "Building index · 12 of 84", or "Off".
    var semanticIndexStatusText: String {
        semanticIndex.statusText
    }

    /// Rebuilds the on-device meaning index from the current library.
    func rebuildSemanticIndex() {
        semanticIndex.rebuild()
    }

    /// Deletes the on-device meaning index; it is rebuilt the next time semantic search runs.
    func deleteSemanticIndex() {
        semanticIndex.delete()
    }
}
