import CoreSpotlight
import JanusCore
import UniformTypeIdentifiers

@MainActor
final class SnippetSpotlightIndexer {
    nonisolated private static let domainIdentifier = "com.janusapp.snippets"

    private let index: CSSearchableIndex
    private var pendingLibrary: JanusLibrary?
    private var isUpdating = false

    init(index: CSSearchableIndex = .default()) {
        self.index = index
    }

    func update(with library: JanusLibrary) {
        pendingLibrary = library
        startNextUpdateIfNeeded()
    }

    private func startNextUpdateIfNeeded() {
        guard !isUpdating, let library = pendingLibrary else { return }
        pendingLibrary = nil
        isUpdating = true

        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.index.deleteSearchableItems(withDomainIdentifiers: [Self.domainIdentifier])
                if library.manifest.settings.spotlightIndexingEnabled {
                    let items = SystemSearchMetadataService.searchableSnippets(in: library).map(Self.searchableItem)
                    if !items.isEmpty {
                        try await self.index.indexSearchableItems(items)
                    }
                }
            } catch {
                NSLog("Janus could not update Spotlight metadata: \(error.localizedDescription)")
            }
            self.finishUpdate()
        }
    }

    private func finishUpdate() {
        isUpdating = false
        startNextUpdateIfNeeded()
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
