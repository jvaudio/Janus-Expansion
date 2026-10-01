import Foundation
import Testing
@testable import JanusCore

@Suite("Janus 28 discovery: meaning index")
struct MeaningIndexTests {
    private let scheduling = Snippet(
        title: "Scheduling Response",
        triggers: [SnippetTrigger(kind: .prefix, value: "resched", usesDefaultPrefix: true)],
        markdown: "Thanks for the invite — that time doesn’t work for me. Could we try another time later this week?"
    )
    private let followUp = Snippet(
        title: "Meeting Follow-up",
        triggers: [SnippetTrigger(kind: .prefix, value: "mfu", usesDefaultPrefix: true)],
        markdown: "Thanks for meeting today! Here is a quick recap of what we covered and the next steps."
    )
    private let greeting = Snippet(
        title: "Good Morning",
        triggers: [SnippetTrigger(kind: .prefix, value: "gm", usesDefaultPrefix: true)],
        markdown: "Good morning Jerry"
    )
    private let signature = Snippet(
        title: "Email Signature",
        triggers: [SnippetTrigger(kind: .prefix, value: "sig", usesDefaultPrefix: true)],
        markdown: "Best regards,\nJerry Vaudio\nJanus Labs · (570) 555-0142"
    )

    @Test("fingerprints are stable and change with content")
    func fingerprints() {
        let first = MeaningCardBuilder.fingerprint(for: scheduling)
        #expect(first == MeaningCardBuilder.fingerprint(for: scheduling))

        var edited = scheduling
        edited.markdown += " Thanks!"
        #expect(MeaningCardBuilder.fingerprint(for: edited) != first)

        var retitled = scheduling
        retitled.title = "Decline Meeting"
        #expect(MeaningCardBuilder.fingerprint(for: retitled) != first)
    }

    @Test("keyword cards describe snippets with lexicon concepts")
    func deterministicCards() {
        #expect(MeaningCardBuilder.deterministicCard(for: scheduling).summary == "decline or move a meeting")
        #expect(MeaningCardBuilder.deterministicCard(for: followUp).summary == "recap after a meeting")
        #expect(MeaningCardBuilder.deterministicCard(for: greeting).summary == "greeting")
        #expect(MeaningCardBuilder.deterministicCard(for: signature).summary == "email sign-off")

        let card = MeaningCardBuilder.deterministicCard(for: scheduling)
        #expect(card.source == .keywords)
        #expect(card.titleKeywords.contains("schedule"))
        #expect(card.keywords.contains("invite"))
        #expect(card.summary.split(separator: " ").count <= MeaningCardBuilder.maximumSummaryWords)
    }

    @Test("an untitled snippet without concepts falls back to its title")
    func fallbackSummary() {
        let snippet = Snippet(title: "Obsidian Vault Path Helper Thing Extra Long Title Here", triggers: [], markdown: "~/vault")
        let card = MeaningCardBuilder.deterministicCard(for: snippet)
        #expect(card.summary == "obsidian vault path helper thing extra long title")
    }

    @Test("a meaning query ranks the scheduling reply first with a Means reason")
    func meaningSearchRanks() {
        let cards = [scheduling, followUp, greeting, signature].map { MeaningCardBuilder.deterministicCard(for: $0) }
        let query = MeaningSearch.prepare("politely decline a meeting")
        #expect(query.concepts == ["decline", "meeting"])

        let hits = MeaningSearch.search(query, cards: cards)
        #expect(hits.map(\.snippetID) == [scheduling.id, followUp.id])
        #expect(hits[0].strength == .means)
        #expect(hits[0].reason == "Means: decline or move a meeting")
        #expect(hits[1].strength == .related)
        #expect(hits[1].reason == "Related: recap after a meeting")
    }

    @Test("queries match paraphrases and title words, and unrelated queries find nothing")
    func meaningSearchVariants() {
        let cards = [scheduling, followUp, greeting, signature].map { MeaningCardBuilder.deterministicCard(for: $0) }
        #expect(MeaningSearch.search(MeaningSearch.prepare("I can't make it, can we push to another day"), cards: cards).first?.snippetID == scheduling.id)
        #expect(MeaningSearch.search(MeaningSearch.prepare("closing for an email"), cards: cards).first?.snippetID == signature.id)
        #expect(MeaningSearch.search(MeaningSearch.prepare("say hello"), cards: cards).first?.snippetID == greeting.id)
        #expect(MeaningSearch.search(MeaningSearch.prepare("quarterly tax filing"), cards: cards).isEmpty)
    }

