import Foundation
import JanusCore

enum SampleLibrary {
    static func make() -> JanusLibrary {
        let folders = SnippetFolder.defaults
        let tags = SnippetTag.defaults
        let samplePackageID = UUID(uuidString: "00000000-0000-0000-0000-000000000401")!
        let sampleChannelID = UUID(uuidString: "00000000-0000-0000-0000-000000000402")!
        let samplePackage = PackageRecord(
            id: samplePackageID,
            channelID: sampleChannelID,
            name: "sample-dynamic",
            source: .espansoHub(name: "sample-dynamic")
        )
        let sampleChannel = LibraryChannelService.packageChannel(for: samplePackage)

        let snippets = [
            Snippet(
                title: "Good Morning",
                folderID: folders[0].id,
                tagIDs: [tags[3].id],
                triggers: [
                    SnippetTrigger(kind: .prefix, value: "gm", usesDefaultPrefix: true),
                    SnippetTrigger(kind: .exact, value: ":gm")
                ],
                markdown: "Good morning Jerry"
            ),
            Snippet(
                title: "Obsidian Task",
                folderID: folders[1].id,
                tagIDs: [tags[5].id],
                triggers: [SnippetTrigger(kind: .exact, value: "- [ ] ")],
                appScopes: [AppScopeRule(bundleIdentifier: "md.obsidian", isEnabled: true)],
                markdown: "- [ ] $|$",
                insertionMode: .markdown
            ),
            Snippet(
                title: "Kaomoji Wave",
                folderID: folders[2].id,
                tagIDs: [tags[7].id],
                triggers: [SnippetTrigger(kind: .prefix, value: "wave", usesDefaultPrefix: true)],
                markdown: "ヾ(＾∇＾)"
            ),
            Snippet(
                title: "Package Shell Example",
                folderID: folders[1].id,
                triggers: [SnippetTrigger(kind: .prefix, value: "packagedate", usesDefaultPrefix: true)],
                channelID: sampleChannelID,
                markdown: "{{current_date}}",
                insertionMode: .action,
                packageProvenance: PackageProvenance(packageID: samplePackageID, channelID: sampleChannelID, packageName: "sample-dynamic"),
                trust: .packageReviewRequired,
                action: ActionDefinition(kind: .shell, source: "date +%F", requestedCapabilities: [.shell])
            )
        ]

        var library = JanusLibrary(
            manifest: LibraryManifest(
                settings: .default,
                folders: folders,
                tags: tags,
                packages: [samplePackage],
                appRules: [
                    AppRule(name: "Disable Janus in Password Managers", scope: AppScopeRule(processNameRegex: "1Password|Keychain", isEnabled: false))
                ],
                channels: [.personal, sampleChannel]
            ),
            snippets: snippets
        )
        BuiltInSnippetCatalog.installIfNeeded(in: &library)
        return library
    }
}
