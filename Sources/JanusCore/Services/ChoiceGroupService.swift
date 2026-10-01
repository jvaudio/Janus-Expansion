import Foundation

/// A choice-group member in picker order.
public struct RankedChoice: Equatable, Identifiable, Sendable {
    public var id: UUID { snippet.id }
    public var snippet: Snippet
    /// 1-based position.
    public var rank: Int
    /// Trusted, not an action, and allowed in the focused app. Only eligible members are offered.
    public var isEligible: Bool
    /// The inspector line, like "Default · Mail, Outlook" or "Messages, WhatsApp".
    public var context: String
}

/// Intentional choice groups (C6): one trigger that opens a picker of several snippets.
public enum ChoiceGroupService {
    /// The trigger a snippet contributes to a group: its first non-regex effective trigger.
    public static func groupTrigger(for snippet: Snippet, defaultPrefix: String) -> String? {
        snippet.triggers
            .first { $0.kind != .regex }
            .map { CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: defaultPrefix) }
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    public static func hasTrigger(_ snippet: Snippet, _ trigger: String, defaultPrefix: String) -> Bool {
        snippet.triggers.contains {
            $0.kind != .regex && CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: defaultPrefix) == trigger
        }
    }

    public static func group(containing snippetID: UUID, in library: JanusLibrary) -> ChoiceGroup? {
        library.manifest.choiceGroups.first { $0.memberIDs.contains(snippetID) }
    }

    public static func group(forTrigger trigger: String, in library: JanusLibrary) -> ChoiceGroup? {
        library.manifest.choiceGroups.first { $0.trigger == trigger }
    }

    /// The group a matched trigger opens. An exact match on the defined trigger wins; when the
    /// trigger ignores or propagates letter case, the defined trigger and the text as typed
    /// (`MatchResult.matchedText`) are also compared without regard to case.
    public static func group(forMatched trigger: SnippetTrigger, typed: String, in library: JanusLibrary) -> ChoiceGroup? {
        guard trigger.kind != .regex else { return nil }
        let effective = CompiledSnippetMatcher.effectiveTrigger(trigger, defaultPrefix: library.manifest.settings.defaultPrefix)
        if let exact = group(forTrigger: effective, in: library) {
            return exact
        }
        guard trigger.resolvedBehavior(defaults: library.manifest.settings.insertion).caseMode != .match else { return nil }
        let candidates = [effective, typed.trimmingCharacters(in: .whitespacesAndNewlines)].filter { !$0.isEmpty }
        return library.manifest.choiceGroups.first { group in
            candidates.contains { $0.caseInsensitiveCompare(group.trigger) == .orderedSame }
        }
    }

    /// Members that still exist, in stored order.
    public static func members(of group: ChoiceGroup, in library: JanusLibrary) -> [Snippet] {
        let byID = Dictionary(library.snippets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return group.memberIDs.compactMap { byID[$0] }
    }

    public static func isEligible(_ snippet: Snippet, focusedApplication: FocusedApplication?) -> Bool {
        guard snippet.trust == .trusted, snippet.insertionMode != .action else { return false }
        let scope = AppScopeEvaluationService.evaluate(snippet: snippet, focusedApplication: focusedApplication)
        return scope.isAllowed || scope.status == .missingFocusedApplication
    }

    /// Members in picker order. With `.contextAndRecency`, eligible members are ranked by app
    /// scope and use in the focused app, then recency and overall use; ties keep stored order.
    /// With `.manualOrder`, the stored order wins. Ineligible members follow when requested.
    public static func ranked(
        _ group: ChoiceGroup,
        in library: JanusLibrary,
        focusedApplication: FocusedApplication?,
        now: Date = Date(),
        includeIneligible: Bool = false
    ) -> [RankedChoice] {
        let members = members(of: group, in: library)
        let metrics = Dictionary(library.usageMetrics.map { ($0.snippetID, $0) }, uniquingKeysWith: { first, _ in first })

        let scored = members.enumerated().map { offset, snippet -> (snippet: Snippet, offset: Int, score: Double, eligible: Bool) in
            let eligible = isEligible(snippet, focusedApplication: focusedApplication)
            guard group.ranking == .contextAndRecency else {
                return (snippet, offset, 0, eligible)
            }
            return (snippet, offset, score(snippet, metric: metrics[snippet.id], focusedApplication: focusedApplication, now: now), eligible)
        }

        let ordered = scored
            .filter { includeIneligible || $0.eligible }
            .sorted { lhs, rhs in
                if lhs.eligible != rhs.eligible { return lhs.eligible }
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.offset < rhs.offset
            }

        return ordered.enumerated().map { index, entry in
            RankedChoice(
                snippet: entry.snippet,
                rank: index + 1,
                isEligible: entry.eligible,
                context: context(
                    for: entry.snippet,
                    isDefault: index == 0 && entry.eligible,
                    isEligible: entry.eligible,
                    metric: metrics[entry.snippet.id]
                )
            )
        }
    }

    static func score(
        _ snippet: Snippet,
        metric: SnippetUsageMetric?,
        focusedApplication: FocusedApplication?,
        now: Date
    ) -> Double {
        var score = 0.0
        if let focusedApplication {
            if AppScopeEvaluationService.evaluate(snippet: snippet, focusedApplication: focusedApplication).status == .allowedByMatchingRule {
                score += 150
            }
            let key = focusedApplication.bundleIdentifier ?? focusedApplication.processName
            let appCount = metric?.appUsageSummary.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value
                ?? metric?.appUsageSummary[focusedApplication.processName]
                ?? 0
            score += Double(min(appCount * 8, 80))
        }
        if let lastUsedAt = metric?.lastUsedAt {
            let age = now.timeIntervalSince(lastUsedAt)
            if age >= 0 {
                if age < 86_400 {
                    score += 30
                } else if age < 7 * 86_400 {
                    score += 20
                } else if age < 30 * 86_400 {
                    score += 10
                }
            }
        }
        score += Double(min(metric?.expansionCount ?? 0, 20))
        return score
    }

    /// "Default · Mail, Outlook" for the first choice, then the apps a choice is scoped to or used
    /// in most ("Messages, WhatsApp"), or "All apps".
    static func context(for snippet: Snippet, isDefault: Bool, isEligible: Bool, metric: SnippetUsageMetric?) -> String {
        guard isEligible else {
            if snippet.insertionMode == .action { return "Actions aren't offered as choices" }
            if snippet.trust != .trusted { return "Not offered until trusted" }
            return "Not available in this app"
        }
        let apps = appNames(for: snippet, metric: metric)
        let where_ = apps.isEmpty ? "All apps" : apps.joined(separator: ", ")
        return isDefault ? "Default · \(where_)" : where_
    }

    /// Up to two app names: enabled scope rules first, otherwise the most-used apps.
    public static func appNames(for snippet: Snippet, metric: SnippetUsageMetric?) -> [String] {
        let scoped = snippet.appScopes
            .filter(\.isEnabled)
            .compactMap(\.bundleIdentifier)
            .map(SmartCollectionService.appName(forBundleIdentifier:))
        var names: [String] = []
        for name in scoped where !names.contains(name) {
            names.append(name)
        }
        if names.isEmpty, let metric {
            let used = metric.appUsageSummary
                .filter { $0.value > 0 }
                .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
                .map { SmartCollectionService.appName(forBundleIdentifier: $0.key) }
            for name in used where !names.contains(name) {
                names.append(name)
            }
        }
        return Array(names.prefix(2))
    }

    // MARK: Editing

    /// A new group on `snippet`'s trigger that also takes in every other snippet already sharing
    /// it. Returns nil when the snippet has no plain trigger.
    public static func makeGroup(for snippet: Snippet, in library: JanusLibrary) -> ChoiceGroup? {
        let defaultPrefix = library.manifest.settings.defaultPrefix
        guard let trigger = groupTrigger(for: snippet, defaultPrefix: defaultPrefix) else { return nil }
        var memberIDs = [snippet.id]
        for other in library.snippets where other.id != snippet.id && hasTrigger(other, trigger, defaultPrefix: defaultPrefix) {
            memberIDs.append(other.id)
        }
        return ChoiceGroup(trigger: trigger, name: snippet.title, memberIDs: memberIDs)
    }

    /// A trigger that makes a snippet answer to `groupTrigger`: the default prefix form when the
    /// trigger starts with it, otherwise an exact trigger.
    public static func trigger(matching groupTrigger: String, defaultPrefix: String) -> SnippetTrigger {
        if !defaultPrefix.isEmpty, groupTrigger.hasPrefix(defaultPrefix), groupTrigger.count > defaultPrefix.count {
            return SnippetTrigger(kind: .prefix, value: String(groupTrigger.dropFirst(defaultPrefix.count)), usesDefaultPrefix: true)
        }
        return SnippetTrigger(kind: .exact, value: groupTrigger)
    }

    /// Adds `snippetID` to the group, giving the snippet the group trigger when it lacks it, and
    /// removes it from any other group.
    public static func addMember(_ snippetID: UUID, toGroup groupID: UUID, in library: inout JanusLibrary, now: Date = Date()) {
        guard let groupIndex = library.manifest.choiceGroups.firstIndex(where: { $0.id == groupID }),
              let snippetIndex = library.snippets.firstIndex(where: { $0.id == snippetID })
        else { return }
        let defaultPrefix = library.manifest.settings.defaultPrefix
        let groupTrigger = library.manifest.choiceGroups[groupIndex].trigger

        for index in library.manifest.choiceGroups.indices where index != groupIndex {
            library.manifest.choiceGroups[index].memberIDs.removeAll { $0 == snippetID }
        }
        if !library.manifest.choiceGroups[groupIndex].memberIDs.contains(snippetID) {
            library.manifest.choiceGroups[groupIndex].memberIDs.append(snippetID)
        }
        if !hasTrigger(library.snippets[snippetIndex], groupTrigger, defaultPrefix: defaultPrefix) {
            library.snippets[snippetIndex].triggers.append(trigger(matching: groupTrigger, defaultPrefix: defaultPrefix))
            library.snippets[snippetIndex].updatedAt = now
        }
        library.manifest.choiceGroups.removeAll { $0.memberIDs.isEmpty }
    }

    /// Removes a member; the snippet keeps its trigger (Library Health then flags the duplicate).
    /// An empty group is deleted.
    public static func removeMember(_ snippetID: UUID, fromGroup groupID: UUID, in library: inout JanusLibrary) {
        guard let index = library.manifest.choiceGroups.firstIndex(where: { $0.id == groupID }) else { return }
        library.manifest.choiceGroups[index].memberIDs.removeAll { $0 == snippetID }
        if library.manifest.choiceGroups[index].memberIDs.isEmpty {
            library.manifest.choiceGroups.remove(at: index)
        }
    }

    /// Moves a member up (negative) or down (positive) in the stored order.
    public static func moveMember(_ snippetID: UUID, by offset: Int, inGroup groupID: UUID, in library: inout JanusLibrary) {
        guard let groupIndex = library.manifest.choiceGroups.firstIndex(where: { $0.id == groupID }),
              let from = library.manifest.choiceGroups[groupIndex].memberIDs.firstIndex(of: snippetID)
        else { return }
        var ids = library.manifest.choiceGroups[groupIndex].memberIDs
        let to = min(max(0, from + offset), ids.count - 1)
        guard to != from else { return }
        ids.remove(at: from)
        ids.insert(snippetID, at: to)
        library.manifest.choiceGroups[groupIndex].memberIDs = ids
    }

    /// Drops members that no longer exist, duplicate members, and empty groups.
    public static func sanitized(_ groups: [ChoiceGroup], library: JanusLibrary) -> [ChoiceGroup] {
        let existing = Set(library.snippets.map(\.id))
        var claimed = Set<UUID>()
        return groups.compactMap { group in
            var result = group
            result.memberIDs = group.memberIDs.filter { existing.contains($0) && claimed.insert($0).inserted }
            return result.memberIDs.isEmpty ? nil : result
        }
    }
}
