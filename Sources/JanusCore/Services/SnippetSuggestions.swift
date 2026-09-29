import Foundation

public enum SnippetSuggestionKind: String, Codable, CaseIterable, Sendable {
    case exactDuplicate
    case suggestedTrigger
    case conflictWarning
    case missingMetadata
    case similarSnippet
    case unusedCleanup
    case staleCleanup
    case reviewRequired
}

public struct SnippetSuggestion: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var kind: SnippetSuggestionKind
    public var snippetID: UUID?
    public var relatedSnippetIDs: [UUID]
    public var title: String
    public var message: String
    public var explanation: String
    public var proposedTrigger: String?

    public init(
        id: String,
        kind: SnippetSuggestionKind,
        snippetID: UUID? = nil,
        relatedSnippetIDs: [UUID] = [],
        title: String,
        message: String,
        explanation: String,
        proposedTrigger: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.snippetID = snippetID
        self.relatedSnippetIDs = relatedSnippetIDs
        self.title = title
        self.message = message
        self.explanation = explanation
        self.proposedTrigger = proposedTrigger
    }
}

public enum SnippetSuggestionService {
    public static func suggestions(for library: JanusLibrary, now: Date = Date()) -> [SnippetSuggestion] {
        guard library.manifest.settings.snippetSuggestionsEnabled else {
            return []
        }

        let dismissed = Set(library.manifest.settings.dismissedSuggestionIDs)
        let healthIssues = LibraryHealthService.issues(for: library, now: now)
        let exactDuplicateGroups = SnippetSuggestionResolutionService.exactDuplicateGroups(in: library)
        var suggestions: [SnippetSuggestion] = []

        suggestions.append(contentsOf: exactDuplicateSuggestions(for: library, groups: exactDuplicateGroups))
        suggestions.append(contentsOf: triggerSuggestions(for: library))
        suggestions.append(contentsOf: conflictSuggestions(for: library, exactDuplicateGroups: exactDuplicateGroups))
        suggestions.append(contentsOf: missingMetadataSuggestions(for: library))
        suggestions.append(contentsOf: similarSnippetSuggestions(for: library, exactDuplicateGroups: exactDuplicateGroups))
        suggestions.append(contentsOf: cleanupSuggestions(for: library, healthIssues: healthIssues))
        suggestions.append(contentsOf: reviewSuggestions(for: library, healthIssues: healthIssues))

        return suggestions
            .filter { !dismissed.contains($0.id) }
            .sorted { left, right in
                if priority(left.kind) == priority(right.kind) {
                    return left.title.localizedCaseInsensitiveCompare(right.title) == .orderedAscending
                }
                return priority(left.kind) < priority(right.kind)
            }
    }

    private static func exactDuplicateSuggestions(
        for library: JanusLibrary,
        groups: [[UUID]]
    ) -> [SnippetSuggestion] {
        groups.compactMap { ids in
            guard let survivorID = SnippetSuggestionResolutionService.canonicalSurvivor(in: ids, library: library),
                  let survivor = library.snippets.first(where: { $0.id == survivorID })
            else {
                return nil
            }
            let trigger = survivor.triggers.first.map {
                CompiledSnippetMatcher.effectiveTrigger(
                    $0,
                    defaultPrefix: library.manifest.settings.defaultPrefix
                )
            }
            let triggerSummary = trigger.map { " for \($0)" } ?? ""
            return SnippetSuggestion(
                id: stableID("exact-duplicate", ids.map(\.uuidString).sorted().joined(separator: "|")),
                kind: .exactDuplicate,
                snippetID: survivorID,
                relatedSnippetIDs: ids,
                title: "Remove exact duplicates",
                message: "\(ids.count) identical entries\(triggerSummary) can be consolidated.",
                explanation: "Janus verified that their content, behavior, organization, provenance, trust, and assets match. The most-used copy will be retained and usage will be combined."
            )
        }
    }

    public static func suggestedTrigger(from title: String, defaultPrefix: String = ":") -> String? {
        let words = title
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        guard !words.isEmpty else { return nil }

        let base: String
        if words.count == 1 {
            base = String(words[0].prefix(10))
        } else {
            let initials = words.map { String($0.prefix(1)) }.joined()
            base = initials.count >= 2 ? initials : words.joined()
        }

        guard !base.isEmpty else { return nil }
        return defaultPrefix + base
    }

    private static func triggerSuggestions(for library: JanusLibrary) -> [SnippetSuggestion] {
        let occupiedTriggers = Set(library.snippets.flatMap { snippet in
            snippet.triggers.map {
                CompiledSnippetMatcher.effectiveTrigger(
                    $0,
                    defaultPrefix: library.manifest.settings.defaultPrefix
                )
            }
        })
        return library.snippets.compactMap { snippet in
            let existingTriggers = snippet.triggers.map {
                CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: library.manifest.settings.defaultPrefix)
            }
            guard let proposed = suggestedTrigger(from: snippet.title, defaultPrefix: library.manifest.settings.defaultPrefix),
                  !existingTriggers.contains(proposed),
                  !occupiedTriggers.contains(proposed)
            else {
                return nil
            }

            if !snippet.triggers.isEmpty,
               !snippet.triggers.contains(where: { $0.value == "new" || $0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                return nil
            }

            return SnippetSuggestion(
                id: stableID("trigger", snippet.id.uuidString, proposed),
                kind: .suggestedTrigger,
                snippetID: snippet.id,
                title: "Suggest \(proposed)",
                message: "Add a trigger generated from \(snippet.title).",
                explanation: "This suggestion is deterministic: Janus derives initials or a short slug from the snippet title.",
                proposedTrigger: proposed
            )
        }
    }

