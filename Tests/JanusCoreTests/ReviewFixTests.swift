import Foundation
import Testing
@testable import JanusCore

@MainActor
struct InsertionDecisionTests {
    @Test func pickerFollowsOnlyVerifiedDeletion() async {
        enum Scenario: CaseIterable { case settled, mismatch, unavailable, caretMoved, selected, focusLost, differentFieldWithSameText }
        for scenario in Scenario.allCases {
            var time = ContinuousClock.now
            var reads = 0
            var deleted = false
            var opened = false
            var canceled = false
            await VerifiedInsertionTransaction.perform(
                commitDelay: .zero, settleDelay: .milliseconds(50), settleTimeout: .milliseconds(500),
                targetDecision: {
                    reads += 1
                    let before: String?
                    switch scenario {
                    case .settled: before = deleted ? "here " : (reads < 3 ? "here :p" : "here :pick")
                    case .mismatch: before = "autocorrected"
                    case .unavailable: before = nil
                    case .caretMoved: before = "elsewhere :pick"
                    case .selected, .differentFieldWithSameText: before = "here :pick"
                    case .focusLost: return .cancel("focus moved")
                    }
                    return InsertionTargetDecision.verify(
                        trigger: ":pick", beforeCaret: before, selectedLength: scenario == .selected ? 1 : 0,
                        expectedPrefix: deleted ? "here " : (scenario == .caretMoved ? "here :pick" : nil), sameElement: scenario != .differentFieldWithSameText
                    )
                }, verifyAndDelete: { deleted = true; return true },
                insert: { opened = true }, cancel: { canceled = true },
                sleep: { time += $0 }, now: { time }
            )
            #expect(deleted == (scenario == .settled))
            #expect(opened == (scenario == .settled))
            #expect(canceled == (scenario != .settled))
            if scenario == .focusLost || scenario == .selected { #expect(reads == 1) }
        }
    }
}

struct OrganizationRevisionTests {
    @Test func simultaneousEditsKeepPublishedValueAndDeletionWinsTies() throws {
        let timestamp = Date(timeIntervalSince1970: 1_000)
        let collection = SmartCollection(name: "Original", rule: SmartCollectionRule(conditions: []))
        var base = JanusLibrary()
        base.manifest.smartCollections = [collection]

        var local = base
        local.manifest.smartCollections[0].name = "Local"
        SnippetDeletionService.recordChanges(from: base, in: &local, now: timestamp)
        var published = base
        published.manifest.smartCollections[0].name = "Published"
        SnippetDeletionService.recordChanges(from: base, in: &published, now: timestamp)
        func merge(_ lhs: JanusLibrary, _ rhs: JanusLibrary) -> JanusLibrary {
            LibraryTrustSanitizer.merge(local: lhs, remote: rhs, remoteURL: "https://example.invalid/library")
        }
        #expect(merge(local, published).manifest.smartCollections == published.manifest.smartCollections)

        var deleted = base
        deleted.manifest.smartCollections = []
        SnippetDeletionService.recordChanges(from: base, in: &deleted, now: timestamp)
        #expect(merge(local, deleted).manifest.smartCollections.isEmpty)
        #expect(merge(deleted, published).manifest.smartCollections.isEmpty)

        // An edit made while sync was suspended must survive both reconciliation and the next sync.
        let reconciled = SyncCompletionReconciler.reconcile(base: base, current: local, result: deleted)
        #expect(merge(reconciled, deleted).manifest.smartCollections == local.manifest.smartCollections)
    }
}
