import Foundation

public enum SnippetDocumentCodec {
    private struct Metadata: Codable, Equatable {
        var id: UUID
        var title: String
        var folderID: UUID?
        var tagIDs: [UUID]
        var triggers: [SnippetTrigger]
        var appScopes: [AppScopeRule]
        var channelID: UUID?
        var insertionMode: InsertionMode
        var packageProvenance: PackageProvenance?
        var trust: TrustState
        var action: ActionDefinition?
        var updatedAt: Date
        var builtInKind: BuiltInSnippetKind?
        var assets: [SnippetAsset]?
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    public static func encode(_ snippet: Snippet) throws -> String {
        let metadata = Metadata(
            id: snippet.id,
            title: snippet.title,
            folderID: snippet.folderID,
            tagIDs: snippet.tagIDs,
            triggers: snippet.triggers,
            appScopes: snippet.appScopes,
            channelID: snippet.channelID,
            insertionMode: snippet.insertionMode,
            packageProvenance: snippet.packageProvenance,
            trust: snippet.trust,
            action: snippet.action,
            updatedAt: snippet.updatedAt,
            builtInKind: snippet.builtInKind,
            assets: snippet.assets
        )
        let metadataData = try encoder.encode(metadata)
        let frontmatter = String(decoding: metadataData, as: UTF8.self)
        return "---\n\(frontmatter)\n---\n\(snippet.markdown)"
    }

    public static func decode(_ document: String) throws -> Snippet {
        let parts = document.components(separatedBy: "\n---\n")
        guard document.hasPrefix("---\n"), parts.count >= 2 else {
            throw SnippetDocumentError.missingFrontmatter
        }

        let metadataText = String(parts[0].dropFirst(4))
        let markdown = parts.dropFirst().joined(separator: "\n---\n")
        guard let metadataData = metadataText.data(using: .utf8) else {
            throw SnippetDocumentError.invalidFrontmatter
        }

        let metadata = try decoder.decode(Metadata.self, from: metadataData)
        return Snippet(
            id: metadata.id,
            title: metadata.title,
            folderID: metadata.folderID,
            tagIDs: metadata.tagIDs,
            triggers: metadata.triggers,
            appScopes: metadata.appScopes,
            channelID: metadata.channelID,
            markdown: markdown,
            insertionMode: metadata.insertionMode,
            packageProvenance: metadata.packageProvenance,
            trust: metadata.trust,
            action: metadata.action,
            updatedAt: metadata.updatedAt,
            builtInKind: metadata.builtInKind,
            assets: metadata.assets ?? []
        )
    }
}

public enum SnippetDocumentError: Error, Equatable {
    case missingFrontmatter
    case invalidFrontmatter
}
