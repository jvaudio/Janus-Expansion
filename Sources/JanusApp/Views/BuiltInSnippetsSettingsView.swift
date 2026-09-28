import Foundation
import JanusCore
import SwiftUI

struct BuiltInSnippetsSettingsView: View {
    @EnvironmentObject private var store: JanusStore
    @State private var dateFormatDraft = ""
    @State private var timeFormatDraft = ""
    @State private var triggerDrafts: [BuiltInSnippetKind: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Built-in snippets")
                    .font(.headline)
                Text("Choose how dates and times appear, then customize the shortcut for each snippet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 0) {
                formatRow(
                    title: "Date format",
                    format: store.library.manifest.settings.builtInDateFormat,
                    presets: BuiltInSnippetCatalog.dateFormatPresets,
                    update: store.updateBuiltInDateFormat
                )
                Divider()
                formatRow(
                    title: "Time format",
                    format: store.library.manifest.settings.builtInTimeFormat,
                    presets: BuiltInSnippetCatalog.timeFormatPresets,
                    update: store.updateBuiltInTimeFormat
                )
            }
            .background(.quaternary.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))

            VStack(spacing: 0) {
                ForEach(Array(BuiltInSnippetKind.allCases.enumerated()), id: \.element) { index, kind in
                    triggerRow(kind)
                    if index < BuiltInSnippetKind.allCases.count - 1 {
                        Divider().padding(.leading, 132)
                    }
                }
            }
            .background(.quaternary.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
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
    }

    private func formatRow(title: String, format: String, presets: [String], update: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .frame(width: 112, alignment: .leading)
                Picker(title, selection: Binding(
                    get: { presets.contains(format) ? format : "Custom" },
                    set: {
                        guard $0 != "Custom" else { return }
                        if title == "Date format" { dateFormatDraft = $0 } else { timeFormatDraft = $0 }
                        update($0)
                    }
                )) {
                    ForEach(presets, id: \.self) { preset in
                        Text("\(preview(for: preset))  —  \(preset)").tag(preset)
                    }
                    Divider()
                    Text("Custom…").tag("Custom")
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)
            }

            HStack {
                Text("Pattern")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 112, alignment: .leading)
                TextField("Unicode date format", text: Binding(
                    get: { title == "Date format" ? dateFormatDraft : timeFormatDraft },
                    set: { value in
                        if title == "Date format" { dateFormatDraft = value } else { timeFormatDraft = value }
                        if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { update(value) }
                    }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                Text(preview(for: format))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 120, alignment: .trailing)
            }
        }
        .padding(12)
    }

    @ViewBuilder
    private func triggerRow(_ kind: BuiltInSnippetKind) -> some View {
        if let snippet = store.library.snippets.first(where: { $0.builtInKind == kind }),
           let trigger = snippet.triggers.first {
            let effective = CompiledSnippetMatcher.effectiveTrigger(
                trigger,
                defaultPrefix: store.library.manifest.settings.defaultPrefix
            )
            HStack(spacing: 12) {
                Text(BuiltInSnippetCatalog.title(for: kind))
                    .frame(width: 112, alignment: .leading)
                TextField("Shortcut", text: Binding(
                    get: { triggerDrafts[kind] ?? effective },
                    set: { value in
                        triggerDrafts[kind] = value
                        if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            store.updateBuiltInTrigger(kind, value: value)
                        }
                    }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .frame(width: 180)
                Spacer()
                if hasCollision(for: snippet, effectiveTrigger: effective) {
                    Label("Conflict", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Text(preview(for: kind))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
    }

    private func hasCollision(for snippet: Snippet, effectiveTrigger: String) -> Bool {
        store.library.snippets.contains { candidate in
            candidate.id != snippet.id && candidate.triggers.contains {
                CompiledSnippetMatcher.effectiveTrigger(
                    $0,
                    defaultPrefix: store.library.manifest.settings.defaultPrefix
                ) == effectiveTrigger
            }
        }
    }

    private func preview(for kind: BuiltInSnippetKind) -> String {
        guard let snippet = store.library.snippets.first(where: { $0.builtInKind == kind }) else { return "" }
        return ExpansionRenderer.render(
            snippet: snippet,
            context: ExpansionContext(currentDate: Date(), localeIdentifier: Locale.current.identifier)
        ).text
    }

    private func preview(for format: String) -> String {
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
