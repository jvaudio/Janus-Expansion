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
        struct Claim {
            var snippet: Snippet
            var value: String
            var ignoresCase: Bool
            var groupID: UUID?
        }
        var buckets: [String: [Claim]] = [:]
        for snippet in library.snippets where snippet.trust != .disabled {
            for trigger in snippet.triggers where trigger.kind != .regex {
                let value = CompiledSnippetMatcher.effectiveTrigger(trigger, defaultPrefix: library.manifest.settings.defaultPrefix)
                guard !value.isEmpty else { continue }
                let group = library.manifest.choiceGroups.first { $0.trigger == value && $0.memberIDs.contains(snippet.id) }
                buckets[value.folding(options: .caseInsensitive, locale: nil), default: []].append(Claim(
                    snippet: snippet, value: value,
                    ignoresCase: trigger.resolvedBehavior(defaults: library.manifest.settings.insertion).caseMode != .match,
                    groupID: group?.id
                ))
            }
        }
        let candidates = buckets.values.flatMap { claims -> [[Claim]] in
            if claims.contains(where: \.ignoresCase) { return [claims] }
            return Array(Dictionary(grouping: claims, by: \.value).values)
        }
        let triggerConflicts = candidates.compactMap { claims -> TriggerConflict? in
            var flagged = Set<UUID>()
            var values = Set<String>()
            if claims.allSatisfy({ $0.snippet.appScopes.isEmpty && $0.groupID == nil }) {
                let ids = Set(claims.map { $0.snippet.id })
                if ids.count > 1 {
                    flagged = ids
                    values = Set(claims.map(\.value))
                }
            } else {
            for i in claims.indices {
                for j in claims.indices where j > i {
                    let a = claims[i], b = claims[j]
                    guard a.snippet.id != b.snippet.id,
                          a.value == b.value || a.ignoresCase || b.ignoresCase,
                          AppScopeEvaluationService.mayOverlap(a.snippet, b.snippet),
                          a.groupID == nil || a.groupID != b.groupID else { continue }
                    values.insert(a.value)
                    values.insert(b.value)
                    // Preserve intentional group members when the other claimant is an outsider.
                    if a.groupID == nil || b.groupID != nil { flagged.insert(a.snippet.id) }
                    if b.groupID == nil || a.groupID != nil { flagged.insert(b.snippet.id) }
                }
            }
            }
            guard !flagged.isEmpty, let trigger = values.sorted().first else { return nil }
            let ids = flagged.sorted { $0.uuidString < $1.uuidString }
            return TriggerConflict(
                trigger: trigger, snippetIDs: ids, severity: .warning,
                provenanceSummary: provenanceSummary(for: ids, in: library),
                suggestedFixes: suggestedFixes(for: ids, in: library),
                note: claims.contains(where: { $0.groupID != nil })
                    ? "A snippet outside this choice group overlaps its trigger in allowed apps."
                    : "Triggers overlap in allowed apps and letter-case behavior."
            )
        }.sorted { $0.trigger < $1.trigger }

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
        let idSet = Set(ids)
        let snippets = library.snippets.filter { idSet.contains($0.id) }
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
        let idSet = Set(ids)
        let snippets = library.snippets.filter { idSet.contains($0.id) }
        var fixes: [ConflictSuggestedFix] = [.renameTrigger, .scopeToApp, .disableSnippet]

        if snippets.contains(where: { $0.packageProvenance != nil }) && snippets.contains(where: { $0.packageProvenance == nil && $0.trust == .trusted }) {
            fixes.append(.keepTrustedLocal)
        }

        return fixes
    }
}
