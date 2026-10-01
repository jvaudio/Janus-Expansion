import Foundation
import Testing
@testable import JanusCore

@Suite("Library similarity")
struct LibrarySimilarityTests {
    private let declineA = "Thanks for the invite! Unfortunately I can't make it to the meeting on Tuesday. Could we find another time later this week?"
    private let declineB = "Thank you for inviting me. Unfortunately, I cannot attend Tuesday's meeting — could we find another time later in the week?"
    private let refundA = "Refunds are available within 14 days of purchase. Reply with your order number and we'll process it right away."
    private let refundB = "You can request a refund within 30 days of purchase. Reply with your order number and we will process it right away."
    private let unrelated = "Here is the Wi-Fi password for the office guest network. It rotates every quarter."
    private let code = "console.log(JSON.stringify(value, null, 2))"

    @Test("paraphrases score high, unrelated text scores low")
    func paraphrasesScoreHigh() {
        let paraphrase = LibrarySimilarityService.similarity(declineA, declineB)
        let different = LibrarySimilarityService.similarity(declineA, unrelated)
        let alsoDifferent = LibrarySimilarityService.similarity(refundA, unrelated)

        #expect(paraphrase >= LibrarySimilarityService.meaningMatchThreshold)
        #expect(different < 0.3)
        #expect(alsoDifferent < 0.3)
    }

    @Test("a varied library only flags the snippets that really overlap")
    func noFalsePositives() {
        let texts = [
            "Thanks for reaching out! I'll take a look and get back to you by end of day.",
            "Hi team, quick reminder that the weekly sync moves to Thursday at 10am.",
            "Please find the invoice for September attached. Payment is due within 30 days.",
            "Could you share the latest designs before our review tomorrow?",
            "Our office is closed on public holidays. For urgent issues, email support@example.com.",
            "Here is the Wi-Fi password for the office guest network. It rotates every quarter.",
            "Welcome aboard! Your laptop will be ready on your first day, and IT will help you set it up.",
            "I'm out of office until Monday with limited access to email.",
            "Congratulations on the launch — the whole team did amazing work.",
            "Your order has shipped and should arrive in 3–5 business days.",
            "Best regards,\nJerry Voelker\nProduct Design",
            "Let me know if you have any questions about the proposal.",
            declineA,
            declineB,
            refundA,
            refundB
        ]
        let snippets = texts.enumerated().map { Snippet(title: "S\($0.offset)", triggers: [], markdown: $0.element) }
        let pairs = LibrarySimilarityService.similarPairs(in: JanusLibrary(snippets: snippets))
        let flagged = Set(pairs.map { Set([$0.firstID, $0.secondID]) })

        #expect(flagged == [Set([snippets[12].id, snippets[13].id]), Set([snippets[14].id, snippets[15].id])])
    }

    @Test("stemming folds word forms together")
    func stemming() {
        #expect(SimilarityText.stem("replies") == SimilarityText.stem("reply"))
        #expect(SimilarityText.stem("inviting") == SimilarityText.stem("invite"))
        #expect(SimilarityText.stem("scheduled") == SimilarityText.stem("schedule"))
        #expect(SimilarityText.stem("policies") == SimilarityText.stem("policy"))
        #expect(SimilarityText.contentLemmas("I can't attend") == SimilarityText.contentLemmas("I cannot join"))
    }

    @Test("finds a meaning match with its score and orders Personal first")
    func meaningMatch() {
        let team = LibraryChannel(name: "Team Snippets", kind: .team)
        let personal = Snippet(title: "Scheduling Response", triggers: [], markdown: declineA)
        let shared = Snippet(title: "Decline Meeting", triggers: [], channelID: team.id, markdown: declineB)
        var library = JanusLibrary(snippets: [shared, personal, Snippet(title: "Wi-Fi", triggers: [], markdown: unrelated)])
        library.manifest.channels.append(team)

        let pairs = LibrarySimilarityService.similarPairs(in: library)

        #expect(pairs.count == 1)
        #expect(pairs.first?.kind == .meaningMatch)
        #expect(pairs.first?.firstID == personal.id)
        #expect(pairs.first?.secondID == shared.id)
        #expect((pairs.first?.percent ?? 0) >= 60)
        #expect(pairs.first?.id == LibrarySimilarityService.pairID(shared.id, personal.id))
    }

    @Test("flags similar wording with a different promise as inconsistent")
    func inconsistentPromise() {
        let support = LibraryChannel(name: "Support", kind: .team)
        let reply = Snippet(title: "Refund Reply", triggers: [], markdown: refundA)
        let policy = Snippet(title: "Refund Policy", triggers: [], channelID: support.id, markdown: refundB)
        var library = JanusLibrary(snippets: [policy, reply])
        library.manifest.channels.append(support)

        let pairs = LibrarySimilarityService.similarPairs(in: library)

        #expect(pairs.count == 1)
        let pair = try? #require(pairs.first)
        #expect(pair?.kind == .inconsistent)
        #expect(pair?.mismatches.first?.first.phrase == "within 14 days")
        #expect(pair?.mismatches.first?.second.phrase == "within 30 days")
    }

