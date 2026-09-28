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
        allowedTargets: Set<OnboardingTarget>? = nil,
        openTarget: (() -> Void)? = nil
    ) -> some View {
        modifier(OnboardingTourOverlayModifier(theme: theme, allowedTargets: allowedTargets, openTarget: openTarget))
    }
}

private struct OnboardingTourOverlayModifier: ViewModifier {
    @EnvironmentObject private var onboarding: OnboardingCoordinator
    var theme: JanusTheme
    var allowedTargets: Set<OnboardingTarget>?
    var openTarget: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .overlayPreferenceValue(OnboardingAnchorPreferenceKey.self) { anchors in
                GeometryReader { proxy in
                    if onboarding.isActive, let step = onboarding.currentStep {
                        if shouldRender(step: step) {
                            let rect = resolvedAnchor(for: step.target, anchors: anchors).map { proxy[$0] }
                            OnboardingTourOverlay(
                                step: step,
                                stepNumber: (onboarding.currentStepIndex ?? 0) + 1,
                                stepCount: onboarding.stepCount,
                                targetRect: rect,
                                containerSize: proxy.size,
                                theme: theme,
                                openTarget: openTarget
                            )
                            .environmentObject(onboarding)
                        }
                    }
                }
            }
    }
}

private struct OnboardingTourOverlay: View {
    @EnvironmentObject private var onboarding: OnboardingCoordinator
    @State private var isLearnMorePresented = false
    var step: OnboardingStep
    var stepNumber: Int
    var stepCount: Int
    var targetRect: CGRect?
    var containerSize: CGSize
    var theme: JanusTheme
    var openTarget: (() -> Void)?

    var body: some View {
        ZStack {
            Color.black.opacity(0.46)
                .ignoresSafeArea()

            if let targetRect, !isCenteredStep {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(theme.accent, lineWidth: 2)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.white.opacity(0.05))
                    )
                    .frame(width: max(targetRect.width + 10, 42), height: max(targetRect.height + 10, 34))
                    .position(x: targetRect.midX, y: targetRect.midY)
                    .shadow(color: theme.accent.opacity(0.45), radius: 14)
                    .allowsHitTesting(false)
            }

            calloutCard
                .frame(width: cardWidth)
                .position(cardPosition)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Janus onboarding tour")
    }

    private var calloutCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Step \(stepNumber) of \(stepCount)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.mutedText)
                Spacer()
                HStack(spacing: 6) {
                    Text(step.target.rawValue.replacingOccurrences(of: "-", with: " "))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(theme.selected, in: Capsule())
                        .foregroundStyle(theme.accent)

                    Button {
                        isLearnMorePresented.toggle()
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.accent)
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                    .help("Learn More")
                    .onHover { isHovering in
                        isLearnMorePresented = isHovering
                    }
                    .accessibilityLabel("Learn More")
                }
            }
            .overlay(alignment: .topTrailing) {
                if isLearnMorePresented {
                    learnMorePanel
                        .offset(y: 28)
                        .zIndex(3)
                }
            }
            .zIndex(5)

            VStack(alignment: .leading, spacing: 8) {
                Text(step.title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(step.body)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ProgressView(value: Double(stepNumber), total: Double(stepCount))
                .tint(theme.accent)

            Button {
                openTarget?()
            } label: {
                Label("Open This Step", systemImage: targetRect == nil ? "arrow.up.forward.app" : "scope")
            }
            .tourButtonStyle()
            .frame(maxWidth: .infinity, alignment: .trailing)
            .disabled(openTarget == nil)
            .help(targetRect == nil ? "Open the app area for this step" : "Refocus and highlight this step")

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    permanentDismissToggle
                    Spacer(minLength: 10)
                    navigationButtons
                }

                VStack(alignment: .leading, spacing: 12) {
                    permanentDismissToggle
                    navigationButtons
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(targetRect == nil ? theme.accent : theme.border, lineWidth: targetRect == nil ? 2 : 1)
        }
        .shadow(color: Color.black.opacity(0.25), radius: 28, x: 0, y: 12)
    }

    private var permanentDismissToggle: some View {
        Toggle(isOn: Binding(
            get: { false },
            set: { isChecked in
                if isChecked {
                    onboarding.confirmPermanentDismiss()
                }
            }
        )) {
            Text("Dismiss permanently")
                .font(.caption)
                .lineLimit(1)
        }
        .toggleStyle(.checkbox)
        .help("Stop showing this tour automatically. You can restart it from Help > Onboarding Tour.")
        .accessibilityLabel("Dismiss permanently")
    }

    private var navigationButtons: some View {
        HStack(spacing: 10) {
            Button("Back") {
                onboarding.back()
            }
            .disabled(!onboarding.canGoBack)

            Button("Skip Step") {
                onboarding.skipStep()
            }

            Button("Dismiss Temporarily") {
                onboarding.dismissTemporarily()
            }

            Button(stepNumber == stepCount ? "Finish" : "Next") {
                onboarding.next()
            }
            .tourButtonStyle(prominent: true)
            .tint(theme.accent)
        }
        .fixedSize(horizontal: true, vertical: false)
        .tourButtonStyle()
    }

    private var learnMorePanel: some View {
        Text(step.learnMoreText)
            .font(.caption)
            .foregroundStyle(Color.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(10)
            .frame(width: 300, alignment: .leading)
            .background(theme.elevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(theme.accent, lineWidth: 1)
            }
            .shadow(color: Color.black.opacity(0.20), radius: 14, x: 0, y: 6)
    }

    private var cardWidth: CGFloat {
        let preferredWidth = 560 + max(0, theme.uiFontSize - UIFontSizeValidator.defaultSize) * 24
        return min(preferredWidth, max(360, containerSize.width - 48))
    }

    private var isCenteredStep: Bool {
        step.target == .welcome || step.target == .finish
    }

    private var centerPosition: CGPoint {
        CGPoint(x: containerSize.width / 2, y: containerSize.height / 2)
    }

    private var cardPosition: CGPoint {
        guard let targetRect, !isCenteredStep else {
            return centerPosition
        }

        let horizontalMargin: CGFloat = 24
        let verticalMargin: CGFloat = 24
        let estimatedCardHeight: CGFloat = 286
        let x = clamp(targetRect.midX, min: cardWidth / 2 + horizontalMargin, max: containerSize.width - cardWidth / 2 - horizontalMargin)
        let belowY = targetRect.maxY + estimatedCardHeight / 2 + 18
        let aboveY = targetRect.minY - estimatedCardHeight / 2 - 18

        if belowY < containerSize.height - verticalMargin {
            return CGPoint(x: x, y: belowY)
        }

        if aboveY > verticalMargin {
            return CGPoint(x: x, y: aboveY)
        }

        return centerPosition
    }

    private func clamp(_ value: CGFloat, min: CGFloat, max: CGFloat) -> CGFloat {
        Swift.max(min, Swift.min(value, max))
    }
}

private extension View {
    @ViewBuilder
    func tourButtonStyle(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                buttonStyle(.glassProminent)
            } else {
                buttonStyle(.glass)
            }
        } else if prominent {
            buttonStyle(.borderedProminent)
        } else {
            buttonStyle(.bordered)
        }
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
            return "Settings is where you tune global behavior: trigger prefix, permissions, rich paste, sync, theme, channels, packages, trust policy, and AI provider setup."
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
