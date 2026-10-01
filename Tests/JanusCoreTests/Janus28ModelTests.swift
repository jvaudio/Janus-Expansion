import Foundation
import Testing
@testable import JanusCore

@Suite("Janus 28 models")
struct Janus28ModelTests {
    @Test("legacy propagateCase decodes as the propagate case mode")
    func legacyPropagateCase() throws {
        let id = UUID()
        let json = #"{"id":"\#(id.uuidString)","kind":"prefix","value":"gm","usesDefaultPrefix":true,"wordBoundary":false,"propagateCase":true}"#
        let trigger = try JSONDecoder().decode(SnippetTrigger.self, from: Data(json.utf8))

        #expect(trigger.caseMode == .propagate)
        #expect(trigger.propagateCase)
        #expect(trigger.allowsLiteralBypass)
        #expect(trigger.expandMode == nil)

        let encoded = try JSONEncoder().encode(trigger)
        #expect(try JSONDecoder().decode(SnippetTrigger.self, from: encoded) == trigger)
    }

    @Test("trigger overrides fall back to the insertion defaults")
    func resolvesBehavior() {
        var defaults = InsertionSettings()
        defaults.expandMode = .afterDelimiter
        defaults.keepDelimiter = true
        let trigger = SnippetTrigger(kind: .prefix, value: "gm", caseMode: .ignore)
        let behavior = trigger.resolvedBehavior(defaults: defaults)

        #expect(behavior.expandMode == .afterDelimiter)
        #expect(behavior.keepDelimiter)
        #expect(behavior.caseMode == .ignore)
        #expect(behavior.isDelimiter(" "))
        #expect(!behavior.isDelimiter(","))
    }

    @Test("settings written before Janus 28 decode with defaults")
    func olderSettingsDecode() throws {
        let settings = try JSONDecoder().decode(JanusSettings.self, from: Data(#"{"defaultPrefix":";"}"#.utf8))

        #expect(settings.defaultPrefix == ";")
        #expect(settings.insertion == .default)
        #expect(settings.writingCommands == WritingCommand.defaults)
        #expect(settings.backup.versionsPerSnippet == 50)
        #expect(settings.pinnedSnippetIDs.isEmpty)

        // Insertion settings saved before the shortcut switches keep every shortcut on.
        let insertion = try JSONDecoder().decode(InsertionSettings.self, from: Data(#"{"undoLastExpansionEnabled":false}"#.utf8))
        #expect(!insertion.undoLastExpansionEnabled)
        #expect(insertion.systemWideShortcutsEnabled)
        #expect(insertion.pinnedShortcutsEnabled)
        var off = InsertionSettings()
        off.systemWideShortcutsEnabled = false
        off.pinnedShortcutsEnabled = false
        #expect(try JSONDecoder().decode(InsertionSettings.self, from: JSONEncoder().encode(off)) == off)
    }

    @Test("unlimited backup limits survive a round trip")
    func backupNilLimits() throws {
        let settings = BackupSettings(versionsPerSnippet: nil, trashRetentionDays: nil)
        let decoded = try JSONDecoder().decode(BackupSettings.self, from: JSONEncoder().encode(settings))

        #expect(decoded.versionsPerSnippet == nil)
        #expect(decoded.trashRetentionDays == nil)
    }

    @Test("smart collections filter and describe their rules")
    func smartCollections() {
        let work = SnippetFolder.defaults[0]
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let mail = Snippet(title: "Mail", folderID: work.id, triggers: [], markdown: "a")
        let review = Snippet(title: "Review", triggers: [], markdown: "b", trust: .packageReviewRequired)
        let action = Snippet(title: "Action", triggers: [], markdown: "c", insertionMode: .action)
        var library = JanusLibrary(snippets: [mail, review, action])
        library.usageMetrics = [SnippetUsageMetric(snippetID: mail.id, expansionCount: 3, lastUsedAt: now, appUsageSummary: ["com.apple.mail": 3])]

        let needsReview = SmartCollection(name: "Needs Review", rule: SmartCollectionRule(conditions: [.trust([.packageReviewRequired]), .hasAction], matchesAll: false))
        #expect(SmartCollectionService.snippets(in: needsReview, library: library, now: now).map(\.title) == ["Review", "Action"])
        #expect(SmartCollectionService.summary(for: needsReview.rule, library: library, now: now) == "Trust is Review or has an action")

        let mailReplies = SmartCollection(name: "Mail Replies", rule: SmartCollectionRule(conditions: [.folder(work.id), .app("com.apple.mail")]), prefix: ";m")
        #expect(SmartCollectionService.snippets(in: mailReplies, library: library, now: now).map(\.title) == ["Mail"])
        #expect(SmartCollectionService.summary(for: mailReplies.rule, library: library, now: now) == "Folder Work · used in Mail")

        let unused = SmartCollectionRule(conditions: [.unusedForDays(90)])
        #expect(SmartCollectionService.matches(review, rule: unused, library: library, now: now))
        #expect(!SmartCollectionService.matches(mail, rule: unused, library: library, now: now))
    }

    @Test("profiles expose template variables and strip private values for sync")
    func profiles() {
        let profile = JanusProfile(
            name: "Acme Corp",
            colorHex: "#0A84FF",
            variables: [ProfileVariable(key: "name", value: "Priya Shah"), ProfileVariable(key: "phone", value: "555", isPrivate: true)]
        )

        #expect(profile.initials == "AC")
        #expect(profile.templateVariables == ["profile.name": "Priya Shah", "profile.phone": "555"])
        #expect(profile.withoutPrivateValues.variables.map(\.key) == ["name"])
    }
}