    @Test("same numbers written differently are consistent")
    func equivalentDurations() {
        let first = LibrarySimilarityService.quantities(in: "Returns are accepted within 2 weeks of delivery.")
        let second = LibrarySimilarityService.quantities(in: "Returns are accepted within 14 days of delivery.")
        #expect(LibrarySimilarityService.quantityMismatches(first, second).isEmpty)
    }

    @Test("extracts money, percentages, dates, and times")
    func extractsQuantities() {
        let mentions = LibrarySimilarityService.quantities(in: "A $25 fee applies, or 10% off by Sep 1 at 5pm for up to 3 seats.")
        #expect(mentions.contains { $0.dimension == .money && $0.value == 25 && $0.unit == "$" })
        #expect(mentions.contains { $0.dimension == .percent && $0.value == 10 })
        #expect(mentions.contains { $0.dimension == .date && $0.value == 901 && $0.qualifier == "by" })
        #expect(mentions.contains { $0.dimension == .time && $0.value == 17 * 60 })
        #expect(mentions.contains { $0.dimension == .count && $0.value == 3 && $0.qualifier == "up to" })
        #expect(LibrarySimilarityService.quantities(in: "You may want to reply").isEmpty)
    }

    @Test("exact duplicates, actions, built-ins, and choice-group variants are skipped")
    func skipsDuplicatesAndVariants() {
        let first = Snippet(title: "A", triggers: [], markdown: declineA)
        let duplicate = Snippet(title: "B", triggers: [], markdown: declineA + "  ")
        let variant = Snippet(title: "C", triggers: [], markdown: declineB)
        var library = JanusLibrary(snippets: [first, duplicate])
        #expect(LibrarySimilarityService.similarPairs(in: library).isEmpty)

        library.snippets = [first, variant]
        library.manifest.choiceGroups = [ChoiceGroup(trigger: ":no", memberIDs: [first.id, variant.id])]
        #expect(LibrarySimilarityService.similarPairs(in: library).isEmpty)

        let action = Snippet(title: "Script", triggers: [], markdown: declineB, insertionMode: .action, action: ActionDefinition(kind: .shell, source: "echo"))
        library.manifest.choiceGroups = []
        library.snippets = [first, action]
        #expect(LibrarySimilarityService.similarPairs(in: library).isEmpty)
    }

    @Test("proposes existing tags and folders from words and filed snippets")
    func tagAndFolderSuggestions() {
        let supportTag = SnippetTag(name: "Support", colorHex: "#FF9F0A")
        let billing = SnippetFolder(name: "Billing")
        let tagged = Snippet(title: "Order status", folderID: billing.id, tagIDs: [supportTag.id], triggers: [], markdown: "Your order number 1234 shipped today and the refund is on its way.")
        let untagged = Snippet(title: "Refund follow up", triggers: [], markdown: "We processed the refund for your order. It can take a few days to appear.")
        let code = Snippet(title: "Log", triggers: [], markdown: code)
        var library = JanusLibrary(snippets: [tagged, untagged, code])
        library.manifest.tags = [supportTag]
        library.manifest.folders = [billing]

        let suggestions = LibrarySimilarityService.tagAndFolderSuggestions(in: library)
        let refund = suggestions.first { $0.snippetID == untagged.id }

        #expect(refund?.tagIDs == [supportTag.id])
        #expect(refund?.folderID == billing.id)
        #expect(refund?.reason.isEmpty == false)
        #expect(!suggestions.contains { $0.snippetID == tagged.id })
        #expect(LibrarySimilarityService.untaggedSnippetCount(in: library) == 2)
    }

    @Test("duplicate snippet IDs do not stop tag suggestions")
    func duplicateIDs() {
        let id = UUID()
        let first = Snippet(id: id, title: "Console", triggers: [], markdown: "function log(value) { console.log(value) }")
        let second = Snippet(id: id, title: "Console copy", triggers: [], markdown: "function log(value) { console.log(value) }")
        var library = JanusLibrary(snippets: [first, second])
        library.manifest.tags = []
        library.manifest.folders = []
        #expect(!LibrarySimilarityService.tagAndFolderSuggestions(in: library).isEmpty)
    }

    @Test("proposes a new tag from the built-in vocabulary when none fit")
    func newTagFromTaxonomy() {
        let snippet = Snippet(title: "Console", triggers: [], markdown: "function log(value) { console.log(value); return value }")
        var library = JanusLibrary(snippets: [snippet])
        library.manifest.tags = []
        library.manifest.folders = []

        let suggestion = LibrarySimilarityService.tagAndFolderSuggestions(in: library).first
        #expect(suggestion?.newTagNames == ["Code"])
    }

    @Test("word diff marks words only in one text")
    func wordDiff() {
        let segments = LibrarySimilarityService.wordDiff("Refunds within 14 days", "Refunds within 30 days")
        #expect(segments.map(\.operation) == [.equal, .added, .removed, .equal] || segments.map(\.operation) == [.equal, .removed, .added, .equal])
        #expect(segments.first?.text == "Refunds within ")
        #expect(segments.contains { $0.operation == .removed && $0.text.contains("14") })
        #expect(segments.contains { $0.operation == .added && $0.text.contains("30") })
    }
}