    @Test("model descriptions are validated before they refine a card")
    func refinedCards() {
        let card = MeaningCardBuilder.deterministicCard(for: scheduling)
        let refined = MeaningCardBuilder.refinedCard(
            card,
            description: "“Politely decline or reschedule a meeting invitation today please.”",
            keywords: ["can't make it", "Reschedule", "{{bad}}", "https://x.y", "rain check"]
        )
        #expect(refined?.summary == "politely decline or reschedule a meeting invitation today")
        #expect(refined?.source == .onDeviceModel)
        #expect(refined?.paraphrases == ["can't make it", "rain check"])
        #expect(refined?.keywords.contains("rain") == true)

        #expect(MeaningCardBuilder.refinedCard(card, description: "{{field:x}}", keywords: []) == nil)
        #expect(MeaningCardBuilder.refinedCard(card, description: "see https://evil.example", keywords: []) == nil)
        #expect(MeaningCardBuilder.refinedCard(card, description: "   ", keywords: []) == nil)

        let rainCheck = MeaningSearch.search(MeaningSearch.prepare("rain check"), cards: [refined!])
        #expect(rainCheck.first?.snippetID == scheduling.id)
    }

    @Test("only trusted, non-sensitive snippets are indexed unless sensitive indexing is on")
    func indexability() {
        let team = LibraryChannel(name: "Team", kind: .team)
        var library = JanusLibrary(snippets: [])
        library.manifest.channels.append(team)
        let trusted = Snippet(title: "A", triggers: [], markdown: "hello")
        let review = Snippet(title: "B", triggers: [], markdown: "hello", trust: .packageReviewRequired)
        let action = Snippet(title: "C", triggers: [], markdown: "hello", insertionMode: .action)
        let teamSnippet = Snippet(title: "D", triggers: [], channelID: team.id, markdown: "hello")
        let secret = Snippet(title: "E", triggers: [], markdown: "Key: {{field:key|label=Key|sensitive}}")
        library.snippets = [trusted, review, action, teamSnippet, secret]

        let indexed = library.snippets.filter { MeaningCardBuilder.isIndexable($0, library: library, includeSensitive: false) }
        #expect(indexed.map(\.title) == ["A"])
        let withSensitive = library.snippets.filter { MeaningCardBuilder.isIndexable($0, library: library, includeSensitive: true) }
        #expect(withSensitive.map(\.title) == ["A", "D", "E"])
    }

    @Test("the index file round-trips and reconciles stale cards")
    func persistence() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("janus-meaning-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }

        let cards = [scheduling, greeting].map { MeaningCardBuilder.deterministicCard(for: $0) }
        try MeaningIndexStore.save(cards, to: directory)
        let loaded = MeaningIndexStore.load(from: directory)
        #expect(loaded[scheduling.id]?.summary == "decline or move a meeting")
        #expect(loaded.count == 2)

        var edited = greeting
        edited.markdown = "Good evening Jerry"
        let removedLater = Snippet(title: "New", triggers: [], markdown: "brand new")
        let library = JanusLibrary(snippets: [scheduling, edited, removedLater])
        let reconciled = MeaningIndexStore.reconcile(cards: loaded, library: library, includeSensitive: false)
        #expect(Set(reconciled.kept.keys) == [scheduling.id])
        #expect(Set(reconciled.stale.map(\.id)) == [greeting.id, removedLater.id])

        try MeaningIndexStore.delete(at: directory)
        #expect(MeaningIndexStore.load(from: directory).isEmpty)
    }

    @Test("dismissals apply to the query's intent, not its wording")
    func dismissals() {
        var dismissals = SemanticDismissals()
        let query = MeaningSearch.prepare("politely decline a meeting")
        dismissals.dismiss(followUp.id, for: query)

        #expect(dismissals.isDismissed(followUp.id, for: MeaningSearch.prepare("decline the meetings")))
        #expect(!dismissals.isDismissed(followUp.id, for: MeaningSearch.prepare("meeting recap")))
        #expect(!dismissals.isDismissed(scheduling.id, for: query))

        dismissals.prune(keeping: [scheduling.id])
        #expect(dismissals.snippetIDsByQuery.isEmpty)
    }
}

