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

        let triggerConflicts = triggersByValue.compactMap { trigger, ids -> TriggerConflict? in
            let uniqueIDs = Array(Set(ids))
            guard uniqueIDs.count > 1 else { return nil }
                return TriggerConflict(
                    trigger: trigger,
                    snippetIDs: uniqueIDs.sorted { $0.uuidString < $1.uuidString },
                    severity: .warning,
                    provenanceSummary: provenanceSummary(for: uniqueIDs, in: library),
                    suggestedFixes: suggestedFixes(for: uniqueIDs, in: library),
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
