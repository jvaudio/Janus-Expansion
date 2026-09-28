import JanusCore
import SwiftUI

struct AIDraftingView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
        let settings = store.library.manifest.settings.aiAssistance

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("AI Drafting", systemImage: "sparkles")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Close") {
                    dismiss()
                }
            }

            Label(statusText(settings), systemImage: settings.isConfigured ? "checkmark.circle" : "exclamationmark.triangle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(settings.isConfigured ? .green : .orange)

            Picker("Draft type", selection: $store.aiDraftKind) {
                ForEach(AIDraftKind.allCases, id: \.self) { kind in
                    Text(kind.label).tag(kind)
                }
            }
            .pickerStyle(.segmented)

            TextField("Prompt", text: $store.aiDraftPrompt)
                .textFieldStyle(.roundedBorder)

            TextEditor(text: $store.aiDraftInput)
                .font(.system(.body, design: .default))
                .frame(minHeight: 110)
                .background(theme.elevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(theme.border, lineWidth: 1)
                }

            HStack {
                Text(store.aiDraftStatus)
                    .font(.caption)
                    .foregroundStyle(theme.mutedText)
                Spacer()
                if store.isCreatingAIDraft {
                    Button("Cancel") {
                        store.cancelAIDraftGeneration()
                    }
                }
                Button {
                    store.createAIDraft()
                } label: {
                    if store.isCreatingAIDraft {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("Create Review Draft", systemImage: "sparkles")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!settings.isConfigured || store.isCreatingAIDraft)
            }

            Divider()

            if store.pendingAIDrafts.isEmpty {
                ContentUnavailableView("No Drafts Awaiting Review", systemImage: "doc.text.magnifyingglass", description: Text("Create a draft, review the output, then save or insert explicitly."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(store.pendingAIDrafts) { draft in
                    AIDraftRow(draft: draft, theme: theme) {
                        store.saveAIDraftAsSnippet(draft.id)
                    } insert: {
                        store.insertAIDraft(draft.id)
                    } dismiss: {
                        store.dismissAIDraft(draft.id)
                    }
                }
                .listStyle(.inset)
            }
        }
        .padding(18)
        .frame(width: 720, height: 640)
        .onboardingAnchor(.aiDrafting)
        .accessibilityLabel("AI Drafting sheet")
        .onDisappear {
            store.cancelAIDraftGeneration()
        }
    }

    private func statusText(_ settings: AIAssistanceSettings) -> String {
        if !settings.isEnabled {
            return "AI assistance is off. Enable and configure a provider in Settings."
        }
        if settings.isConfigured {
            if settings.usesAppleFoundationModels {
                return store.aiProviderAvailabilityDescription + " Drafts still require review before save or insert."
            }
            return "Provider configured. Drafts still require review before save or insert."
        }
        return "Provider setup is incomplete. No AI draft can be created yet."
    }
}

private struct AIDraftRow: View {
    var draft: AIDraftRecord
    var theme: JanusTheme
    var save: () -> Void
    var insert: () -> Void
    var dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(draft.kind.label, systemImage: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.blue)
                Spacer()
                Text(draft.status.label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
            }

            Text(draft.generatedTitle)
                .font(.headline)

            Text(draft.generatedMarkdown)
                .font(.callout)
                .lineLimit(5)

            if !draft.suggestedTriggers.isEmpty {
                HStack(spacing: 6) {
                    ForEach(draft.suggestedTriggers, id: \.self) { trigger in
                        Text(trigger)
                            .font(.caption.monospaced().weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(theme.selected, in: Capsule())
                    }
                }
            }

            Text("\(draft.providerName) · \(draft.modelName)")
                .font(.caption)
                .foregroundStyle(theme.mutedText)

            HStack {
                Button("Dismiss", role: .destructive) {
                    dismiss()
                }
                Spacer()
                Button("Insert") {
                    insert()
                }
                Button("Save Snippet") {
                    save()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.vertical, 6)
    }
}