@Suite("Janus 28 discovery: choice groups")
struct ChoiceGroupTests {
    private func signatures() -> (JanusLibrary, Snippet, Snippet, Snippet) {
        let work = Snippet(title: "Work Signature", triggers: [SnippetTrigger(kind: .prefix, value: "sig", usesDefaultPrefix: true)], markdown: "Best regards")
        let personal = Snippet(title: "Personal Signature", triggers: [SnippetTrigger(kind: .prefix, value: "sig", usesDefaultPrefix: true)], markdown: "— Jerry")
        let client = Snippet(title: "Client Signature", triggers: [SnippetTrigger(kind: .exact, value: ":sig")], markdown: "Best, Jerry")
        let library = JanusLibrary(snippets: [work, personal, client])
        return (library, work, personal, client)
    }

    @Test("creating a group takes in every snippet that shares the trigger")
    func createGroup() throws {
        let (library, work, personal, client) = signatures()
        let group = try #require(ChoiceGroupService.makeGroup(for: personal, in: library))
        #expect(group.trigger == ":sig")
        #expect(group.memberIDs == [personal.id, work.id, client.id])
    }

    @Test("intentional groups are not trigger conflicts, but outsiders still are")
    func conflictsExcludeGroups() throws {
        var (library, work, personal, client) = signatures()
        #expect(ConflictDetector.report(for: library).triggerConflicts.map(\.trigger) == [":sig"])

        library.manifest.choiceGroups = [ChoiceGroup(trigger: ":sig", memberIDs: [work.id, personal.id, client.id])]
        #expect(ConflictDetector.report(for: library).triggerConflicts.isEmpty)

        let stray = Snippet(title: "Stray", triggers: [SnippetTrigger(kind: .prefix, value: "sig", usesDefaultPrefix: true)], markdown: "x")
        library.snippets.append(stray)
        let conflict = try #require(ConflictDetector.report(for: library).triggerConflicts.first)
        #expect(conflict.trigger == ":sig")
        #expect(conflict.snippetIDs == [stray.id])
        #expect(conflict.note.contains("choice group"))
        #expect(ConflictResolutionService.conflict(containing: work.id, in: library) == nil)

        // Accidental duplicates elsewhere are still reported.
        let dupA = Snippet(title: "Dup A", triggers: [SnippetTrigger(kind: .exact, value: ";x")], markdown: "a")
        let dupB = Snippet(title: "Dup B", triggers: [SnippetTrigger(kind: .exact, value: ";x")], markdown: "b")
        library.snippets += [dupA, dupB]
        #expect(ConflictDetector.report(for: library).triggerConflicts.map(\.trigger) == [":sig", ";x"])
    }

    @Test("choices rank by app scope and use in the focused app, then recency")
    func ranking() {
        var (library, work, personal, client) = signatures()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        var group = ChoiceGroup(trigger: ":sig", memberIDs: [work.id, personal.id, client.id])
        library.manifest.choiceGroups = [group]
        library.usageMetrics = [
            SnippetUsageMetric(snippetID: work.id, expansionCount: 12, lastUsedAt: now.addingTimeInterval(-3 * 86_400), appUsageSummary: ["com.apple.mail": 10, "com.microsoft.outlook": 2]),
            SnippetUsageMetric(snippetID: personal.id, expansionCount: 5, lastUsedAt: now.addingTimeInterval(-3_600), appUsageSummary: ["com.apple.MobileSMS": 5])
        ]
        let mail = FocusedApplication(bundleIdentifier: "com.apple.mail", processName: "Mail")
        let messages = FocusedApplication(bundleIdentifier: "com.apple.MobileSMS", processName: "Messages")

        let inMail = ChoiceGroupService.ranked(group, in: library, focusedApplication: mail, now: now)
        #expect(inMail.map(\.snippet.id) == [work.id, personal.id, client.id])
        #expect(inMail[0].context == "Default · Mail, Outlook")
        #expect(inMail[1].context == "Messages")
        #expect(inMail[2].context == "All apps")

        let inMessages = ChoiceGroupService.ranked(group, in: library, focusedApplication: messages, now: now)
        #expect(inMessages.first?.snippet.id == personal.id)

        // A scope rule for the focused app outranks usage.
        library.snippets[2].appScopes = [AppScopeRule(bundleIdentifier: "com.apple.mail")]
        #expect(ChoiceGroupService.ranked(group, in: library, focusedApplication: mail, now: now).first?.snippet.id == client.id)

        // Manual order keeps the stored order.
        group.ranking = .manualOrder
        #expect(ChoiceGroupService.ranked(group, in: library, focusedApplication: messages, now: now).map(\.snippet.id) == [work.id, personal.id, client.id])
    }

