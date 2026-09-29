import Foundation

public enum SnippetSuggestionResolutionPlan: Equatable, Sendable {
    case addTrigger(suggestionID: String, snippetID: UUID, proposedTrigger: String)
    case removeExactDuplicates(suggestionID: String, survivorID: UUID, duplicateIDs: [UUID])

    public var suggestionID: String {
        switch self {
        case let .addTrigger(suggestionID, _, _),
             let .removeExactDuplicates(suggestionID, _, _):
            suggestionID
        }
    }
}

public struct SnippetSuggestionResolutionOutcome: Equatable, Sendable {
    public var selectedSnippetID: UUID
    public var removedSnippetIDs: [UUID]

    public init(selectedSnippetID: UUID, removedSnippetIDs: [UUID] = []) {
        self.selectedSnippetID = selectedSnippetID
        self.removedSnippetIDs = removedSnippetIDs
    }
}

public enum SnippetSuggestionResolutionError: Error, Equatable, Sendable {
    case noLongerApplicable
}

public enum SnippetSuggestionResolutionService {
    public static func plan(
        for suggestion: SnippetSuggestion,
        in library: JanusLibrary
    ) -> SnippetSuggestionResolutionPlan? {
        switch suggestion.kind {
        case .suggestedTrigger:
            guard let snippetID = suggestion.snippetID,
                  library.snippets.contains(where: { $0.id == snippetID }),
                  let proposedTrigger = normalizedTrigger(suggestion.proposedTrigger),
                  isTriggerUnique(proposedTrigger, excluding: snippetID, in: library)
            else {
                return nil
            }
            return .addTrigger(
                suggestionID: suggestion.id,
                snippetID: snippetID,
                proposedTrigger: proposedTrigger
            )
        case .exactDuplicate:
            let requestedIDs = Set(suggestion.relatedSnippetIDs)
            guard requestedIDs.count > 1,
                  let group = exactDuplicateGroups(in: library).first(where: { Set($0) == requestedIDs }),
                  let survivorID = canonicalSurvivor(in: group, library: library)
            else {
                return nil
            }
            return .removeExactDuplicates(
                suggestionID: suggestion.id,
                survivorID: survivorID,
                duplicateIDs: group.filter { $0 != survivorID }.sorted(by: uuidAscending)
            )
        case .conflictWarning, .missingMetadata, .similarSnippet, .unusedCleanup, .staleCleanup, .reviewRequired:
            return nil
        }
    }

    public static func apply(
        _ plan: SnippetSuggestionResolutionPlan,
        to library: inout JanusLibrary,
        now: Date = Date()
    ) throws -> SnippetSuggestionResolutionOutcome {
        switch plan {
        case let .addTrigger(_, snippetID, proposedTrigger):
            guard let snippetIndex = library.snippets.firstIndex(where: { $0.id == snippetID }),
                  isTriggerUnique(proposedTrigger, excluding: snippetID, in: library),
                  !effectiveTriggers(for: library.snippets[snippetIndex], in: library).contains(proposedTrigger)
            else {
                throw SnippetSuggestionResolutionError.noLongerApplicable
            }

            let defaultPrefix = library.manifest.settings.defaultPrefix
            let storedValue = proposedTrigger.hasPrefix(defaultPrefix)
                ? String(proposedTrigger.dropFirst(defaultPrefix.count))
                : proposedTrigger
            guard !storedValue.isEmpty else {
                throw SnippetSuggestionResolutionError.noLongerApplicable
            }

            library.snippets[snippetIndex].triggers.append(
                SnippetTrigger(kind: .prefix, value: storedValue, usesDefaultPrefix: true)
            )
            library.snippets[snippetIndex].updatedAt = now
            return SnippetSuggestionResolutionOutcome(selectedSnippetID: snippetID)

        case let .removeExactDuplicates(_, survivorID, duplicateIDs):
            let plannedIDs = Set([survivorID] + duplicateIDs)
            guard plannedIDs.count > 1,
                  let currentGroup = exactDuplicateGroups(in: library).first(where: { Set($0) == plannedIDs }),
                  canonicalSurvivor(in: currentGroup, library: library) == survivorID
            else {
                throw SnippetSuggestionResolutionError.noLongerApplicable
            }

            let aggregate = aggregateMetrics(for: currentGroup, survivorID: survivorID, in: library)
            library.usageMetrics.removeAll { plannedIDs.contains($0.snippetID) }
            if let aggregate {
                library.usageMetrics.append(aggregate)
            }

            guard let survivorIndex = library.snippets.firstIndex(where: { $0.id == survivorID }) else {
                throw SnippetSuggestionResolutionError.noLongerApplicable
            }
            library.snippets[survivorIndex].updatedAt = now

            let removedIDs = Set(duplicateIDs)
            guard SnippetOrganizationService.deleteSnippets(removedIDs, in: &library) == removedIDs.count else {
                throw SnippetSuggestionResolutionError.noLongerApplicable
            }
            return SnippetSuggestionResolutionOutcome(
                selectedSnippetID: survivorID,
                removedSnippetIDs: duplicateIDs.sorted(by: uuidAscending)
            )
        }
    }

