import Foundation

/// An app Janus can import snippets from.
public enum MigrationSource: String, CaseIterable, Codable, Identifiable, Sendable {
    case espanso
    case textExpander
    case typinator
    case aText
    case alfred
    case raycast
    case csv

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .espanso: "Espanso"
        case .textExpander: "TextExpander"
        case .typinator: "Typinator"
        case .aText: "aText"
        case .alfred: "Alfred"
        case .raycast: "Raycast"
        case .csv: "CSV"
        }
    }

    /// The initials on the source tile.
    public var initial: String {
        switch self {
        case .espanso: "E"
        case .textExpander: "TE"
        case .typinator: "Ty"
        case .aText: "a"
        case .alfred: "Al"
        case .raycast: "R"
        case .csv: "CSV"
        }
    }

    public var tileHex: String {
        switch self {
        case .espanso: "#6E56CF"
        case .textExpander: "#E8542F"
        case .typinator: "#2F7DE1"
        case .aText: "#34A853"
        case .alfred: "#5B3E96"
        case .raycast: "#FF6363"
        case .csv: "#8E8E93"
        }
    }

    /// File extensions offered in the open panel.
    public var fileExtensions: [String] {
        switch self {
        case .espanso: ["yml", "yaml"]
        case .textExpander: ["textexpander", "plist", "csv", "txt"]
        case .typinator: ["csv", "tsv", "txt", "tyset", "plist"]
        case .aText: ["csv", "tsv", "txt", "plist"]
        case .alfred: ["alfredsnippets", "zip", "json"]
        case .raycast: ["json"]
        case .csv: ["csv", "tsv", "txt"]
        }
    }

    /// A typical export path, shown as the input's placeholder.
    public var examplePath: String {
        switch self {
        case .espanso: "~/Library/Application Support/espanso/match/base.yml"
        case .textExpander: "~/Downloads/Work Snippets.textexpander"
        case .typinator: "~/Downloads/Typinator Sets.csv"
        case .aText: "~/Documents/aText Backup.csv"
        case .alfred: "~/Downloads/Alfred.alfredsnippets"
        case .raycast: "~/Downloads/raycast-snippets.json"
        case .csv: "~/Downloads/snippets.csv"
        }
    }
}

/// How a snippet or construct carries over.
public enum MigrationStatus: Int, CaseIterable, Codable, Comparable, Sendable {
    /// Arrives as-is.
    case supported
    /// Rewritten into Janus template syntax.
    case converted
    /// Arrives review-required (or disabled, for scripts).
    case needsReview
    /// Has no Janus equivalent; left out unless you accept a suggested conversion.
    case unsupported

    public var label: String {
        switch self {
        case .supported: "Supported"
        case .converted: "Converted"
        case .needsReview: "Needs review"
        case .unsupported: "Unsupported"
        }
    }

    public static func < (lhs: MigrationStatus, rhs: MigrationStatus) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// One kind of source construct found in the export, and what Janus makes of it.
public struct MigrationConstruct: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// A sample as written in the source, for example `%filltext:name=Name%`.
    public var source: String
    /// The Janus equivalent, for example "Text field {{name}}".
    public var equivalent: String
    public var status: MigrationStatus
    public var itemIDs: [UUID]

    public init(id: String, source: String, equivalent: String, status: MigrationStatus, itemIDs: [UUID] = []) {
        self.id = id
        self.source = source
        self.equivalent = equivalent
        self.status = status
        self.itemIDs = itemIDs
    }
}

/// One snippet from the export, converted and ready to review.
public struct MigrationItem: Codable, Equatable, Identifiable, Sendable {
    public var snippet: Snippet
    public var status: MigrationStatus
    public var groupName: String?
    public var tagNames: [String]
    public var constructIDs: [String]
    /// The source text before conversion.
    public var originalText: String
    /// Source fragments with no Janus equivalent, like `%key:tab%`.
    public var unsupportedFragments: [String]
    /// Why the item needs review, shown in its review record.
    public var reviewReason: String?

    public var id: UUID { snippet.id }

    public init(
        snippet: Snippet,
        status: MigrationStatus,
        groupName: String? = nil,
        tagNames: [String] = [],
        constructIDs: [String] = [],
        originalText: String = "",
        unsupportedFragments: [String] = [],
        reviewReason: String? = nil
    ) {
        self.snippet = snippet
        self.status = status
        self.groupName = groupName
        self.tagNames = tagNames
        self.constructIDs = constructIDs
        self.originalText = originalText
        self.unsupportedFragments = unsupportedFragments
        self.reviewReason = reviewReason
    }
}

/// The compatibility report for one export file. Nothing in it has touched the library.
public struct MigrationReport: Codable, Equatable, Sendable {
    public var source: MigrationSource
    public var fileName: String
    public var items: [MigrationItem]
    public var constructs: [MigrationConstruct]
    public var groupCount: Int
    public var warnings: [String]

    public init(
        source: MigrationSource,
        fileName: String,
        items: [MigrationItem],
        constructs: [MigrationConstruct],
        groupCount: Int,
        warnings: [String] = []
    ) {
        self.source = source
        self.fileName = fileName
        self.items = items
        self.constructs = constructs
        self.groupCount = groupCount
        self.warnings = warnings
    }

    public func count(_ status: MigrationStatus) -> Int {
        items.filter { $0.status == status }.count
    }

    /// For example "TextExpander export · 141 snippets in 6 groups".
    public var summary: String {
        let snippets = items.count == 1 ? "1 snippet" : "\(items.count) snippets"
        let groups = groupCount == 1 ? "1 group" : "\(groupCount) groups"
        return "\(source.label) export · \(snippets) in \(groups)"
    }
}

/// A converted fragment of text, and the constructs found in it.
struct MigrationConversion {
    var template: String
    var hits: [MigrationConstruct]
    var unsupportedFragments: [String]
    var reviewReason: String?

    var status: MigrationStatus {
        hits.map(\.status).max() ?? .supported
    }
}
