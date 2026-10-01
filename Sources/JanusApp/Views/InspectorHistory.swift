import JanusCore
import SwiftUI

/// Inspector → History: the latest changes and a link to History & Recovery.
struct HistoryInspectorGroup: View {
    @EnvironmentObject private var store: JanusStore
    var snippet: Snippet
    var theme: JanusTheme

    var body: some View {
        HistoryInspectorGroupContent(history: store.history, snippet: snippet, theme: theme)
    }
}

private struct HistoryInspectorGroupContent: View {
    @EnvironmentObject private var store: JanusStore
    @ObservedObject var history: LibraryHistoryStore
    var snippet: Snippet
    var theme: JanusTheme

    var body: some View {
        let versions = history.versions(for: snippet.id)
        let now = Date()

        InsetGroup(title: "History", theme: theme, titleSpacing: 6) {
            Text(HistoryFormatting.count(versions.count, "version"))
                .janusFont(theme, .xs)
                .foregroundStyle(theme.faint)
                .lineLimit(1)
                .fixedSize()
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                if versions.isEmpty {
                    Text("No changes recorded yet. Janus saves a version each time this snippet changes.")
                        .janusFont(theme, .xs, lineHeight: 1.45)
                        .foregroundStyle(theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 6)
                } else {
                    ForEach(Array(versions.prefix(3).enumerated()), id: \.element.id) { index, version in
                        HStack(spacing: 10) {
                            Circle()
                                .fill(dotColor(version, isLatest: index == 0))
                                .frame(width: 8, height: 8)
                            Text(version.summary)
                                .janusFont(theme, .s)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(HistoryFormatting.compactVersionTime(version.date, now: now))
                                .janusFont(theme, .xs)
                                .foregroundStyle(theme.faint)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .padding(.vertical, 6)
                        .accessibilityElement(children: .combine)
                    }
                }

                Button("View History & Restore") {
                    store.showHistory(tab: .versions, snippetID: snippet.id)
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .outline, textStyle: .xs, weight: .emphasized, horizontalPadding: 10, verticalPadding: 7, fillsWidth: true))
                .padding(.top, 8)
            }
        }
    }

    private func dotColor(_ version: SnippetVersion, isLatest: Bool) -> Color {
        switch version.change {
        case .synced: theme.info
        case .created: theme.ok
        case .edited, .restored: isLatest ? theme.accent : theme.muted
        }
    }
}
