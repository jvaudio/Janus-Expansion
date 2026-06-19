import Foundation
import Testing
@testable import JanusCore

@Suite("Onboarding tour")
struct OnboardingTourTests {
    @Test("encodes and decodes onboarding state")
    func encodesAndDecodesState() throws {
        let state = OnboardingState(
            currentStepID: "search-filtering",
            skippedStepIDs: ["wysiwyg-editing"],
            completedStepIDs: ["welcome", "main-layout"],
            temporarilyDismissedForLaunch: true,
            permanentlyDismissed: false,
            completedTour: false
        )

        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(OnboardingState.self, from: data)

        #expect(decoded == state)
    }

    @Test("resets unknown schema versions")
    func resetsUnknownSchemaVersions() {
        let stale = OnboardingState(
            schemaVersion: 999,
            currentStepID: "welcome",
            skippedStepIDs: ["search-filtering"],
            completedStepIDs: ["main-layout"],
            temporarilyDismissedForLaunch: true,
            permanentlyDismissed: true,
            completedTour: true
        )

        #expect(stale.normalized() == .empty)
    }

    @Test("clears temporary dismissal at launch")
    func clearsTemporaryDismissalAtLaunch() {
        let state = OnboardingState(temporarilyDismissedForLaunch: true)

        #expect(state.launchScopedState().temporarilyDismissedForLaunch == false)
    }

    @Test("auto starts only when tour is incomplete and not dismissed")
    func autoStartRules() {
        var fresh = OnboardingTourController()
        #expect(fresh.shouldAutoStart)
        fresh.startIfNeeded()
        #expect(fresh.isActive)
        #expect(fresh.currentStep?.id == "welcome")

        var permanentlyDismissed = OnboardingTourController(state: OnboardingState(permanentlyDismissed: true))
        permanentlyDismissed.startIfNeeded()
        #expect(!permanentlyDismissed.isActive)

        var completed = OnboardingTourController(state: OnboardingState(completedTour: true))
        completed.startIfNeeded()
        #expect(!completed.isActive)
    }

    @Test("next and back traverse visited steps")
    func nextAndBackTraverseVisitedSteps() {
        var controller = OnboardingTourController()
        controller.start(resetSkippedSteps: false)

        #expect(controller.currentStep?.id == "welcome")
        controller.next()
        #expect(controller.currentStep?.id == "main-layout")
        #expect(controller.canGoBack)

        controller.next()
        #expect(controller.currentStep?.id == "search-filtering")

        controller.back()
        #expect(controller.currentStep?.id == "main-layout")
    }

    @Test("skip marks one step and advances around skipped steps")
    func skipMarksOneStepAndAdvances() {
        var controller = OnboardingTourController()
        controller.start(resetSkippedSteps: false)

        controller.next()
        #expect(controller.currentStep?.id == "main-layout")

        controller.skipCurrentStep()
        #expect(controller.state.skippedStepIDs == ["main-layout"])
        #expect(controller.currentStep?.id == "search-filtering")

        controller.back()
        #expect(controller.currentStep?.id == "main-layout")

        controller.next()
        #expect(controller.currentStep?.id == "search-filtering")
    }

    @Test("manual restart clears skipped steps and permanent dismissal")
    func manualRestartClearsSkippedAndPermanentDismissal() {
        var controller = OnboardingTourController(
            state: OnboardingState(
                skippedStepIDs: ["main-layout"],
                permanentlyDismissed: true,
                completedTour: true
            )
        )

        controller.start(resetSkippedSteps: true)

        #expect(controller.isActive)
        #expect(controller.currentStep?.id == "welcome")
        #expect(controller.state.skippedStepIDs.isEmpty)
        #expect(!controller.state.permanentlyDismissed)
        #expect(!controller.state.completedTour)
    }

    @Test("temporary and permanent dismissals stop active tour")
    func dismissalsStopActiveTour() {
        var temporary = OnboardingTourController()
        temporary.start(resetSkippedSteps: false)
        temporary.dismissTemporarily()
        #expect(!temporary.isActive)
        #expect(temporary.state.temporarilyDismissedForLaunch)

        var permanent = OnboardingTourController()
        permanent.start(resetSkippedSteps: false)
        permanent.dismissPermanently()
        #expect(!permanent.isActive)
        #expect(permanent.state.permanentlyDismissed)
    }

    @Test("finishes after final step")
    func finishesAfterFinalStep() {
        var controller = OnboardingTourController()
        controller.start(resetSkippedSteps: false)

        while controller.isActive {
            controller.next()
        }

        #expect(controller.state.completedTour)
        #expect(controller.state.currentStepID == nil)
    }
}
