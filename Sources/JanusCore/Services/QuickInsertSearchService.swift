import Foundation

/// How a Quick Insert row matched the query; drives the Exact / Meaning / Choice badge.
public enum QuickInsertMatchKind: String, Equatable, Sendable {
    case exact
    case meaning
    case choice
}

public struct QuickInsertRow: Equatable, Identifiable, Sendable {
    public var id: UUID { snippetID }
    public var snippetID: UUID
    /// The accent "✦ …" line, like "Means: decline or move a meeting" or "Often used in Mail".
    public var reason: String?
    public var match: QuickInsertMatchKind?
    /// Untrusted or action snippets open for review instead of inserting.
    public var needsReview: Bool
    /// Meaning rows: embedding similarity, or the lemma-overlap score without embeddings.
    public var score: Double?

    public init(snippetID: UUID, reason: String? = nil, match: QuickInsertMatchKind? = nil, needsReview: Bool = false, score: Double? = nil) {
        self.snippetID = snippetID
        self.reason = reason
        self.match = match
        self.needsReview = needsReview
        self.score = score
    }
}

public struct QuickInsertSection: Equatable, Identifiable, Sendable {
    public var id: String { title }
    public var title: String
    public var rows: [QuickInsertRow]
    /// Meaning rows that can be dismissed use this query.
    public var meaningQuery: MeaningQuery?

    public init(title: String, rows: [QuickInsertRow], meaningQuery: MeaningQuery? = nil) {
        self.title = title
        self.rows = rows
        self.meaningQuery = meaningQuery
    }
}

public struct QuickInsertRequest: Sendable {
    public var query: String
    public var focusedApplication: FocusedApplication?
    /// The app named in section titles ("Recommended for Mail"); nil when unknown.
    public var appName: String?
    public var selectedText: String?
    public var clipboardText: String?
    public var now: Date
    /// Set when a typed choice-group trigger opened Quick Insert as that group's picker.
    public var choiceGroupID: UUID?
    /// Current meaning cards; empty when semantic search is off.
    public var meaningCards: [MeaningCard]
    /// The query's sentence embedding; nil while the model loads or when it is unavailable, and
    /// meaning results then come from lemma overlap.
    public var queryEmbedding: MeaningEmbedding?
    public var dismissals: SemanticDismissals

    public init(
        query: String,
        focusedApplication: FocusedApplication? = nil,
        appName: String? = nil,
        selectedText: String? = nil,
        clipboardText: String? = nil,
        now: Date = Date(),
        choiceGroupID: UUID? = nil,
        meaningCards: [MeaningCard] = [],
        queryEmbedding: MeaningEmbedding? = nil,
        dismissals: SemanticDismissals = SemanticDismissals()
    ) {
        self.query = query
        self.focusedApplication = focusedApplication
        self.appName = appName
        self.selectedText = selectedText
        self.clipboardText = clipboardText
        self.now = now
        self.choiceGroupID = choiceGroupID
        self.meaningCards = meaningCards
        self.queryEmbedding = queryEmbedding
        self.dismissals = dismissals
    }
}

/// Builds Quick Insert's sections (A1, C6). Trust and scope filters apply before any ranking:
/// blocked, disabled, and scope-blocked snippets never take a slot.
public enum QuickInsertSearchService {
    public static let naturalLanguageExample = "politely decline a meeting"
    public static let emptyStateTitle = "No matches — try describing what you want to say"

    public static func sections(for request: QuickInsertRequest, library: JanusLibrary) -> [QuickInsertSection] {
        let offered = library.snippets.filter { isOffered($0, focusedApplication: request.focusedApplication) }
        let offeredIDs = Set(offered.map(\.id))
        let byID = Dictionary(offered.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        if let groupID = request.choiceGroupID,
           let group = library.manifest.choiceGroups.first(where: { $0.id == groupID }) {
            return [choiceSection(group, request: request, library: library) ?? QuickInsertSection(title: emptyStateTitle, rows: [])]
        }

        let query = request.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return browseSections(request: request, library: library, offered: offered, byID: byID)
        }

        var sections: [QuickInsertSection] = []
        var shown = Set<UUID>()

        if let group = matchingGroup(for: query, library: library),
           let section = choiceSection(group, request: request, library: library) {
            sections.append(section)
            shown.formUnion(section.rows.map(\.snippetID))
        }

        let exact = SnippetSearchService.exactMatches(library: library, query: query)
            .filter { offeredIDs.contains($0.id) && !shown.contains($0.id) }
            .prefix(20)
        if !exact.isEmpty {
            sections.append(QuickInsertSection(
                title: "Exact matches",
                rows: exact.map { QuickInsertRow(snippetID: $0.id, match: .exact, needsReview: needsReview($0)) }
            ))
            shown.formUnion(exact.map(\.id))
        }

        if !request.meaningCards.isEmpty {
            let meaningQuery = MeaningSearch.prepare(query)
            let candidates = request.meaningCards.filter { card in
                guard let snippet = byID[card.snippetID] else { return false }
                return snippet.trust == .trusted
                    && !shown.contains(card.snippetID)
                    && !request.dismissals.isDismissed(card.snippetID, for: meaningQuery)
            }
            let hits = meaningHits(meaningQuery, embedding: request.queryEmbedding, candidates: candidates, limit: 6)
            if !hits.isEmpty {
                sections.append(QuickInsertSection(
                    title: "Related by meaning",
                    rows: hits.map { QuickInsertRow(snippetID: $0.snippetID, reason: $0.reason, match: .meaning, score: $0.score) },
                    meaningQuery: meaningQuery
                ))
            }
        }

        if sections.isEmpty {
            sections.append(QuickInsertSection(title: emptyStateTitle, rows: []))
        }
        return sections
    }

