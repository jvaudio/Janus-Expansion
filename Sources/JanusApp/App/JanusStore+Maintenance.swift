import Foundation
import JanusCore

/// Library Health → Similar (A7): meaning matches, inconsistent promises, and tag and folder
/// suggestions. Detection is deterministic and lives in `LibrarySimilarityService`; decisions
/// (Keep Both, Mark as Variants, Dismiss, Skip) are recorded in
/// `settings.dismissedSuggestionIDs`. Nothing is ever merged automatically.
extension JanusStore {
    /// Pairs still waiting for a decision, most urgent first.
    var similarSnippetPairs: [SimilarSnippetPair] {
        let decided = Set(library.manifest.settings.dismissedSuggestionIDs)
        return MaintenanceCache.shared.pairs(for: library).filter {
            !decided.contains($0.keepBothDecisionID) && !decided.contains($0.variantsDecisionID)
        }
    }

    /// Tag and folder suggestions not skipped yet, for snippets that still exist.
    var tagFolderSuggestions: [TagFolderSuggestion] {
        let decided = Set(library.manifest.settings.dismissedSuggestionIDs)
        return MaintenanceCache.shared.tagSuggestions(for: library).filter { suggestion in
            !decided.contains(suggestion.skipDecisionID)
                && library.snippets.contains { $0.id == suggestion.snippetID && $0.tagIDs.isEmpty }
        }
    }

    var untaggedSnippetCount: Int {
        LibrarySimilarityService.untaggedSnippetCount(in: library)
    }

    /// Recorded when the bulk suggestion card is dismissed; a new set of suggestions shows again.
    var bulkTagSuggestionDecisionID: String? {
        let suggestions = tagFolderSuggestions
        guard !suggestions.isEmpty else { return nil }
        return "similar-bulk:" + SuggestedTestCaseService.stableHash(suggestions.map(\.snippetID.uuidString).sorted().joined(separator: "|"))
    }

    var isBulkTagSuggestionDismissed: Bool {
        guard let id = bulkTagSuggestionDecisionID else { return true }
        return library.manifest.settings.dismissedSuggestionIDs.contains(id)
    }

    func keepBothSimilar(_ pair: SimilarSnippetPair) {
        recordMaintenanceDecision(pair.keepBothDecisionID)
    }

    /// Records the pair as intentional variants of each other. Their text is left as it is.
    func markSimilarAsVariants(_ pair: SimilarSnippetPair) {
        recordMaintenanceDecision(pair.variantsDecisionID)
    }

    func dismissBulkTagSuggestions() {
        guard let id = bulkTagSuggestionDecisionID else { return }
        recordMaintenanceDecision(id)
    }

    func skipTagFolderSuggestion(_ suggestion: TagFolderSuggestion) {
        recordMaintenanceDecision(suggestion.skipDecisionID)
    }

