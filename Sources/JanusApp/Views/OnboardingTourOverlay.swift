import JanusCore
import SwiftUI

struct OnboardingAnchorPreferenceKey: PreferenceKey {
    static let defaultValue: [OnboardingTarget: Anchor<CGRect>] = [:]

    static func reduce(value: inout [OnboardingTarget: Anchor<CGRect>], nextValue: () -> [OnboardingTarget: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

extension View {
    func onboardingAnchor(_ target: OnboardingTarget) -> some View {
        anchorPreference(key: OnboardingAnchorPreferenceKey.self, value: .bounds) { anchor in
            [target: anchor]
        }
    }

    func onboardingTourOverlay(
        theme: JanusTheme,
        allowedTargets: Set<OnboardingTarget>? = nil
    ) -> some View {
        modifier(OnboardingTourOverlayModifier(theme: theme, allowedTargets: allowedTargets))
    }
}

/// The tour: an accent ring around the current target and a coach card pinned to the bottom center.
private struct OnboardingTourOverlayModifier: ViewModifier {
    @EnvironmentObject private var onboarding: OnboardingCoordinator
    var theme: JanusTheme
    var allowedTargets: Set<OnboardingTarget>?

    func body(content: Content) -> some View {
        content
            .overlayPreferenceValue(OnboardingAnchorPreferenceKey.self) { anchors in
                GeometryReader { proxy in
                    if onboarding.isActive, let step = onboarding.currentStep, shouldRender(step: step) {
                        let rect = step.target.showsRing
                            ? resolvedAnchor(for: step.target, anchors: anchors).map { proxy[$0] }
                            : nil
                        OnboardingTourOverlay(
                            step: step,
                            stepNumber: (onboarding.currentStepIndex ?? 0) + 1,
                            stepCount: onboarding.stepCount,
                            targetRect: rect,
                            containerSize: proxy.size,
                            theme: theme
                        )
                        .environmentObject(onboarding)
                    }
                }
                .ignoresSafeArea()
            }
    }
}

private struct OnboardingTourOverlay: View {
    @EnvironmentObject private var onboarding: OnboardingCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var step: OnboardingStep
    var stepNumber: Int
    var stepCount: Int
    var targetRect: CGRect?
    var containerSize: CGSize
    var theme: JanusTheme

    var body: some View {
        ZStack(alignment: .bottom) {
            if let targetRect {
                HighlightRing(rect: targetRect, theme: theme)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: targetRect)
            }

            CoachCard(step: step, stepNumber: stepNumber, stepCount: stepCount, theme: theme)
                .frame(width: min(containerSize.width * 0.92, theme.s(460)))
                .padding(.bottom, 28)
                .transition(
                    reduceMotion
                        ? .opacity
                        : .opacity.combined(with: .offset(y: 18)).combined(with: .scale(scale: 0.97))
                )
        }
        .frame(width: containerSize.width, height: containerSize.height, alignment: .bottom)
        .animation(.janus(0.3), value: step.id)
    }
}

/// `box-shadow: 0 0 0 3px accent, 0 0 0 9px accent@22%` around the target region.
private struct HighlightRing: View {
    var rect: CGRect
    var theme: JanusTheme

    var body: some View {
        let radius = min(18, rect.height / 2)
        ZStack {
            RoundedRectangle(cornerRadius: radius + 6, style: .continuous)
                .stroke(theme.accent.opacity(0.22), lineWidth: 6)
                .frame(width: rect.width + 12, height: rect.height + 12)
            RoundedRectangle(cornerRadius: radius + 1.5, style: .continuous)
                .stroke(theme.accent, lineWidth: 3)
                .frame(width: rect.width + 3, height: rect.height + 3)
        }
        .position(x: rect.midX, y: rect.midY)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct CoachCard: View {
    @EnvironmentObject private var onboarding: OnboardingCoordinator
    var step: OnboardingStep
    var stepNumber: Int
    var stepCount: Int
    var theme: JanusTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Step \(stepNumber) of \(stepCount)")
                    .font(theme.font(.xs, .bold))
                    .janusTracking(0.04, size: theme.size(.xs))
                    .foregroundStyle(theme.accent)
                Spacer(minLength: 8)
                Button("Skip tour") {
                    onboarding.confirmPermanentDismiss()
                }
                .buttonStyle(.plain)
                .font(theme.font(.xs, .emphasized))
                .foregroundStyle(theme.muted)
                .help("Stop the tour. Restart it any time from Help › Onboarding Tour.")
            }

            Text(step.title)
                .font(theme.font(.xl, .bold))
                .janusTracking(-0.01, size: theme.size(.xl))
                .foregroundStyle(theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            Text(step.body)
                .font(theme.font(.m))
                .janusLineHeight(1.5, size: theme.size(.m))
                .foregroundStyle(theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)

            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    ForEach(0..<stepCount, id: \.self) { index in
                        Capsule(style: .continuous)
                            .fill(index < stepNumber ? theme.accent : theme.line)
                            .frame(width: index == stepNumber - 1 ? 20 : 7, height: 7)
                    }
                }
                .animation(.easeOut(duration: 0.25), value: stepNumber)
                .accessibilityHidden(true)

                Spacer(minLength: 8)

                Button("Back") {
                    onboarding.back()
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .surface, textStyle: .s, weight: .semibold, horizontalPadding: 16, verticalPadding: 8))
                .opacity(onboarding.canGoBack ? 1 : 0.4)
                .disabled(!onboarding.canGoBack)

                Button(stepNumber == stepCount ? "Get Started" : "Next") {
                    onboarding.next()
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .s, weight: .emphasized, horizontalPadding: 18, verticalPadding: 8))
            }
            .padding(.top, 16)
        }
        .padding(.vertical, 21)
        .padding(.horizontal, 23)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(theme.sheet)
                RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(theme.tintLine, lineWidth: 1)
            }
            .janusShadow(theme.shadow, y: 30, blur: 80)
        }
        .help(step.learnMoreText)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Janus onboarding tour, step \(stepNumber) of \(stepCount): \(step.title)")
    }
}

