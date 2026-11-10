import CoreSpotlight
import JanusCore
import UniformTypeIdentifiers

@MainActor
final class SnippetSpotlightIndexer {
    nonisolated private static let domainIdentifier = "com.janusapp.snippets"

    private let index: CSSearchableIndex
    private var pendingMetadata: [SnippetSearchMetadata]?
    private var appliedMetadata: [SnippetSearchMetadata]?
    private var requestedMetadata: [SnippetSearchMetadata]?
    private var debounceTask: Task<Void, Never>?
    private var isUpdating = false

    init(index: CSSearchableIndex = .default()) {
        self.index = index
    }

    func update(with library: JanusLibrary) {
        let metadata = library.manifest.settings.spotlightIndexingEnabled
            ? SystemSearchMetadataService.searchableSnippets(in: library) : []
        guard requestedMetadata != metadata else { return }
        requestedMetadata = metadata
        pendingMetadata = metadata
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            self?.startNextUpdateIfNeeded()
        }
    }

    private func startNextUpdateIfNeeded() {
        guard !isUpdating, let metadata = pendingMetadata else { return }
        pendingMetadata = nil
        isUpdating = true
        Task { [weak self] in
            guard let self else { return }
            do {
                // Reconcile unknown leftovers once on launch. All later updates are incremental.
                if appliedMetadata == nil {
                    try await index.deleteSearchableItems(withDomainIdentifiers: [Self.domainIdentifier])
                }
                let delta = SearchMetadataDelta(previous: appliedMetadata ?? [], current: metadata)
                if !delta.removedIDs.isEmpty {
                    try await index.deleteSearchableItems(withIdentifiers: delta.removedIDs.map { "snippet:\($0.uuidString)" })
                }
                if !delta.changed.isEmpty {
                    try await index.indexSearchableItems(delta.changed.map(Self.searchableItem))
                }
                appliedMetadata = metadata
            } catch {
                requestedMetadata = nil // A later update may retry the failed delta.
                NSLog("Janus could not update Spotlight metadata: \(error.localizedDescription)")
            }
            isUpdating = false
            startNextUpdateIfNeeded()
        }
    }

    nonisolated private static func searchableItem(for metadata: SnippetSearchMetadata) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .text)
        attributes.title = metadata.title
        attributes.displayName = metadata.title
        attributes.contentURL = URL(string: "janus://snippet/\(metadata.snippetID.uuidString)")
        let item = CSSearchableItem(
            uniqueIdentifier: "snippet:\(metadata.snippetID.uuidString)",
            domainIdentifier: domainIdentifier,
            attributeSet: attributes
        )
        item.expirationDate = .distantFuture
        return item
    }
}