    /// Applies one suggestion: creates any new tags, adds the tags, and files the snippet.
    func acceptTagFolderSuggestion(_ suggestion: TagFolderSuggestion) {
        guard library.snippets.contains(where: { $0.id == suggestion.snippetID }) else { return }
        var copy = library
        var tagIDs = suggestion.tagIDs.filter { id in copy.manifest.tags.contains { $0.id == id } }
        for name in suggestion.newTagNames {
            if let existing = copy.manifest.tags.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                tagIDs.append(existing.id)
            } else {
                let palette = ["#0A84FF", "#30B0C7", "#34C759", "#FF9F0A", "#FF375F", "#BF5AF2", "#AC8E68", "#5E5CE6"]
                let tag = SnippetTag(name: name, colorHex: palette[copy.manifest.tags.count % palette.count])
                copy.manifest.tags.append(tag)
                tagIDs.append(tag.id)
            }
        }
        for tagID in tagIDs {
            _ = SnippetOrganizationService.addTag(tagID, to: [suggestion.snippetID], in: &copy)
        }
        if let folderID = suggestion.folderID, copy.manifest.folders.contains(where: { $0.id == folderID }) {
            _ = SnippetOrganizationService.moveSnippets([suggestion.snippetID], toFolder: folderID, in: &copy)
        }
        library = copy
    }

    /// Opens the snippet that owns the other side of a pair (the shared one, when there is one).
    func openSimilarOwner(_ pair: SimilarSnippetPair) {
        openMaintenanceSnippet(pair.secondID)
    }

    func openMaintenanceSnippet(_ snippetID: UUID) {
        guard library.snippets.contains(where: { $0.id == snippetID }) else { return }
        selectedFolderID = nil
        selectedTagID = nil
        selectedPackageID = nil
        selectedChannelID = nil
        selectedSmartCollectionID = nil
        selectSnippet(snippetID)
        isLibraryHealthPresented = false
    }

    /// "Scheduling Response · Decline Meeting (Team)": the owner's channel is named when shared.
    func similarPairTitle(_ pair: SimilarSnippetPair) -> String {
        [pair.firstID, pair.secondID].map(maintenanceSnippetLabel).joined(separator: " · ")
    }

    func similarPairHint(_ pair: SimilarSnippetPair) -> String? {
        guard let first = library.snippets.first(where: { $0.id == pair.firstID }),
              let second = library.snippets.first(where: { $0.id == pair.secondID })
        else { return nil }
        let firstOwner = ownerName(first)
        let secondOwner = ownerName(second)
        if firstOwner != secondOwner {
            return "Different owners: \(firstOwner) vs \(secondOwner)"
        }
        let firstFolder = first.folderID.flatMap { id in library.manifest.folders.first { $0.id == id }?.name }
        let secondFolder = second.folderID.flatMap { id in library.manifest.folders.first { $0.id == id }?.name }
        if let firstFolder, let secondFolder, firstFolder != secondFolder {
            return "Different folders: \(firstFolder) vs \(secondFolder)"
        }
        let prefix = library.manifest.settings.defaultPrefix
        let firstTrigger = first.triggers.first.map { CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: prefix) }
        let secondTrigger = second.triggers.first.map { CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: prefix) }
        if let firstTrigger, let secondTrigger, firstTrigger != secondTrigger {
            return "Different triggers: \(firstTrigger) vs \(secondTrigger)"
        }
        return nil
    }

    func maintenanceSnippetLabel(_ snippetID: UUID) -> String {
        guard let snippet = library.snippets.first(where: { $0.id == snippetID }) else { return "Unavailable snippet" }
        let title = snippet.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = title.isEmpty ? "Untitled snippet" : title
        if let channelID = snippet.channelID, channelID != LibraryChannel.personal.id,
           let channel = library.manifest.channels.first(where: { $0.id == channelID }) {
            return "\(name) (\(channel.name))"
        }
        if let package = snippet.packageProvenance {
            return "\(name) (\(package.packageName))"
        }
        return name
    }

    private func ownerName(_ snippet: Snippet) -> String {
        if let channelID = snippet.channelID, let channel = library.manifest.channels.first(where: { $0.id == channelID }) {
            return channel.name
        }
        if let package = snippet.packageProvenance { return package.packageName }
        return LibraryChannel.personal.name
    }

    private func recordMaintenanceDecision(_ id: String) {
        guard !library.manifest.settings.dismissedSuggestionIDs.contains(id) else { return }
        library.manifest.settings.dismissedSuggestionIDs.append(id)
    }
}

/// Memoizes similarity results until a snippet, channel, folder, tag, or choice group changes.
@MainActor
final class MaintenanceCache {
    static let shared = MaintenanceCache()

    private var pairKey: Int?
    private var cachedPairs: [SimilarSnippetPair] = []
    private var tagKey: Int?
    private var cachedTagSuggestions: [TagFolderSuggestion] = []

    func pairs(for library: JanusLibrary) -> [SimilarSnippetPair] {
        let key = fingerprint(library, includeOrganization: false)
        if key != pairKey {
            cachedPairs = LibrarySimilarityService.similarPairs(in: library)
            pairKey = key
        }
        return cachedPairs
    }

    func tagSuggestions(for library: JanusLibrary) -> [TagFolderSuggestion] {
        let key = fingerprint(library, includeOrganization: true)
        if key != tagKey {
            cachedTagSuggestions = LibrarySimilarityService.tagAndFolderSuggestions(in: library)
            tagKey = key
        }
        return cachedTagSuggestions
    }

    private func fingerprint(_ library: JanusLibrary, includeOrganization: Bool) -> Int {
        var hasher = Hasher()
        for snippet in library.snippets {
            hasher.combine(snippet.id)
            hasher.combine(snippet.title)
            hasher.combine(snippet.markdown)
            hasher.combine(snippet.channelID)
            hasher.combine(snippet.insertionMode)
            if includeOrganization {
                hasher.combine(snippet.tagIDs)
                hasher.combine(snippet.folderID)
            }
        }
        for group in library.manifest.choiceGroups {
            hasher.combine(group.memberIDs)
        }
        if includeOrganization {
            for tag in library.manifest.tags { hasher.combine(tag.id); hasher.combine(tag.name) }
            for folder in library.manifest.folders { hasher.combine(folder.id); hasher.combine(folder.name) }
        }
        return hasher.finalize()
    }
}