    @Test("a typed trigger finds its group, ignoring case only when the trigger does")
    func matchedTriggerLookup() {
        var (library, work, personal, _) = signatures()
        let group = ChoiceGroup(trigger: ":sig", memberIDs: [work.id, personal.id])
        library.manifest.choiceGroups = [group]

        let exact = SnippetTrigger(kind: .prefix, value: "sig", usesDefaultPrefix: true, caseMode: .match)
        #expect(ChoiceGroupService.group(forMatched: exact, typed: ":sig", in: library)?.id == group.id)

        let upperIgnore = SnippetTrigger(kind: .prefix, value: "SIG", usesDefaultPrefix: true, caseMode: .ignore)
        #expect(ChoiceGroupService.group(forMatched: upperIgnore, typed: ":Sig", in: library)?.id == group.id)

        let upperMatch = SnippetTrigger(kind: .prefix, value: "SIG", usesDefaultPrefix: true, caseMode: .match)
        #expect(ChoiceGroupService.group(forMatched: upperMatch, typed: ":SIG", in: library) == nil)

        let regex = SnippetTrigger(kind: .regex, value: ":sig")
        #expect(ChoiceGroupService.group(forMatched: regex, typed: ":sig", in: library) == nil)
    }

    @Test("untrusted, action, and scope-blocked members are not offered")
    func eligibility() {
        var (library, work, personal, client) = signatures()
        library.snippets[1].trust = .packageReviewRequired
        library.snippets[2].appScopes = [AppScopeRule(bundleIdentifier: "com.apple.mail", isEnabled: false)]
        let group = ChoiceGroup(trigger: ":sig", memberIDs: [work.id, personal.id, client.id])
        let mail = FocusedApplication(bundleIdentifier: "com.apple.mail", processName: "Mail")

        #expect(ChoiceGroupService.ranked(group, in: library, focusedApplication: mail).map(\.snippet.id) == [work.id])
        let all = ChoiceGroupService.ranked(group, in: library, focusedApplication: mail, includeIneligible: true)
        #expect(all.map(\.isEligible) == [true, false, false])
        #expect(all[1].context == "Not offered until trusted")
    }

    @Test("adding a choice gives it the group trigger; removing and reordering edit the group")
    func editing() {
        var (library, work, personal, _) = signatures()
        let other = Snippet(title: "Short Signature", triggers: [SnippetTrigger(kind: .prefix, value: "ssig", usesDefaultPrefix: true)], markdown: "J")
        library.snippets.append(other)
        let group = ChoiceGroup(trigger: ":sig", memberIDs: [work.id, personal.id])
        library.manifest.choiceGroups = [group]

        ChoiceGroupService.addMember(other.id, toGroup: group.id, in: &library)
        let updated = library.snippets.first { $0.id == other.id }!
        #expect(ChoiceGroupService.hasTrigger(updated, ":sig", defaultPrefix: ":"))
        #expect(updated.triggers.last?.usesDefaultPrefix == true)
        #expect(library.manifest.choiceGroups[0].memberIDs == [work.id, personal.id, other.id])

        ChoiceGroupService.moveMember(other.id, by: -2, inGroup: group.id, in: &library)
        #expect(library.manifest.choiceGroups[0].memberIDs == [other.id, work.id, personal.id])

        ChoiceGroupService.removeMember(work.id, fromGroup: group.id, in: &library)
        #expect(library.manifest.choiceGroups[0].memberIDs == [other.id, personal.id])

        ChoiceGroupService.removeMember(other.id, fromGroup: group.id, in: &library)
        ChoiceGroupService.removeMember(personal.id, fromGroup: group.id, in: &library)
        #expect(library.manifest.choiceGroups.isEmpty)

        #expect(ChoiceGroupService.trigger(matching: ";x", defaultPrefix: ":").kind == .exact)
    }
}