    /// Embedding similarity for cards embedded by the query's model. Cards still waiting for an
    /// embedding (just added or edited) fall back to lemma overlap, after the embedding hits.
    static func meaningHits(_ query: MeaningQuery, embedding: MeaningEmbedding?, candidates: [MeaningCard], limit: Int) -> [MeaningHit] {
        guard let embedding,
              query.text.trimmingCharacters(in: .whitespacesAndNewlines).count >= MeaningEmbeddingSearch.minimumQueryLength
        else {
            return MeaningSearch.search(query, cards: candidates, limit: limit)
        }
        let embedded = candidates.filter { $0.embedding?.model == embedding.model }
        let pending = candidates.filter { $0.embedding?.model != embedding.model }
        var hits = MeaningEmbeddingSearch.search(embedding, cards: embedded, limit: limit)
        if hits.count < limit, !pending.isEmpty {
            hits += MeaningSearch.search(query, cards: pending, limit: limit - hits.count)
        }
        return hits
    }

    /// Blocked and disabled snippets, and snippets a matching app-scope rule turns off, are not
    /// offered. Review-required snippets and actions are offered but open for review.
    public static func isOffered(_ snippet: Snippet, focusedApplication: FocusedApplication?) -> Bool {
        guard snippet.trust != .untrusted, snippet.trust != .disabled else { return false }
        let scope = AppScopeEvaluationService.evaluate(snippet: snippet, focusedApplication: focusedApplication)
        return scope.isAllowed || scope.status == .missingFocusedApplication
    }

    public static func needsReview(_ snippet: Snippet) -> Bool {
        snippet.trust != .trusted || snippet.insertionMode == .action
    }

