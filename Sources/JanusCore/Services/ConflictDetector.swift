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

    public var issueCount: Int {
        triggerConflicts.count + tagColorIssues.count + bestEffortShortcutWarnings.count
    }
}

public struct TriggerConflict: Equatable, Sendable {
    public var trigger: String
    public var snippetIDs: [UUID]
    public var severity: ConflictSeverity
    public var provenanceSummary: String
    public var suggestedFixes: [ConflictSuggestedFix]
    public var note: String
}

public struct TagColorIssue: Equatable, Sendable {
    public var tagID: UUID
    public var colorHex: String
    public var severity: ConflictSeverity = .warning
}

public struct ShortcutWarning: Equatable, Sendable {
    public var trigger: String
    public var severity: ConflictSeverity = .info
    public var note: String
}

public enum ConflictSeverity: String, Codable, CaseIterable, Sendable {
    case info
    case warning
    case blocking
}

public enum ConflictSuggestedFix: String, Codable, CaseIterable, Sendable {
    case renameTrigger
    case addPrefix
    case scopeToApp
    case disableSnippet
    case keepTrustedLocal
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

        // Intentional choice groups (C6) share a trigger on purpose; only snippets outside the
        // group that also use its trigger are accidental duplicates.
        let groupMembersByTrigger = Dictionary(
            library.manifest.choiceGroups.map { ($0.trigger, Set($0.memberIDs)) },
            uniquingKeysWith: { first, second in first.union(second) }
        )

        let triggerConflicts = triggersByValue.compactMap { trigger, ids -> TriggerConflict? in
            let uniqueIDs = Array(Set(ids))
            guard uniqueIDs.count > 1 else { return nil }
            let groupMembers = groupMembersByTrigger[trigger] ?? []
            let outsiders = uniqueIDs.filter { !groupMembers.contains($0) }
            let insiders = uniqueIDs.filter(groupMembers.contains)
            // The group counts as one claimant of the trigger.
            guard outsiders.count + (insiders.isEmpty ? 0 : 1) > 1 else { return nil }
            // Group members are never flagged; only the snippets outside the group are, so fixes
            // (rename, scope, disable) act on them and leave the group intact.
            let flagged = outsiders.sorted { $0.uuidString < $1.uuidString }
            return TriggerConflict(
                trigger: trigger,
                snippetIDs: flagged,
                severity: .warning,
                provenanceSummary: provenanceSummary(for: flagged, in: library),
                suggestedFixes: suggestedFixes(for: flagged, in: library),
                note: insiders.isEmpty
                    ? "Multiple snippets share this trigger in overlapping scope."
                    : "A snippet outside this trigger's choice group also uses it. Add it to the group or rename its trigger."
            )
        }
        .sorted { $0.trigger < $1.trigger }

        let tagIssues = library.manifest.tags.compactMap { tag -> TagColorIssue? in
            TagColorValidator.isValid(tag.colorHex) ? nil : TagColorIssue(tagID: tag.id, colorHex: tag.colorHex)
        }

        let shortcutWarnings = library.snippets.flatMap { snippet in
            snippet.triggers.compactMap { trigger -> ShortcutWarning? in
                let lowercased = trigger.value.lowercased()
                guard commonMacShortcutTokens.contains(where: lowercased.contains) else { return nil }
                return ShortcutWarning(
                    trigger: trigger.value,
                    severity: .info,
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

    private static func provenanceSummary(for ids: [UUID], in library: JanusLibrary) -> String {
        let snippets = library.snippets.filter { ids.contains($0.id) }
        let localCount = snippets.filter { $0.packageProvenance == nil }.count
        let packages = Set(snippets.compactMap { $0.packageProvenance?.packageName })

        if packages.isEmpty {
            return "\(localCount) local snippets"
        }

        let packageSummary = packages.sorted().joined(separator: ", ")
        if localCount > 0 {
            return "\(localCount) local snippets and packages: \(packageSummary)"
        }
        return "Packages: \(packageSummary)"
    }

    private static func suggestedFixes(for ids: [UUID], in library: JanusLibrary) -> [ConflictSuggestedFix] {
        let snippets = library.snippets.filter { ids.contains($0.id) }
        var fixes: [ConflictSuggestedFix] = [.renameTrigger, .scopeToApp, .disableSnippet]

        if snippets.contains(where: { $0.packageProvenance != nil }) && snippets.contains(where: { $0.packageProvenance == nil && $0.trust == .trusted }) {
            fixes.append(.keepTrustedLocal)
        }

        return fixes
    }
}