@Suite("Janus 28 discovery: Quick Insert")
struct QuickInsertSearchTests {
    private func library() -> (JanusLibrary, [String: Snippet]) {
        let work = Snippet(title: "Work Signature", triggers: [SnippetTrigger(kind: .prefix, value: "sig", usesDefaultPrefix: true)], markdown: "Best regards, Jerry")
        let personal = Snippet(title: "Personal Signature", triggers: [SnippetTrigger(kind: .prefix, value: "sig", usesDefaultPrefix: true)], markdown: "— Jerry")
        let scheduling = Snippet(title: "Scheduling Response", triggers: [SnippetTrigger(kind: .prefix, value: "resched", usesDefaultPrefix: true)], markdown: "Thanks for the invite — that time doesn't work for me. Could we try another time?")
        let meeting = Snippet(title: "Meeting Follow-up", triggers: [SnippetTrigger(kind: .prefix, value: "mfu", usesDefaultPrefix: true)], markdown: "Thanks for meeting today. Here is a quick recap.")
        let blocked = Snippet(title: "Decline Meeting (blocked)", triggers: [SnippetTrigger(kind: .exact, value: ";no")], markdown: "No.", trust: .untrusted)
        let review = Snippet(title: "Meeting Script", triggers: [SnippetTrigger(kind: .exact, value: ";ms")], markdown: "run", trust: .packageReviewRequired)
        let scopedOff = Snippet(title: "Meeting Notes Mail Off", triggers: [SnippetTrigger(kind: .exact, value: ";mn")], appScopes: [AppScopeRule(bundleIdentifier: "com.apple.mail", isEnabled: false)], markdown: "notes")
        var library = JanusLibrary(snippets: [work, personal, scheduling, meeting, blocked, review, scopedOff])
        library.manifest.choiceGroups = [ChoiceGroup(trigger: ":sig", memberIDs: [work.id, personal.id])]
        return (library, ["work": work, "personal": personal, "sched": scheduling, "meeting": meeting, "blocked": blocked, "review": review, "scoped": scopedOff])
    }

    private let mail = FocusedApplication(bundleIdentifier: "com.apple.mail", processName: "Mail")

    private func cards(_ library: JanusLibrary) -> [MeaningCard] {
        library.snippets
            .filter { MeaningCardBuilder.isIndexable($0, library: library, includeSensitive: false) }
            .map { MeaningCardBuilder.deterministicCard(for: $0) }
    }

    @Test("exact matches come before meaning results, with trust and scope filtered first")
    func exactBeforeMeaning() {
        let (library, s) = library()
        let request = QuickInsertRequest(query: "meeting", focusedApplication: mail, appName: "Mail", meaningCards: cards(library))
        let sections = QuickInsertSearchService.sections(for: request, library: library)

        #expect(sections.map(\.title) == ["Exact matches", "Related by meaning"])
        #expect(sections[0].rows.map(\.snippetID) == [s["meeting"]!.id, s["review"]!.id])
        #expect(sections[0].rows.allSatisfy { $0.match == .exact })
        #expect(sections[0].rows[1].needsReview)
        #expect(sections[1].rows.map(\.snippetID) == [s["sched"]!.id])
        #expect(sections[1].rows[0].match == .meaning)
        #expect(sections[1].rows[0].reason?.hasPrefix("Means: ") == true)
        let allIDs = sections.flatMap(\.rows).map(\.snippetID)
        #expect(!allIDs.contains(s["blocked"]!.id))
        #expect(!allIDs.contains(s["scoped"]!.id))
    }

    @Test("a group trigger query shows the ranked choice group first")
    func choiceSection() {
        let (library, s) = library()
        let sections = QuickInsertSearchService.sections(for: QuickInsertRequest(query: "sig", focusedApplication: mail, appName: "Mail"), library: library)
        #expect(sections.first?.title == "Choice group · :sig — ranked for Mail")
        #expect(sections.first?.rows.map(\.snippetID) == [s["work"]!.id, s["personal"]!.id])
        #expect(sections.first?.rows.first?.reason == "Default in Mail")
        #expect(sections.first?.rows.allSatisfy { $0.match == .choice } == true)
        #expect(!sections.dropFirst().flatMap(\.rows).map(\.snippetID).contains(s["work"]!.id))

        let picker = QuickInsertSearchService.sections(
            for: QuickInsertRequest(query: "sig", focusedApplication: mail, appName: "Mail", choiceGroupID: library.manifest.choiceGroups[0].id),
            library: library
        )
        #expect(picker.count == 1)
    }

    @Test("a dismissed meaning result stays hidden and nothing leaves the empty state")
    func dismissalAndEmptyState() {
        let (library, s) = library()
        var dismissals = SemanticDismissals()
        dismissals.dismiss(s["sched"]!.id, for: MeaningSearch.prepare("politely decline a meeting"))
        let request = QuickInsertRequest(query: "politely decline a meeting", focusedApplication: mail, meaningCards: cards(library), dismissals: dismissals)
        let sections = QuickInsertSearchService.sections(for: request, library: library)
        #expect(!sections.flatMap(\.rows).map(\.snippetID).contains(s["sched"]!.id))

        let empty = QuickInsertSearchService.sections(for: QuickInsertRequest(query: "zzqx", meaningCards: cards(library)), library: library)
        #expect(empty.map(\.title) == [QuickInsertSearchService.emptyStateTitle])
        #expect(empty[0].rows.isEmpty)
    }

