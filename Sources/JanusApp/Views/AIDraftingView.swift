import JanusCore
import SwiftUI

/// AI Drafting: drafts are created on request, stored separately, and always reviewed.
struct AIDraftingView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var entranceStamp = Date()

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
        let settings = store.library.manifest.settings.aiAssistance

        VStack(spacing: 0) {
            SheetHeader(
                systemImage: "sparkle",
                title: "AI Drafting",
                subtitle: "Drafts are stored separately and always require your review.",
                theme: theme
            )

            HuggingScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    statusBanner(settings: settings, theme: theme)

                    CapsuleSegmented(
                        options: AIDraftKind.allCases.map { SegmentOption(value: $0, label: $0.label) },
                        selection: $store.aiDraftKind,
                        theme: theme,
                        segmentHorizontalPadding: 15,
                        accessibilityLabel: "Draft type"
                    )

                    SheetTextField(
                        label: nil,
                        placeholder: "Prompt",
                        text: $store.aiDraftPrompt,
                        theme: theme,
                        verticalPadding: 12,
                        horizontalPadding: 16,
                        cornerRadius: 14
                    )

                    SheetTextArea(
                        text: $store.aiDraftInput,
                        placeholder: "Source text or notes (optional)",
                        theme: theme,
                        minHeight: theme.s(90)
                    )

                    HStack(spacing: 10) {
                        Text(store.aiDraftStatus)
                            .font(theme.font(.xs))
                            .foregroundStyle(theme.muted)
                            .lineLimit(2)
                        Spacer(minLength: 8)
                        if store.isCreatingAIDraft {
                            Button("Cancel") {
                                store.cancelAIDraftGeneration()
                            }
                            .buttonStyle(PillButtonStyle(theme: theme, kind: .surface, textStyle: .m, weight: .semibold, horizontalPadding: 18, verticalPadding: 9))
                        }
                        Button {
                            store.createAIDraft()
                        } label: {
                            HStack(spacing: 8) {
                                if store.isCreatingAIDraft {
                                    ProgressView()
                                        .controlSize(.small)
                                        .tint(theme.onAccent)
                                } else {
                                    Text("✦")
                                }
                                Text("Create Review Draft")
                            }
                        }
                        .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .m, weight: .emphasized, horizontalPadding: 18, verticalPadding: 9))
                        .disabled(!settings.isConfigured || store.isCreatingAIDraft)
                    }

                    Rectangle().fill(theme.line).frame(height: 1)

                    if store.pendingAIDrafts.isEmpty {
                        Text("No drafts awaiting review.")
                            .font(theme.font(.m))
                            .foregroundStyle(theme.muted)
                            .frame(maxWidth: .infinity)
                            .padding(26)
                    } else {
                        ForEach(Array(store.pendingAIDrafts.enumerated()), id: \.element.id) { index, draft in
                            AIDraftCard(draft: draft, theme: theme)
                                .janusEntrance(.draft, index: index, stamp: entranceStamp)
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 20)
            }
        }
        .onboardingAnchor(.aiDrafting)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("AI Drafting")
        .onChange(of: store.pendingAIDrafts.map(\.id)) { _, _ in
            entranceStamp = Date()
        }
        .onDisappear {
            store.cancelAIDraftGeneration()
        }
    }

    private func statusBanner(settings: AIAssistanceSettings, theme: JanusTheme) -> some View {
        let isReady = settings.isEnabled && settings.isConfigured
        let color = isReady ? theme.ok : theme.warn
        return HStack(spacing: 10) {
            Image(systemName: isReady ? "checkmark.circle" : "exclamationmark.triangle")
                .font(.system(size: 13.5, weight: .semibold))
            Text(statusText(settings))
                .font(theme.font(.s, .semibold))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(color)
        .padding(.vertical, 11)
        .padding(.horizontal, 14)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func statusText(_ settings: AIAssistanceSettings) -> String {
        if !settings.isEnabled {
            return "AI assistance is off. Enable and configure a provider in Settings."
        }
        if settings.isConfigured {
            if settings.usesAppleFoundationModels {
                return store.aiProviderAvailabilityDescription + " Drafts still require review before save or insert."
            }
            return "Provider configured · \(settings.providerName) \(settings.modelName). Drafts still require review before save or insert."
        }
        return "Provider setup is incomplete. No AI draft can be created yet."
    }
}

private struct AIDraftCard: View {
    @EnvironmentObject private var store: JanusStore
    var draft: AIDraftRecord
    var theme: JanusTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("✦ \(draft.kind.label)")
                    .font(theme.font(.xs, .emphasized))
                    .foregroundStyle(theme.accent)
                Spacer(minLength: 8)
                StatusCapsule(label: draft.status.label, color: theme.warn, theme: theme, fillOpacity: 0.14)
            }

            Text(draft.generatedTitle)
                .font(theme.font(.l, .bold))
                .padding(.top, 8)

            Text(draft.generatedMarkdown)
                .font(theme.font(.m))
                .janusLineHeight(1.55, size: theme.size(.m))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)

            if !draft.suggestedTriggers.isEmpty {
                FlowLayout(spacing: 6, rowSpacing: 6) {
                    ForEach(draft.suggestedTriggers, id: \.self) { trigger in
                        Keycap(text: trigger, size: .s, theme: theme)
                    }
                }
                .padding(.top, 10)
            }

            HStack(spacing: 8) {
                Text("\(draft.providerName) · \(draft.modelName)")
                    .font(theme.font(.xs))
                    .foregroundStyle(theme.faint)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button("Dismiss") {
                    store.dismissAIDraft(draft.id)
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .text(theme.bad), textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 7))
                Button("Insert") {
                    store.insertAIDraft(draft.id)
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 7))
                Button("Save Snippet") {
                    store.saveAIDraftAsSnippet(draft.id)
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .s, weight: .emphasized, horizontalPadding: 16, verticalPadding: 7))
            }
            .padding(.top, 14)
        }
        .padding(.vertical, 17)
        .padding(.horizontal, 19)
        .janusSurface(theme.surface, cornerRadius: 18, border: theme.line)
    }
}