    /// The group whose trigger the query names: an exact trigger match first ("sig" or ":sig"),
    /// then a trigger that starts with the query, then a query word equal to the bare trigger.
    public static func matchingGroup(for query: String, library: JanusLibrary) -> ChoiceGroup? {
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return nil }
        let defaultPrefix = library.manifest.settings.defaultPrefix.lowercased()
        let candidates = library.manifest.choiceGroups.map { group -> (group: ChoiceGroup, trigger: String, bare: String) in
            let trigger = group.trigger.lowercased()
            let bare = !defaultPrefix.isEmpty && trigger.hasPrefix(defaultPrefix) ? String(trigger.dropFirst(defaultPrefix.count)) : trigger
            return (group, trigger, bare)
        }
        if let exact = candidates.first(where: { $0.trigger == normalized || $0.bare == normalized }) {
            return exact.group
        }
        if normalized.count >= 2,
           let prefix = candidates.first(where: { $0.trigger.hasPrefix(normalized) || $0.bare.hasPrefix(normalized) }) {
            return prefix.group
        }
        let words = Set(normalized.split(whereSeparator: { $0.isWhitespace }).map(String.init))
        return candidates.first { $0.bare.count >= 2 && words.contains($0.bare) }?.group
    }

    /// "Try" chips: the natural-language example, then the bare triggers the user expands most,
    /// then choice-group triggers.
    /// Without semantic search the natural-language example would find nothing, so it is left out.
    public static func suggestedQueries(library: JanusLibrary, limit: Int = 3) -> [String] {
        let defaultPrefix = library.manifest.settings.defaultPrefix
        var result = library.manifest.settings.onDeviceAI.semanticSearchEnabled ? [naturalLanguageExample] : []
        func add(_ trigger: String) {
            var bare = trigger
            if !defaultPrefix.isEmpty, bare.hasPrefix(defaultPrefix) {
                bare = String(bare.dropFirst(defaultPrefix.count))
            }
            bare = bare.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard bare.count >= 2, bare.count <= 14, !result.contains(bare), result.count < limit else { return }
            result.append(bare)
        }

        let byID = Dictionary(library.snippets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let mostUsed = library.usageMetrics
            .filter { $0.expansionCount > 0 }
            .sorted { $0.expansionCount == $1.expansionCount ? $0.snippetID.uuidString < $1.snippetID.uuidString : $0.expansionCount > $1.expansionCount }
        for metric in mostUsed {
            guard let snippet = byID[metric.snippetID], snippet.trust == .trusted,
                  let trigger = ChoiceGroupService.groupTrigger(for: snippet, defaultPrefix: defaultPrefix)
            else { continue }
            add(trigger)
        }
        for group in library.manifest.choiceGroups {
            add(group.trigger)
        }
        return result
    }

    // MARK: Sections

    private static func browseSections(
        request: QuickInsertRequest,
        library: JanusLibrary,
        offered: [Snippet],
        byID: [UUID: Snippet]
    ) -> [QuickInsertSection] {
        var sections: [QuickInsertSection] = []
        var shown = Set<UUID>()

        let context = RecommendationContext(
            focusedApplication: request.focusedApplication,
            clipboardText: request.clipboardText,
            selectedText: request.selectedText,
            currentDate: request.now
        )
        let recommended = SnippetRecommendationService.recommendations(library: library, context: context, limit: 12)
            .compactMap { recommendation -> QuickInsertRow? in
                guard byID[recommendation.snippetID] != nil,
                      let reason = displayReason(recommendation.reasons, appName: request.appName)
                else { return nil }
                return QuickInsertRow(snippetID: recommendation.snippetID, reason: reason)
            }
            .prefix(3)
        if !recommended.isEmpty {
            let title = request.appName.map { "Recommended for \($0)" } ?? "Recommended"
            sections.append(QuickInsertSection(title: title, rows: Array(recommended)))
            shown.formUnion(recommended.map(\.snippetID))
        }

        let recent = library.usageMetrics
            .filter { $0.lastUsedAt != nil }
            .sorted { ($0.lastUsedAt ?? .distantPast) > ($1.lastUsedAt ?? .distantPast) }
            .compactMap { byID[$0.snippetID] }
            .filter { !shown.contains($0.id) }
            .prefix(4)
        if !recent.isEmpty {
            sections.append(QuickInsertSection(
                title: "Recent",
                rows: recent.map { QuickInsertRow(snippetID: $0.id, needsReview: needsReview($0)) }
            ))
            shown.formUnion(recent.map(\.id))
        }

        let offeredIDs = Set(offered.map(\.id))
        let all = SnippetSearchService.search(library: library, query: "")
            .filter { offeredIDs.contains($0.id) && !shown.contains($0.id) }
            .prefix(50)
        if !all.isEmpty {
            sections.append(QuickInsertSection(
                title: "All Snippets",
                rows: all.map { QuickInsertRow(snippetID: $0.id, needsReview: needsReview($0)) }
            ))
        }
        return sections
    }

    private static func choiceSection(_ group: ChoiceGroup, request: QuickInsertRequest, library: JanusLibrary) -> QuickInsertSection? {
        let ranked = ChoiceGroupService.ranked(group, in: library, focusedApplication: request.focusedApplication, now: request.now)
        guard ranked.count >= 2 || (request.choiceGroupID == group.id && !ranked.isEmpty) else { return nil }
        let title = request.appName.map { "Choice group · \(group.trigger) — ranked for \($0)" }
            ?? "Choice group · \(group.trigger)"
        let rows = ranked.map { choice in
            let reason: String
            if choice.rank == 1 {
                reason = request.appName.map { "Default in \($0)" } ?? "Default"
            } else {
                reason = choice.context
            }
            return QuickInsertRow(snippetID: choice.snippet.id, reason: reason, match: .choice)
        }
        return QuickInsertSection(title: title, rows: rows)
    }

    /// Recommendation reasons as Quick Insert shows them. Nil when the only reason is that the
    /// snippet is trusted, which is not a recommendation.
    static func displayReason(_ reasons: [String], appName: String?) -> String? {
        for reason in reasons {
            if reason.hasPrefix("Used often in ") {
                return "Often used in " + reason.dropFirst("Used often in ".count)
            }
        }
        if reasons.contains("Scoped to this app") {
            return appName.map { "Made for \($0)" } ?? "Scoped to this app"
        }
        if reasons.contains("Matches selected text") {
            return "Matches your selection"
        }
        if reasons.contains("Matches clipboard context") {
            return "Matches your clipboard"
        }
        if reasons.contains("Used recently") {
            return "Used recently"
        }
        return nil
    }
}