    @Test("an empty query recommends, lists recent snippets, then everything else")
    func browse() {
        var (library, s) = library()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        library.usageMetrics = [
            SnippetUsageMetric(snippetID: s["meeting"]!.id, expansionCount: 9, lastUsedAt: now.addingTimeInterval(-600), appUsageSummary: ["com.apple.mail": 9]),
            SnippetUsageMetric(snippetID: s["sched"]!.id, expansionCount: 1, lastUsedAt: now.addingTimeInterval(-60 * 86_400))
        ]
        let sections = QuickInsertSearchService.sections(for: QuickInsertRequest(query: "", focusedApplication: mail, appName: "Mail", now: now), library: library)
        #expect(sections.map(\.title) == ["Recommended for Mail", "Recent", "All Snippets"])
        #expect(sections[0].rows.first?.snippetID == s["meeting"]!.id)
        #expect(sections[0].rows.first?.reason == "Often used in Mail")
        #expect(sections[1].rows.map(\.snippetID) == [s["sched"]!.id])
        #expect(!sections[2].rows.map(\.snippetID).contains(s["blocked"]!.id))
    }

    @Test("Try chips keep the natural-language example and add the most-used triggers")
    func suggestions() {
        var (library, s) = library()
        #expect(QuickInsertSearchService.suggestedQueries(library: library) == ["politely decline a meeting", "sig"])
        library.usageMetrics = [SnippetUsageMetric(snippetID: s["meeting"]!.id, expansionCount: 4)]
        #expect(QuickInsertSearchService.suggestedQueries(library: library) == ["politely decline a meeting", "mfu", "sig"])
        library.manifest.settings.onDeviceAI.semanticSearchEnabled = false
        #expect(QuickInsertSearchService.suggestedQueries(library: library) == ["mfu", "sig"])
    }
}

@Suite("Janus 28 discovery: organization")
struct OrganizationTests {
    @Test("default smart collections seed once and describe themselves")
    func smartDefaults() {
        var library = JanusLibrary()
        #expect(SmartCollectionDefaults.seed(into: &library))
        #expect(!SmartCollectionDefaults.seed(into: &library))
        #expect(library.manifest.smartCollections.map(\.name) == ["Needs Review", "Unused 90 Days"])
        #expect(SmartCollectionService.summary(for: library.manifest.smartCollections[0].rule, library: library) == "Trust is Review or has an action")
    }

    @Test("pinned shortcuts cover the first nine pins")
    func pinned() {
        #expect(PinnedSnippetService.shortcutRangeLabel(count: 0) == nil)
        #expect(PinnedSnippetService.shortcutRangeLabel(count: 1) == "⌃1")
        #expect(PinnedSnippetService.shortcutRangeLabel(count: 3) == "⌃1–3")
        #expect(PinnedSnippetService.shortcutRangeLabel(count: 12) == "⌃1–9")

        let a = Snippet(title: "A", triggers: [], markdown: "a")
        let b = Snippet(title: "B", triggers: [], markdown: "b")
        var library = JanusLibrary(snippets: [a, b])
        library.manifest.settings.pinnedSnippetIDs = [b.id, UUID(), a.id]
        #expect(PinnedSnippetService.pinnedSnippets(in: library).map(\.title) == ["B", "A"])
        #expect(PinnedSnippetService.snippet(forShortcut: 2, in: library)?.title == "A")
        #expect(PinnedSnippetService.snippet(forShortcut: 3, in: library) == nil)
    }

    @Test("condition kinds round-trip and prefixes are normalized")
    func conditionEditing() {
        let library = JanusLibrary()
        for kind in SmartCollectionConditionKind.allCases {
            if let condition = kind.defaultCondition(in: library) {
                #expect(SmartCollectionConditionKind(condition) == kind)
            }
        }
        #expect(SmartCollectionEditing.normalizedPrefix("  ;m ") == ";m")
        #expect(SmartCollectionEditing.normalizedPrefix("; m") == nil)
        #expect(SmartCollectionEditing.normalizedPrefix("") == nil)
    }
}
