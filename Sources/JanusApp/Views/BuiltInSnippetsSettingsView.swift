import Foundation
import JanusCore
import SwiftUI

/// The "Built-in snippets" group: date and time patterns with live previews, then each
/// built-in trigger as an editable keycap beside its current output.
struct BuiltInSnippetsSettingsView: View {
    @EnvironmentObject private var store: JanusStore
    var theme: JanusTheme
    @State private var dateFormatDraft = ""
    @State private var timeFormatDraft = ""
    @State private var triggerDrafts: [BuiltInSnippetKind: String] = [:]

    var body: some View {
        SettingsGroup(title: "Built-in snippets", theme: theme) {
            formatRow(
                title: "Date format",
                draft: $dateFormatDraft,
                format: store.library.manifest.settings.builtInDateFormat,
                presets: BuiltInSnippetCatalog.dateFormatPresets,
                update: store.updateBuiltInDateFormat
            )
            formatRow(
                title: "Time format",
                draft: $timeFormatDraft,
                format: store.library.manifest.settings.builtInTimeFormat,
                presets: BuiltInSnippetCatalog.timeFormatPresets,
                update: store.updateBuiltInTimeFormat
            )
            ForEach(BuiltInSnippetKind.allCases) { kind in
                triggerRow(kind)
            }
        }
        .contextMenu {
            Button("Restore Built-in Defaults") {
                store.restoreBuiltInSnippetDefaults()
                loadDrafts()
            }
        }
        .onAppear(perform: loadDrafts)
        .onChange(of: store.library.manifest.settings.builtInDateFormat) { _, value in
            dateFormatDraft = value
        }
        .onChange(of: store.library.manifest.settings.builtInTimeFormat) { _, value in
            timeFormatDraft = value
        }
        .onChange(of: store.library.snippets) { _, _ in
            loadTriggerDrafts()
        }
        .onChange(of: store.library.manifest.settings.defaultPrefix) { _, _ in
            loadTriggerDrafts()
        }
    }

    /// Label, pattern input, and the formatted current date. Presets are in the input's context menu.
    private func formatRow(
        title: String,
        draft: Binding<String>,
        format: String,
        presets: [String],
        update: @escaping (String) -> Void
    ) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text(title)
                    .janusFont(theme, .m)
                    .lineLimit(1)
                    .frame(width: theme.s(120), alignment: .leading)
                SettingsTextInput(
                    text: Binding(
                        get: { draft.wrappedValue },
                        set: { value in
                            draft.wrappedValue = value
                            if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                update(value)
                            }
                        }
                    ),
                    placeholder: "Unicode date pattern",
                    theme: theme,
                    accessibilityLabel: title
                )
                .frame(minWidth: 140, maxWidth: .infinity)
                .contextMenu {
                    ForEach(presets, id: \.self) { preset in
                        Button("\(preview(forFormat: preset))  —  \(preset)") {
                            draft.wrappedValue = preset
                            update(preset)
                        }
                    }
                }
                .help("Unicode date pattern. Right-click for presets.")
                Text(preview(forFormat: format))
                    .janusFont(theme, .s)
                    .foregroundStyle(theme.muted)
                    .lineLimit(1)
                    .frame(minWidth: theme.s(140), alignment: .trailing)
            }
            .padding(.vertical, 13)
            .padding(.horizontal, 18)
            SettingsRowRule(theme: theme)
        }
    }

    @ViewBuilder
    private func triggerRow(_ kind: BuiltInSnippetKind) -> some View {
        if let snippet = store.library.snippets.first(where: { $0.builtInKind == kind }),
           let trigger = snippet.triggers.first {
            let effective = CompiledSnippetMatcher.effectiveTrigger(
                trigger,
                defaultPrefix: store.library.manifest.settings.defaultPrefix
            )
            VStack(spacing: 0) {
                SettingsRowRule(theme: theme)
                HStack(spacing: 14) {
                    Text(label(for: kind))
                        .janusFont(theme, .m)
                        .lineLimit(1)
                        .frame(width: theme.s(120), alignment: .leading)
                    KeycapTextField(
                        text: Binding(
                            get: { triggerDrafts[kind] ?? effective },
                            set: { value in
                                triggerDrafts[kind] = value
                                if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    store.updateBuiltInTrigger(kind, value: value)
                                }
                            }
                        ),
                        theme: theme,
                        accessibilityLabel: "\(label(for: kind)) trigger"
                    )
                    Spacer(minLength: 8)
                    if let conflict = conflictDescription(for: snippet, effectiveTrigger: effective) {
                        Text(conflict)
                            .janusFont(theme, .s, .emphasized)
                            .foregroundStyle(theme.warn)
                            .lineLimit(1)
                    } else {
                        Text(preview(for: snippet))
                            .janusFont(theme, .s)
                            .foregroundStyle(theme.muted)
                            .lineLimit(1)
                    }
                }
                .padding(.vertical, 11)
                .padding(.horizontal, 18)
            }
        }
    }

    private func label(for kind: BuiltInSnippetKind) -> String {
        switch kind {
        case .date: "Today’s date"
        case .time: "Current time"
        default: BuiltInSnippetCatalog.title(for: kind)
        }
    }

    /// "Conflict with …": the other snippet's shared channel, or its title when it is personal.
    private func conflictDescription(for snippet: Snippet, effectiveTrigger: String) -> String? {
        let defaultPrefix = store.library.manifest.settings.defaultPrefix
        guard let other = store.library.snippets.first(where: { candidate in
            candidate.id != snippet.id && candidate.triggers.contains {
                CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: defaultPrefix) == effectiveTrigger
            }
        }) else {
            return nil
        }

        let channelID = LibraryChannelService.channelID(for: other)
        if channelID != LibraryChannelService.personalChannelID,
           let channel = store.library.manifest.channels.first(where: { $0.id == channelID }) {
            return "Conflict with \(channel.name)"
        }
        return "Conflict with \(other.title)"
    }

    private func preview(for snippet: Snippet) -> String {
        SnippetDisplay.singleLine(ExpansionRenderer.render(
            snippet: snippet,
            context: ExpansionContext(currentDate: Date(), localeIdentifier: Locale.current.identifier)
        ).text)
    }

    private func preview(forFormat format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.calendar = Calendar.current
        formatter.dateFormat = format
        return formatter.string(from: Date())
    }

    private func loadDrafts() {
        dateFormatDraft = store.library.manifest.settings.builtInDateFormat
        timeFormatDraft = store.library.manifest.settings.builtInTimeFormat
        loadTriggerDrafts()
    }

    private func loadTriggerDrafts() {
        triggerDrafts = Dictionary(BuiltInSnippetKind.allCases.compactMap { kind in
            guard let snippet = store.library.snippets.first(where: { $0.builtInKind == kind }),
                  let trigger = snippet.triggers.first
            else { return nil }
            return (kind, CompiledSnippetMatcher.effectiveTrigger(
                trigger,
                defaultPrefix: store.library.manifest.settings.defaultPrefix
            ))
        }, uniquingKeysWith: { first, _ in first })
    }
}
