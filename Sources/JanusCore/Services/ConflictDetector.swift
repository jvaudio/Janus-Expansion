import Foundation

public struct ConflictReport: Equatable, Sendable {
    public var triggerConflicts: [TriggerConflict]
    public var tagColorIssues: [TagColorIssue]
    public var bestEffortShortcutWarnings: [ShortcutWarning]

    public init(
        triggerConflicts: [TriggerConflict] = [],
        tagColorIssues: [TagColorIssue] = [],
        bestEffortShortcutWarnings: [ShortcutWarning] = []
    ) {
        self.triggerConflicts = triggerConflicts
        self.tagColorIssues = tagColorIssues
        self.bestEffortShortcutWarnings = bestEffortShortcutWarnings
    }
}

public struct TriggerConflict: Equatable, Sendable {
    public var trigger: String
    public var snippetIDs: [UUID]
    public var note: String
}

public struct TagColorIssue: Equatable, Sendable {
    public var tagID: UUID
    public var colorHex: String
}

public struct ShortcutWarning: Equatable, Sendable {
    public var trigger: String
    public var note: String
}

public enum ConflictDetector {
    private static let commonMacShortcutTokens = ["cmd", "command", "⌘", "ctrl", "control", "⌃", "option", "⌥"]

    public static func report(for library: JanusLibrary) -> ConflictReport {
        var triggersByValue: [String: [UUID]] = [:]

        for snippet in library.snippets {
            for trigger in snippet.triggers where trigger.kind != .regex {
                let effective = CompiledSnippetMatcher.effectiveTrigger(
                    trigger,
                    defaultPrefix: library.manifest.settings.defaultPrefix
                )
                triggersByValue[effective, default: []].append(snippet.id)
            }
        }

        let triggerConflicts = triggersByValue.compactMap { trigger, ids -> TriggerConflict? in
            let uniqueIDs = Array(Set(ids))
            guard uniqueIDs.count > 1 else { return nil }
            return TriggerConflict(
                trigger: trigger,
                snippetIDs: uniqueIDs.sorted { $0.uuidString < $1.uuidString },
                note: "Multiple snippets share this trigger in overlapping scope."
            )
        }

        let tagIssues = library.manifest.tags.compactMap { tag -> TagColorIssue? in
            TagColorValidator.isValid(tag.colorHex) ? nil : TagColorIssue(tagID: tag.id, colorHex: tag.colorHex)
        }

        let shortcutWarnings = library.snippets.flatMap { snippet in
            snippet.triggers.compactMap { trigger -> ShortcutWarning? in
                let lowercased = trigger.value.lowercased()
                guard commonMacShortcutTokens.contains(where: lowercased.contains) else { return nil }
                return ShortcutWarning(
                    trigger: trigger.value,
                    note: "Best-effort warning: macOS cannot expose every app-private shortcut."
                )
            }
        }

        return ConflictReport(
            triggerConflicts: triggerConflicts,
            tagColorIssues: tagIssues,
            bestEffortShortcutWarnings: shortcutWarnings
        )
    }
}
