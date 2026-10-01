import Foundation

public enum SnippetSearchService {
    public static func search(library: JanusLibrary, query: String) -> [Snippet] {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let index = SearchIndex(library: library)

        let scoredSnippets = library.snippets.compactMap { snippet -> ScoredSnippet? in
            let matchScore = matchScore(
                snippet: snippet,
                query: normalizedQuery,
                index: index,
                defaultPrefix: library.manifest.settings.defaultPrefix
            )

            guard normalizedQuery.isEmpty || matchScore > 0 else { return nil }
            return ScoredSnippet(snippet: snippet, score: safetyScore(for: snippet) + matchScore)
        }

        return scoredSnippets.sorted { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            if lhs.snippet.trust != rhs.snippet.trust {
                return lhs.snippet.trust == .trusted
            }
            if lhs.snippet.insertionMode != rhs.snippet.insertionMode {
                return lhs.snippet.insertionMode != .action
            }
            return lhs.snippet.updatedAt > rhs.snippet.updatedAt
        }
        .map(\.snippet)
    }

    /// Quick Insert's "Exact matches": snippets whose title, trigger, tag, folder, package, or
    /// channel name contains `query`, best first. Bodies are left to meaning search.
    public static func exactMatches(library: JanusLibrary, query: String) -> [Snippet] {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedQuery.isEmpty else { return [] }
        let index = SearchIndex(library: library)
        let defaultPrefix = library.manifest.settings.defaultPrefix

        let scored = library.snippets.compactMap { snippet -> ScoredSnippet? in
            var score = fieldScore(snippet.title, query: normalizedQuery, exact: 80, prefix: 60, contains: 40)
            for trigger in snippet.triggers {
                let effectiveTrigger = CompiledSnippetMatcher.effectiveTrigger(trigger, defaultPrefix: defaultPrefix)
                score += fieldScore(effectiveTrigger, query: normalizedQuery, exact: 75, prefix: 55, contains: 35)
                score += fieldScore(trigger.value, query: normalizedQuery, exact: 70, prefix: 50, contains: 30)
            }
            if let folderID = snippet.folderID, let folder = index.foldersByID[folderID] {
                score += fieldScore(folder.name, query: normalizedQuery, exact: 45, prefix: 32, contains: 20)
            }
            for tagID in snippet.tagIDs {
                if let tag = index.tagsByID[tagID] {
                    score += fieldScore(tag.name, query: normalizedQuery, exact: 45, prefix: 32, contains: 20)
                }
            }
            if let provenance = snippet.packageProvenance {
                score += fieldScore(provenance.packageName, query: normalizedQuery, exact: 44, prefix: 32, contains: 18)
            }
            if let channelID = snippet.channelID ?? snippet.packageProvenance?.channelID,
               let channel = index.channelsByID[channelID] {
                score += fieldScore(channel.name, query: normalizedQuery, exact: 34, prefix: 24, contains: 14)
            }
            guard score > 0 else { return nil }
            return ScoredSnippet(snippet: snippet, score: safetyScore(for: snippet) + score)
        }

        return scored.sorted { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.snippet.updatedAt > rhs.snippet.updatedAt
        }
        .map(\.snippet)
    }

    private static func safetyScore(for snippet: Snippet) -> Int {
        var score = snippet.trust == .trusted ? 4 : 0
        if snippet.insertionMode != .action {
            score += 2
        }
        return score
    }