private extension OnboardingTourOverlayModifier {
    func shouldRender(step: OnboardingStep) -> Bool {
        guard let allowedTargets else { return true }
        return allowedTargets.contains(step.target)
    }

    func resolvedAnchor(
        for target: OnboardingTarget,
        anchors: [OnboardingTarget: Anchor<CGRect>]
    ) -> Anchor<CGRect>? {
        anchors[target] ?? target.fallbackTarget.flatMap { anchors[$0] }
    }
}

private extension OnboardingTarget {
    /// Welcome and finish steps have no single target, so they show only the card.
    var showsRing: Bool {
        self != .welcome && self != .finish
    }

    var fallbackTarget: OnboardingTarget? {
        switch self {
        case .search, .newSnippet:
            return .toolbar
        case .insertionMode, .wysiwygEditor:
            return .editor
        case .tags, .appScope, .packageTrust, .snippetTest:
            return .editor
        default:
            return nil
        }
    }
}

private extension OnboardingStep {
    var learnMoreText: String {
        switch id {
        case "welcome":
            return "Use Janus when you want reusable text, rich content, forms, or reviewed actions available across apps without losing local control of your library."
        case "main-layout":
            return "Most daily work starts by filtering on the left, choosing a snippet in the list, editing content in the center, and tuning triggers or trust in the inspector."
        case "search-filtering":
            return "Search is useful for finding snippets by the words you remember, the trigger you type, a package name, or the team channel where the snippet came from."
        case "create-snippets":
            return "Create snippets for replies, links, status updates, commands you review carefully, or any phrase you type often enough that a trigger would save time."
        case "insertion-modes":
            return "Choose Plain for universal compatibility, Markdown for structured writing, Rich when formatting matters, and Action only when automation has been reviewed."
        case "wysiwyg-editing":
            return "Use the formatting controls when you want bold text, lists, or rich output without remembering Markdown syntax while editing a snippet."
        case "triggers":
            return "Use short prefix triggers for common snippets, exact triggers for deliberate phrases, and regex triggers for advanced matching that should be tested carefully."
        case "tags-organization":
            return "Folders are best for a snippet's primary home. Tags are better for cross-cutting labels; drag snippets onto a tag to add it, or use the right-click menu for add and remove."
        case "app-scope":
            return "Scope rules are useful when the same trigger should mean different things in different apps, or when a snippet should never expand outside a trusted workflow."
        case "trust-package-safety":
            return "Trust keeps imported packages and action snippets from silently doing work. Review provenance and capabilities before enabling anything dynamic."
        case "test-harness":
            return "Use the harness before trusting a complex snippet, especially one with variables, forms, rich paste, app scope rules, or action output."
        case "import-espanso":
            return "Import is helpful when migrating existing Espanso libraries or evaluating team/shared packages. Preview first to catch warnings and review-required actions."
        case "library-health":
            return "Library Health is the maintenance hub: review conflicts, stale snippets, failed expansions, usage trends, suggestions, and team review workflows here."
        case "quick-insert":
            return "Quick Insert is best when you remember what a snippet does but not its trigger, or when you want to insert a trusted snippet without browsing the library."
        case "transform-selection":
            return "Use transforms to clean up selected text in another app: quote it, wrap it, normalize dates, format JSON, sort lines, or apply another deterministic edit."
        case "ai-drafting":
            return "AI Drafting is for starting points: draft a new snippet, rewrite selected text, summarize text, generate variants, or suggest triggers before you review and save."
        case "expansion-controls":
            return "Pause expansion when testing, presenting, or typing sensitive content. Diagnostics help explain why a trigger did or did not expand."
        case "settings":
            return "Settings is where you tune global behavior: trigger prefix, permissions, rich paste, sync, appearance, channels, packages, trust policy, and AI provider setup."
        case "menu-bar-keyboard":
            return "Use menu bar and keyboard paths when Janus is not frontmost. They are designed for quick access to insertion, transforms, AI drafting, sync, and pause/resume."
        case "finish":
            return "When something feels confusing later, reopen this tour from Help, then use Library Health and Diagnostics to inspect what Janus is doing."
        default:
            return body
        }
    }
}

#if canImport(PreviewsMacros)
#Preview("Onboarding overlay") {
    let library = SampleLibrary.make()
    let store = JanusStore(library: library)
    let coordinator = OnboardingCoordinator()
    coordinator.startManualTour()

    return ContentView()
        .environmentObject(store)
        .environmentObject(coordinator)
        .frame(width: 1180, height: 760)
}
#endif
