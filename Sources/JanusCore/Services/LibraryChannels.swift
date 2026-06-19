import Foundation

public struct LibraryChannelSummary: Equatable, Identifiable, Sendable {
    public var id: UUID
    public var channel: LibraryChannel
    public var snippetCount: Int
    public var reviewRequiredCount: Int

    public init(channel: LibraryChannel, snippets: [Snippet]) {
        self.id = channel.id
        self.channel = channel
        self.snippetCount = snippets.count
        self.reviewRequiredCount = snippets.filter { $0.trust == .packageReviewRequired || $0.trust == .untrusted }.count
    }
}

public enum LibraryChannelService {
    public static let personalChannelID = LibraryChannel.personal.id

    public static func normalizedManifest(_ manifest: LibraryManifest) -> LibraryManifest {
        var copy = manifest
        if !copy.channels.contains(where: { $0.id == personalChannelID }) {
            copy.channels.insert(.personal, at: 0)
        }
        return copy
    }

    public static func normalizedLibrary(_ library: JanusLibrary) -> JanusLibrary {
        var copy = library
        copy.manifest = normalizedManifest(copy.manifest)

        for packageIndex in copy.manifest.packages.indices {
            let packageID = copy.manifest.packages[packageIndex].id
            let packageName = copy.manifest.packages[packageIndex].name
            let channelID = copy.manifest.packages[packageIndex].channelID ?? packageID
            copy.manifest.packages[packageIndex].channelID = channelID

            let channel = packageChannel(for: copy.manifest.packages[packageIndex])
            if let existingChannelIndex = copy.manifest.channels.firstIndex(where: { $0.id == channel.id }) {
                copy.manifest.channels[existingChannelIndex] = channel
            } else {
                copy.manifest.channels.append(channel)
            }

            for snippetIndex in copy.snippets.indices where belongsToPackage(copy.snippets[snippetIndex], packageID: packageID, packageName: packageName) {
                copy.snippets[snippetIndex].channelID = channelID
                if var provenance = copy.snippets[snippetIndex].packageProvenance {
                    provenance.packageID = provenance.packageID ?? packageID
                    provenance.channelID = provenance.channelID ?? channelID
                    copy.snippets[snippetIndex].packageProvenance = provenance
                }
            }
        }

        return copy
    }

    public static func channelID(for snippet: Snippet) -> UUID {
        snippet.channelID
            ?? snippet.packageProvenance?.channelID
            ?? personalChannelID
    }

    public static func snippets(in channelID: UUID, library: JanusLibrary) -> [Snippet] {
        library.snippets.filter { self.channelID(for: $0) == channelID }
    }

    public static func personalSnippets(in library: JanusLibrary) -> [Snippet] {
        snippets(in: personalChannelID, library: library)
    }

    public static func channelSnippets(in library: JanusLibrary) -> [Snippet] {
        library.snippets.filter { channelID(for: $0) != personalChannelID }
    }

    public static func summaries(for library: JanusLibrary) -> [LibraryChannelSummary] {
        let manifest = normalizedManifest(library.manifest)
        return manifest.channels
            .filter(\.isSubscribed)
            .map { channel in
                LibraryChannelSummary(
                    channel: channel,
                    snippets: snippets(in: channel.id, library: library)
                )
            }
            .sorted { left, right in
                if left.channel.kind == right.channel.kind {
                    return left.channel.name.localizedCaseInsensitiveCompare(right.channel.name) == .orderedAscending
                }
                return priority(left.channel.kind) < priority(right.channel.kind)
            }
    }

    public static func packageChannel(for package: PackageRecord) -> LibraryChannel {
        LibraryChannel(
            id: package.channelID ?? package.id,
            name: package.title,
            kind: .package,
            source: package.source,
            trustPolicy: package.trust == .trusted ? .inheritSnippetTrust : .reviewRequired,
            editRights: .readOnly,
            updatePolicy: package.isPinned ? .pinned : .manual,
            owner: package.author.map { LibraryChannelOwner(name: $0) },
            provenanceNote: "Imported package \(package.name).",
            subscribedAt: Date(timeIntervalSince1970: 0)
        )
    }

    public static func applyTrustPolicy(_ channel: LibraryChannel, to snippet: Snippet) -> Snippet {
        var copy = snippet
        copy.channelID = channel.id
        if var provenance = copy.packageProvenance {
            provenance.channelID = channel.id
            copy.packageProvenance = provenance
        }

        switch channel.trustPolicy {
        case .inheritSnippetTrust:
            return copy
        case .reviewRequired:
            if copy.trust == .trusted {
                copy.trust = .packageReviewRequired
            }
            return copy
        case .disabledByDefault:
            copy.trust = .disabled
            return copy
        }
    }

    private static func priority(_ kind: LibraryChannelKind) -> Int {
        switch kind {
        case .personal:
            return 0
        case .team:
            return 1
        case .package:
            return 2
        }
    }

    private static func belongsToPackage(_ snippet: Snippet, packageID: UUID, packageName: String) -> Bool {
        snippet.packageProvenance?.packageID == packageID
            || (snippet.packageProvenance?.packageID == nil && snippet.packageProvenance?.packageName == packageName)
    }
}
