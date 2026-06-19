import Combine
import Foundation
import JanusCore

@MainActor
final class OnboardingCoordinator: ObservableObject {
    @Published private(set) var tour: OnboardingTourController
    @Published var needsPermanentDismissConfirmation = false

    private var hasLoadedStorage = false

    init(tour: OnboardingTourController = OnboardingTourController()) {
        self.tour = tour
    }

    var currentStep: OnboardingStep? {
        tour.currentStep
    }

    var currentStepID: String? {
        tour.currentStep?.id
    }

    var isActive: Bool {
        tour.isActive
    }

    var currentStepIndex: Int? {
        tour.currentStepIndex
    }

    var stepCount: Int {
        tour.steps.count
    }

    var canGoBack: Bool {
        tour.canGoBack
    }

    var serializedState: String {
        guard let data = try? JSONEncoder().encode(tour.state) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    func loadIfNeeded(from serializedState: String) {
        guard !hasLoadedStorage else { return }
        hasLoadedStorage = true

        let loadedState: OnboardingState
        if let data = serializedState.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(OnboardingState.self, from: data) {
            loadedState = decoded.launchScopedState()
        } else {
            loadedState = .empty
        }

        tour = OnboardingTourController(state: loadedState)
    }

    func startIfNeeded() {
        updateTour { $0.startIfNeeded() }
    }

    func startManualTour() {
        needsPermanentDismissConfirmation = false
        updateTour { $0.start(resetSkippedSteps: true) }
    }

    func resetOnboarding() {
        needsPermanentDismissConfirmation = false
        updateTour { $0.reset() }
    }

    func next() {
        updateTour { $0.next() }
    }

    func back() {
        updateTour { $0.back() }
    }

    func skipStep() {
        updateTour { $0.skipCurrentStep() }
    }

    func dismissTemporarily() {
        needsPermanentDismissConfirmation = false
        updateTour { $0.dismissTemporarily() }
    }

    func requestPermanentDismiss() {
        needsPermanentDismissConfirmation = true
    }

    func cancelPermanentDismiss() {
        needsPermanentDismissConfirmation = false
    }

    func confirmPermanentDismiss() {
        needsPermanentDismissConfirmation = false
        updateTour { $0.dismissPermanently() }
    }

    private func updateTour(_ update: (inout OnboardingTourController) -> Void) {
        var copy = tour
        update(&copy)
        tour = copy
    }
}