    private static func matchScore(
        snippet: Snippet,
        query: String,
        index: SearchIndex,
        defaultPrefix: String
    ) -> Int {
        guard !query.isEmpty else { return 0 }

        var score = 0
        score += fieldScore(snippet.title, query: query, exact: 80, prefix: 60, contains: 40)
        for trigger in snippet.triggers {
            let effectiveTrigger = CompiledSnippetMatcher.effectiveTrigger(trigger, defaultPrefix: defaultPrefix)
            score += fieldScore(effectiveTrigger, query: query, exact: 75, prefix: 55, contains: 35)
            score += fieldScore(trigger.value, query: query, exact: 70, prefix: 50, contains: 30)
        }

        score += fieldScore(snippet.markdown, query: query, exact: 45, prefix: 30, contains: 14)
        score += fieldScore(snippet.insertionMode.rawValue, query: query, exact: 28, prefix: 20, contains: 10)
        score += fieldScore(snippet.trust.rawValue, query: query, exact: 28, prefix: 20, contains: 10)

        if let folderID = snippet.folderID, let folder = index.foldersByID[folderID] {
            score += fieldScore(folder.name, query: query, exact: 45, prefix: 32, contains: 20)
        }

        for tagID in snippet.tagIDs {
            if let tag = index.tagsByID[tagID] {
                score += fieldScore(tag.name, query: query, exact: 45, prefix: 32, contains: 20)
            }
        }

        if let provenance = snippet.packageProvenance {
            score += fieldScore(provenance.packageName, query: query, exact: 44, prefix: 32, contains: 18)
            score += fieldScore(provenance.sourcePath ?? "", query: query, exact: 38, prefix: 28, contains: 18)

            if let packageID = provenance.packageID, let package = index.packagesByID[packageID] {
                score += packageScore(package, query: query)
            } else if let package = index.packagesByName[provenance.packageName.lowercased()] {
                score += packageScore(package, query: query)
            }
        }

        if let channelID = snippet.channelID ?? snippet.packageProvenance?.channelID,
           let channel = index.channelsByID[channelID] {
            score += fieldScore(channel.name, query: query, exact: 34, prefix: 24, contains: 14)
            score += fieldScore(channel.provenanceNote ?? "", query: query, exact: 22, prefix: 16, contains: 9)
            if let source = channel.source {
                score += fieldScore(sourceLabel(source), query: query, exact: 26, prefix: 18, contains: 11)
            }
        }

        return score
    }

    private static func packageScore(_ package: PackageRecord, query: String) -> Int {
        var score = 0
        score += fieldScore(package.name, query: query, exact: 40, prefix: 28, contains: 16)
        score += fieldScore(package.title, query: query, exact: 42, prefix: 30, contains: 18)
        score += fieldScore(package.packageDescription, query: query, exact: 28, prefix: 18, contains: 10)
        score += fieldScore(package.author ?? "", query: query, exact: 24, prefix: 16, contains: 10)
        score += fieldScore(package.homepage ?? "", query: query, exact: 24, prefix: 16, contains: 10)
        score += fieldScore(sourceLabel(package.source), query: query, exact: 34, prefix: 24, contains: 16)
        for tag in package.tags {
            score += fieldScore(tag, query: query, exact: 30, prefix: 22, contains: 12)
        }
        return score
    }

    private static func fieldScore(
        _ value: String,
        query: String,
        exact: Int,
        prefix: Int,
        contains: Int
    ) -> Int {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return 0 }
        if normalized == query { return exact }
        if normalized.hasPrefix(query) { return prefix }
        if normalized.contains(query) { return contains }
        return 0
    }

    private static func sourceLabel(_ source: PackageSource) -> String {
        switch source {
        case .espansoHub(let name):
            return "Espanso Hub \(name)"
        case .git(let url):
            return "Git \(url)"
        case .local(let path):
            return "Local \(path)"
        }
    }
}

private struct ScoredSnippet {
    var snippet: Snippet
    var score: Int
}

private struct SearchIndex {
    var foldersByID: [UUID: SnippetFolder]
    var tagsByID: [UUID: SnippetTag]
    var packagesByID: [UUID: PackageRecord]
    var packagesByName: [String: PackageRecord]
    var channelsByID: [UUID: LibraryChannel]

    init(library: JanusLibrary) {
        self.foldersByID = Dictionary(library.manifest.folders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.tagsByID = Dictionary(library.manifest.tags.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.packagesByID = Dictionary(library.manifest.packages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.packagesByName = Dictionary(
            library.manifest.packages.map { ($0.name.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        self.channelsByID = Dictionary(library.manifest.channels.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}
