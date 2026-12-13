import Foundation

/// Evaluates smart collections (saved filters over tag, folder, app, channel, trust, review
/// status, and usage) and describes their rules in plain language.
public enum SmartCollectionService {
    /// Only prefixed rules contribute additional entries to the expansion matcher.
    public static func matcherDependsOnUsageOrReview(in collections: [SmartCollection],
                                                      usageChanged: Bool, reviewChanged: Bool) -> Bool {
        guard usageChanged || reviewChanged else { return false }
        return hasPrefixedCondition(in: collections) { condition in
            switch condition {
            case .app, .usedAtLeast, .unusedForDays: usageChanged
            case .reviewPending: reviewChanged
            default: false
            }
        }
    }

    public static func matcherDependsOnTime(in collections: [SmartCollection]) -> Bool {
        hasPrefixedCondition(in: collections) {
            if case .unusedForDays = $0 { return true }
            return false
        }
    }

    private static func hasPrefixedCondition(in collections: [SmartCollection],
                                             matching predicate: (SmartCollectionCondition) -> Bool) -> Bool {
        collections.contains { collection in
            guard let prefix = collection.prefix, !prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            return collection.rule.conditions.contains(where: predicate)
        }
    }

    public static func snippets(
        in collection: SmartCollection,
        library: JanusLibrary,
        now: Date = Date()
    ) -> [Snippet] {
        let context = EvaluationContext(library: library, now: now)
        return library.snippets.filter { matches($0, rule: collection.rule, context: context) }
    }

    public static func matches(
        _ snippet: Snippet,
        rule: SmartCollectionRule,
        library: JanusLibrary,
        now: Date = Date()
    ) -> Bool {
        matches(snippet, rule: rule, context: EvaluationContext(library: library, now: now))
    }

    /// The rule as the sidebar shows it, for example "Folder Work · used in Mail" or
    /// "Trust is Review or has an action".
    public static func summary(
        for rule: SmartCollectionRule,
        library: JanusLibrary,
        now: Date = Date()
    ) -> String {
        let parts = mergedTrustConditions(rule.conditions).map { describe($0, library: library, now: now) }
        guard !parts.isEmpty else { return "All snippets" }
        return parts.joined(separator: rule.matchesAll ? " · " : " or ")
    }

    /// A readable app name for a bundle identifier, for rule summaries.
    public static func appName(forBundleIdentifier bundleIdentifier: String) -> String {
        if let known = knownAppNames[bundleIdentifier.lowercased()] {
            return known
        }
        let last = bundleIdentifier.split(separator: ".").last.map(String.init) ?? bundleIdentifier
        guard let first = last.first else { return bundleIdentifier }
        return first.uppercased() + last.dropFirst()
    }

    // MARK: Evaluation

    private struct EvaluationContext {
        var library: JanusLibrary
        var now: Date
        var metrics: [UUID: SnippetUsageMetric]
        var pendingReviewSnippetIDs: Set<UUID>

        init(library: JanusLibrary, now: Date) {
            self.library = library
            self.now = now
            metrics = Dictionary(library.usageMetrics.map { ($0.snippetID, $0) }, uniquingKeysWith: { first, _ in first })
            pendingReviewSnippetIDs = Set(
                library.manifest.reviewRecords
                    .filter { $0.status == .pending }
                    .compactMap(\.snippetID)
            )
        }
    }

    private static func matches(_ snippet: Snippet, rule: SmartCollectionRule, context: EvaluationContext) -> Bool {
        guard !rule.conditions.isEmpty else { return true }
        let results = rule.conditions.lazy.map { holds($0, for: snippet, context: context) }
        return rule.matchesAll ? results.allSatisfy { $0 } : results.contains(true)
    }

    private static func holds(_ condition: SmartCollectionCondition, for snippet: Snippet, context: EvaluationContext) -> Bool {
        switch condition {
        case let .tag(tagID):
            return snippet.tagIDs.contains(tagID)
        case let .folder(folderID):
            return snippet.folderID == folderID
        case let .app(bundleIdentifier):
            let scoped = snippet.appScopes.contains {
                $0.isEnabled && $0.bundleIdentifier?.caseInsensitiveCompare(bundleIdentifier) == .orderedSame
            }
            let used = (context.metrics[snippet.id]?.appUsageSummary.keys ?? [:].keys).contains {
                $0.caseInsensitiveCompare(bundleIdentifier) == .orderedSame
            }
            return scoped || used
        case let .channel(channelID):
            return LibraryChannelService.channelID(for: snippet) == channelID
        case let .trust(states):
            return states.contains(snippet.trust)
        case .hasAction:
            return snippet.insertionMode == .action || snippet.action != nil
        case .reviewPending:
            return context.pendingReviewSnippetIDs.contains(snippet.id)
        case let .unusedForDays(days):
            guard let lastUsedAt = context.metrics[snippet.id]?.lastUsedAt else { return true }
            return context.now.timeIntervalSince(lastUsedAt) >= Double(days) * 86_400
        case let .usedAtLeast(count):
            return (context.metrics[snippet.id]?.expansionCount ?? 0) >= count
        }
    }

    // MARK: Descriptions

    /// Adjacent trust conditions read better as one ("Trust is Review or Blocked").
    private static func mergedTrustConditions(_ conditions: [SmartCollectionCondition]) -> [SmartCollectionCondition] {
        var result: [SmartCollectionCondition] = []
        for condition in conditions {
            if case let .trust(states) = condition, case let .trust(previous)? = result.last {
                result[result.count - 1] = .trust(previous + states.filter { !previous.contains($0) })
            } else {
                result.append(condition)
            }
        }
        return result
    }

    private static func describe(_ condition: SmartCollectionCondition, library: JanusLibrary, now: Date) -> String {
        switch condition {
        case let .tag(tagID):
            return "Tag \(library.manifest.tags.first { $0.id == tagID }?.name ?? "missing")"
        case let .folder(folderID):
            return "Folder \(library.manifest.folders.first { $0.id == folderID }?.name ?? "missing")"
        case let .app(bundleIdentifier):
            return "used in \(appName(forBundleIdentifier: bundleIdentifier))"
        case let .channel(channelID):
            return "Channel \(library.manifest.channels.first { $0.id == channelID }?.name ?? "missing")"
        case let .trust(states):
            let labels = states.map(trustLabel)
            return "Trust is " + labels.joined(separator: " or ")
        case .hasAction:
            return "has an action"
        case .reviewPending:
            return "review pending"
        case let .unusedForDays(days):
            let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "MMMM"
            return "No expansions since \(formatter.string(from: cutoff))"
        case let .usedAtLeast(count):
            return "Used \(count)+ times"
        }
    }

    private static func trustLabel(_ trust: TrustState) -> String {
        switch trust {
        case .trusted: "Trusted"
        case .untrusted: "Blocked"
        case .packageReviewRequired: "Review"
        case .disabled: "Off"
        }
    }

    private static let knownAppNames: [String: String] = [
        "com.apple.mail": "Mail",
        "com.apple.messages": "Messages",
        "com.apple.mobilesms": "Messages",
        "com.apple.safari": "Safari",
        "com.apple.notes": "Notes",
        "com.apple.terminal": "Terminal",
        "com.apple.dt.xcode": "Xcode",
        "com.microsoft.outlook": "Outlook",
        "com.microsoft.vscode": "VS Code",
        "com.tinyspeck.slackmacgap": "Slack",
        "com.google.chrome": "Chrome",
        "com.1password.1password": "1Password",
        "net.whatsapp.whatsapp": "WhatsApp",
        "md.obsidian": "Obsidian"
    ]
}