    private static func conflictSuggestions(
        for library: JanusLibrary,
        exactDuplicateGroups: [[UUID]]
    ) -> [SnippetSuggestion] {
        let exactGroups = Set(exactDuplicateGroups.map(Set.init))
        return ConflictDetector.report(for: library).triggerConflicts.compactMap { conflict in
            guard !exactGroups.contains(Set(conflict.snippetIDs)) else { return nil }
            return SnippetSuggestion(
                id: stableID("conflict", conflict.trigger, conflict.snippetIDs.map(\.uuidString).sorted().joined(separator: "|")),
                kind: .conflictWarning,
                snippetID: conflict.snippetIDs.first,
                relatedSnippetIDs: conflict.snippetIDs,
                title: "Resolve \(conflict.trigger)",
                message: conflict.note,
                explanation: "The same trigger appears on multiple snippets in overlapping scope. Janus will not resolve it automatically."
            )
        }
    }

    private static func missingMetadataSuggestions(for library: JanusLibrary) -> [SnippetSuggestion] {
        library.snippets.compactMap { snippet in
            guard snippet.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !snippet.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  snippet.packageProvenance == nil,
                  snippet.builtInKind == nil,
                  snippet.action == nil,
                  snippet.insertionMode != .action
            else {
                return nil
            }
            return SnippetSuggestion(
                id: stableID("missing-metadata", snippet.id.uuidString),
                kind: .missingMetadata,
                snippetID: snippet.id,
                title: "Name untitled snippet",
                message: "This snippet needs a descriptive title and may need a shortcut.",
                explanation: "Open the snippet to add metadata, or use Apple Intelligence to propose a title and unique shortcut. Its body will not be changed."
            )
        }
    }

    private static func similarSnippetSuggestions(
        for library: JanusLibrary,
        exactDuplicateGroups: [[UUID]]
    ) -> [SnippetSuggestion] {
        let exactGroups = Set(exactDuplicateGroups.map(Set.init))
        let groups = Dictionary(grouping: library.snippets) { snippet in
            normalizedBody(snippet.markdown)
        }
        return groups.compactMap { key, snippets in
            let snippets = snippets.sorted { $0.title < $1.title }
            guard !key.isEmpty, snippets.count > 1 else { return nil }
            let ids = snippets.map(\.id)
            guard !exactGroups.contains(Set(ids)) else { return nil }
            return SnippetSuggestion(
                id: stableID("similar", ids.map(\.uuidString).sorted().joined(separator: "|")),
                kind: .similarSnippet,
                snippetID: ids.first,
                relatedSnippetIDs: ids,
                title: "Review similar snippets",
                message: "\(snippets.count) snippets share the same body.",
                explanation: "Janus compares normalized snippet bodies locally and suggests review when multiple snippets appear identical."
            )
        }
    }

    private static func cleanupSuggestions(
        for library: JanusLibrary,
        healthIssues: [LibraryHealthIssue]
    ) -> [SnippetSuggestion] {
        healthIssues.compactMap { issue in
            guard let snippetID = issue.snippetID,
                  let snippet = library.snippets.first(where: { $0.id == snippetID })
            else {
                return nil
            }

            switch issue.kind {
            case .unusedSnippet:
                return SnippetSuggestion(
                    id: stableID("unused", snippetID.uuidString),
                    kind: .unusedCleanup,
                    snippetID: snippetID,
                    title: "Review unused snippet",
                    message: "\(snippet.title) has no recorded successful expansions.",
                    explanation: "Usage metrics are local-only. Janus suggests cleanup but does not disable or delete snippets automatically."
                )
            case .staleSnippet:
                return SnippetSuggestion(
                    id: stableID("stale", snippetID.uuidString),
                    kind: .staleCleanup,
                    snippetID: snippetID,
                    title: "Review stale snippet",
                    message: issue.message,
                    explanation: "This is based on local last-used and updated timestamps, not cloud telemetry."
                )
            default:
                return nil
            }
        }
    }

    private static func reviewSuggestions(
        for library: JanusLibrary,
        healthIssues: [LibraryHealthIssue]
    ) -> [SnippetSuggestion] {
        healthIssues.compactMap { issue in
            guard issue.kind == .reviewRequired,
                  let snippetID = issue.snippetID,
                  let snippet = library.snippets.first(where: { $0.id == snippetID })
            else {
                return nil
            }

            return SnippetSuggestion(
                id: stableID("review", snippetID.uuidString),
                kind: .reviewRequired,
                snippetID: snippetID,
                title: "Review \(snippet.title)",
                message: issue.message,
                explanation: "Imported or action-capable snippets require explicit trust before use."
            )
        }
    }

    private static func normalizedBody(_ value: String) -> String {
        value
            .lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func priority(_ kind: SnippetSuggestionKind) -> Int {
        switch kind {
        case .exactDuplicate: 0
        case .conflictWarning: 1
        case .missingMetadata: 2
        case .reviewRequired: 3
        case .suggestedTrigger: 4
        case .similarSnippet: 5
        case .unusedCleanup: 6
        case .staleCleanup: 7
        }
    }

    private static func stableID(_ parts: String...) -> String {
        parts.joined(separator: "::")
    }
}