    public static func exactDuplicateGroups(in library: JanusLibrary) -> [[UUID]] {
        let candidates = library.snippets.filter(isEligibleForExactDuplicateResolution)
        var groups: [[Snippet]] = []

        for snippet in candidates {
            if let groupIndex = groups.firstIndex(where: {
                guard let representative = $0.first else { return false }
                return exactDuplicate(representative, snippet, in: library)
            }) {
                groups[groupIndex].append(snippet)
            } else {
                groups.append([snippet])
            }
        }

        return groups
            .filter { $0.count > 1 }
            .map { $0.map(\.id).sorted(by: uuidAscending) }
            .sorted { left, right in
                guard let leftID = left.first, let rightID = right.first else { return left.count < right.count }
                return uuidAscending(leftID, rightID)
            }
    }

    public static func canonicalSurvivor(
        in snippetIDs: [UUID],
        library: JanusLibrary
    ) -> UUID? {
        let metricByID = Dictionary(
            library.usageMetrics.map { ($0.snippetID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return library.snippets
            .filter { snippetIDs.contains($0.id) }
            .sorted { left, right in
                let leftMetric = metricByID[left.id]
                let rightMetric = metricByID[right.id]
                let leftCount = leftMetric?.expansionCount ?? 0
                let rightCount = rightMetric?.expansionCount ?? 0
                if leftCount != rightCount { return leftCount > rightCount }

                let leftActivity = leftMetric?.lastUsedAt ?? left.updatedAt
                let rightActivity = rightMetric?.lastUsedAt ?? right.updatedAt
                if leftActivity != rightActivity { return leftActivity > rightActivity }
                if left.updatedAt != right.updatedAt { return left.updatedAt > right.updatedAt }
                return uuidAscending(left.id, right.id)
            }
            .first?
            .id
    }

    private static func isEligibleForExactDuplicateResolution(_ snippet: Snippet) -> Bool {
        snippet.packageProvenance == nil
            && snippet.builtInKind == nil
            && snippet.action == nil
            && snippet.insertionMode != .action
    }

    private static func exactDuplicate(
        _ left: Snippet,
        _ right: Snippet,
        in library: JanusLibrary
    ) -> Bool {
        left.title == right.title
            && left.markdown == right.markdown
            && left.folderID == right.folderID
            && Set(left.tagIDs) == Set(right.tagIDs)
            && triggerSignatures(left, in: library) == triggerSignatures(right, in: library)
            && Set(left.appScopes) == Set(right.appScopes)
            && left.insertionMode == right.insertionMode
            && left.trust == right.trust
            && left.channelID == right.channelID
            && assetSignatures(left) == assetSignatures(right)
            && left.packageProvenance == right.packageProvenance
            && left.action == right.action
            && left.builtInKind == right.builtInKind
    }

    private struct TriggerSignature: Hashable {
        var kind: TriggerKind
        var effectiveValue: String
        var wordBoundary: Bool
        var propagateCase: Bool
    }

    private static func triggerSignatures(_ snippet: Snippet, in library: JanusLibrary) -> Set<TriggerSignature> {
        Set(snippet.triggers.map { trigger in
            TriggerSignature(
                kind: trigger.kind,
                effectiveValue: CompiledSnippetMatcher.effectiveTrigger(
                    trigger,
                    defaultPrefix: library.manifest.settings.defaultPrefix
                ),
                wordBoundary: trigger.wordBoundary,
                propagateCase: trigger.propagateCase
            )
        })
    }

    private struct AssetSignature: Hashable {
        var contentHash: String
        var mediaType: String
        var originalFilename: String
        var byteSize: Int
        var pixelWidth: Int?
        var pixelHeight: Int?
        var accessibilityDescription: String
    }

    private static func assetSignatures(_ snippet: Snippet) -> [AssetSignature] {
        snippet.assets.map { asset in
            AssetSignature(
                contentHash: asset.contentHash,
                mediaType: asset.mediaType,
                originalFilename: asset.originalFilename,
                byteSize: asset.byteSize,
                pixelWidth: asset.pixelWidth,
                pixelHeight: asset.pixelHeight,
                accessibilityDescription: asset.accessibilityDescription
            )
        }
        .sorted { left, right in
            let leftKey = "\(left.contentHash)|\(left.mediaType)|\(left.originalFilename)|\(left.byteSize)|\(left.pixelWidth ?? -1)|\(left.pixelHeight ?? -1)|\(left.accessibilityDescription)"
            let rightKey = "\(right.contentHash)|\(right.mediaType)|\(right.originalFilename)|\(right.byteSize)|\(right.pixelWidth ?? -1)|\(right.pixelHeight ?? -1)|\(right.accessibilityDescription)"
            return leftKey < rightKey
        }
    }

    private static func aggregateMetrics(
        for snippetIDs: [UUID],
        survivorID: UUID,
        in library: JanusLibrary
    ) -> SnippetUsageMetric? {
        let metrics = library.usageMetrics.filter { snippetIDs.contains($0.snippetID) }
        guard !metrics.isEmpty else { return nil }

        var appUsageSummary: [String: Int] = [:]
        for metric in metrics {
            for (application, count) in metric.appUsageSummary {
                appUsageSummary[application, default: 0] += count
            }
        }

        return SnippetUsageMetric(
            snippetID: survivorID,
            expansionCount: metrics.reduce(0) { $0 + $1.expansionCount },
            failedExpansionCount: metrics.reduce(0) { $0 + $1.failedExpansionCount },
            lastUsedAt: metrics.compactMap(\.lastUsedAt).max(),
            appUsageSummary: appUsageSummary,
            estimatedSecondsSaved: metrics.reduce(0) { $0 + $1.estimatedSecondsSaved }
        )
    }

    private static func effectiveTriggers(for snippet: Snippet, in library: JanusLibrary) -> Set<String> {
        Set(snippet.triggers.map {
            CompiledSnippetMatcher.effectiveTrigger(
                $0,
                defaultPrefix: library.manifest.settings.defaultPrefix
            )
        })
    }

    private static func isTriggerUnique(
        _ proposedTrigger: String,
        excluding snippetID: UUID,
        in library: JanusLibrary
    ) -> Bool {
        !library.snippets.contains { snippet in
            snippet.id != snippetID && effectiveTriggers(for: snippet, in: library).contains(proposedTrigger)
        }
    }

    private static func normalizedTrigger(_ trigger: String?) -> String? {
        guard let trigger = trigger?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trigger.isEmpty
        else {
            return nil
        }
        return trigger
    }

    private static func uuidAscending(_ left: UUID, _ right: UUID) -> Bool {
        left.uuidString < right.uuidString
    }
}
