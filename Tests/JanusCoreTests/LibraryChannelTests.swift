import Foundation
import Testing
@testable import JanusCore

@Suite("Library channels")
struct LibraryChannelTests {
    @Test("separates personal snippets from channel snippets")
    func separatesPersonalAndChannelSnippets() {
        let channelID = UUID()
        let channel = LibraryChannel(
            id: channelID,
            name: "Team Support",
            kind: .team,
            trustPolicy: .reviewRequired,
            editRights: .readOnly
        )
        let personal = Snippet(
            title: "Personal",
            triggers: [SnippetTrigger(kind: .prefix, value: "me", usesDefaultPrefix: true)],
            markdown: "mine"
        )
        let shared = Snippet(
            title: "Shared",
            triggers: [SnippetTrigger(kind: .prefix, value: "team", usesDefaultPrefix: true)],
            channelID: channelID,
            markdown: "team",
            trust: .packageReviewRequired
        )
        let library = JanusLibrary(
            manifest: LibraryManifest(channels: [.personal, channel]),
            snippets: [personal, shared]
        )

        let summaries = LibraryChannelService.summaries(for: library)

        #expect(LibraryChannelService.personalSnippets(in: library).map(\.title) == ["Personal"])
        #expect(LibraryChannelService.channelSnippets(in: library).map(\.title) == ["Shared"])
        #expect(summaries.first?.channel.kind == .personal)
        #expect(summaries.first(where: { $0.channel.id == channelID })?.snippetCount == 1)
        #expect(summaries.first(where: { $0.channel.id == channelID })?.reviewRequiredCount == 1)
    }

    @Test("applies channel trust policy to imported snippets")
    func appliesChannelTrustPolicy() {
        let channel = LibraryChannel(
            name: "Team Engineering",
            kind: .team,
            trustPolicy: .reviewRequired,
            editRights: .readOnly
        )
        let snippet = Snippet(
            title: "Remote",
            triggers: [SnippetTrigger(kind: .prefix, value: "remote", usesDefaultPrefix: true)],
            markdown: "remote",
            trust: .trusted
        )

        let applied = LibraryChannelService.applyTrustPolicy(channel, to: snippet)

        #expect(applied.channelID == channel.id)
        #expect(applied.trust == .packageReviewRequired)
    }

    @Test("creates package channels from package records")
    func createsPackageChannels() {
        let packageID = UUID()
        let channelID = UUID()
        let package = PackageRecord(
            id: packageID,
            channelID: channelID,
            name: "medical",
            title: "Medical Terms",
            source: .git(url: "https://github.com/example/medical.git"),
            author: "Support Team",
            trust: .packageReviewRequired
        )

        let channel = LibraryChannelService.packageChannel(for: package)

        #expect(channel.id == channelID)
        #expect(channel.kind == .package)
        #expect(channel.name == "Medical Terms")
        #expect(channel.owner?.name == "Support Team")
        #expect(channel.trustPolicy == .reviewRequired)
    }

    @Test("normalizes existing package snippets into package channels")
    func normalizesExistingPackageSnippets() {
        let packageID = UUID()
        let package = PackageRecord(
            id: packageID,
            name: "legacy-package",
            source: .espansoHub(name: "legacy-package")
        )
        let snippet = Snippet(
            title: "Legacy",
            triggers: [SnippetTrigger(kind: .prefix, value: "legacy", usesDefaultPrefix: true)],
            markdown: "legacy",
            packageProvenance: PackageProvenance(packageName: "legacy-package")
        )
        let library = JanusLibrary(
            manifest: LibraryManifest(packages: [package]),
            snippets: [snippet]
        )

        let normalized = LibraryChannelService.normalizedLibrary(library)

        #expect(normalized.manifest.packages.first?.channelID == packageID)
        #expect(normalized.manifest.channels.contains { $0.id == packageID && $0.kind == .package })
        #expect(normalized.snippets.first?.channelID == packageID)
        #expect(normalized.snippets.first?.packageProvenance?.packageID == packageID)
        #expect(normalized.snippets.first?.packageProvenance?.channelID == packageID)
        #expect(LibraryChannelService.personalSnippets(in: normalized).isEmpty)
        #expect(LibraryChannelService.channelSnippets(in: normalized).count == 1)
    }
}
