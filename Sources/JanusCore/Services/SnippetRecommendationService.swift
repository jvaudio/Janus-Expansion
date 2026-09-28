import Foundation

public struct RecommendationContext: Equatable, Sendable {
    public var focusedApplication: FocusedApplication?
    public var query: String
    public var clipboardText: String?
    public var selectedText: String?
    public var currentDate: Date

    public init(focusedApplication: FocusedApplication? = nil, query: String = "",
                clipboardText: String? = nil, selectedText: String? = nil,
                currentDate: Date = Date()) {
        self.focusedApplication = focusedApplication
        self.query = query
        self.clipboardText = clipboardText
        self.selectedText = selectedText
        self.currentDate = currentDate
    }
}

public struct SnippetRecommendation: Identifiable, Equatable, Sendable {
    public var id: UUID { snippetID }
    public var snippetID: UUID
    public var score: Int
    public var reasons: [String]

    public init(snippetID: UUID, score: Int, reasons: [String]) {
        self.snippetID = snippetID
        self.score = score
        self.reasons = reasons
    }
}

public enum SnippetRecommendationService {
    public static func recommendations(library: JanusLibrary, context: RecommendationContext,
                                       limit: Int = 8) -> [SnippetRecommendation] {
        guard library.manifest.settings.contextualRecommendationsEnabled else { return [] }
        let metrics = Dictionary(library.usageMetrics.map { ($0.snippetID, $0) }, uniquingKeysWith: { first, _ in first })
        let queryWords = words(in: context.query)
        let clipboardWords = library.manifest.settings.clipboardRecommendationsEnabled
            ? words(in: context.clipboardText ?? "")
            : []
        let selectedWords = words(in: context.selectedText ?? "")
        let contextWords = clipboardWords.union(selectedWords)

        return library.snippets.compactMap { snippet in
            guard snippet.trust == .trusted, snippet.insertionMode != .action else { return nil }
            let scope = AppScopeEvaluationService.evaluate(snippet: snippet, focusedApplication: context.focusedApplication)
            guard scope.isAllowed else { return nil }
            var score = 10
            var reasons: [String] = []
            let searchable = searchableText(snippet: snippet, library: library)

            if !queryWords.isEmpty {
                let overlap = queryWords.filter { searchable.contains($0) }.count
                guard overlap > 0 else { return nil }
                score += overlap * 80
                reasons.append("Matches your search")
            }
            if !contextWords.isEmpty {
                let overlap = contextWords.filter { $0.count >= 3 && searchable.contains($0) }.prefix(4).count
                if overlap > 0 {
                    score += overlap * 12
                    if selectedWords.contains(where: { $0.count >= 3 && searchable.contains($0) }) {
                        reasons.append("Matches selected text")
                    }
                    if clipboardWords.contains(where: { $0.count >= 3 && searchable.contains($0) }) {
                        reasons.append("Matches clipboard context")
                    }
                }
            }
            if scope.status == .allowedByMatchingRule {
                score += 45
                reasons.append("Scoped to this app")
            }
            if let metric = metrics[snippet.id] {
                score += min(metric.expansionCount, 30)
                if let app = context.focusedApplication {
                    let appCount = metric.appUsageSummary[app.bundleIdentifier ?? app.processName] ?? 0
                    if appCount > 0 {
                        score += min(appCount * 3, 45)
                        reasons.append("Used often in \(app.processName)")
                    }
                }
                if let last = metric.lastUsedAt {
                    let age = context.currentDate.timeIntervalSince(last)
                    if age >= 0, age < 7 * 86_400 {
                        score += 20
                        reasons.append("Used recently")
                    }
                }
            }
            if reasons.isEmpty { reasons.append("Trusted snippet") }
            return SnippetRecommendation(snippetID: snippet.id, score: score, reasons: reasons)
        }
        .sorted { lhs, rhs in lhs.score == rhs.score ? lhs.snippetID.uuidString < rhs.snippetID.uuidString : lhs.score > rhs.score }
        .prefix(max(0, limit)).map { $0 }
    }

    private static func searchableText(snippet: Snippet, library: JanusLibrary) -> String {
        var values = [snippet.title, snippet.markdown]
        values += snippet.triggers.map(\.value)
        values += library.manifest.tags.filter { snippet.tagIDs.contains($0.id) }.map(\.name)
        if let folderID = snippet.folderID,
           let folder = library.manifest.folders.first(where: { $0.id == folderID }) { values.append(folder.name) }
        return values.joined(separator: " ").lowercased()
    }

    private static func words(in text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 2 })
    }
}
