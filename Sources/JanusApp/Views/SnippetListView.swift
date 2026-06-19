import JanusCore
import SwiftUI

struct SnippetListView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)

        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(selectedFolderName)
                    .font(.headline.weight(.semibold))
                Text("\(store.visibleSnippets.count) items")
                    .font(.caption)
                    .foregroundStyle(theme.subtleText)
                Spacer()
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.caption)
                    .foregroundStyle(theme.subtleText)
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 10)

            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(store.visibleSnippets) { snippet in
                        SnippetCard(
                            snippet: snippet,
                            isSelected: store.selectedSnippetID == snippet.id,
                            theme: theme,
                            folderName: folderName(for: snippet),
                            tagColors: tagColors(for: snippet),
                            defaultPrefix: store.library.manifest.settings.defaultPrefix
                        ) {
                            store.selectedSnippetID = snippet.id
                        }
                        .draggable("snippet:\(snippet.id.uuidString)")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
            }
            .scrollContentBackground(.hidden)
        }
        .background(theme.background)
        .accessibilityLabel("Snippet list")
        .safeAreaInset(edge: .bottom) {
            ConflictStrip(report: store.conflictReport, theme: theme)
        }
    }

    private var selectedFolderName: String {
        if let selectedPackageID = store.selectedPackageID,
           let package = store.library.manifest.packages.first(where: { $0.id == selectedPackageID }) {
            return package.title
        }

        if let channel = store.selectedChannel {
            return channel.name
        }

        guard let selectedFolderID = store.selectedFolderID,
              let folder = store.library.manifest.folders.first(where: { $0.id == selectedFolderID })
        else {
            return "All Snippets"
        }
        return folder.name
    }

    private func folderName(for snippet: Snippet) -> String {
        guard let folderID = snippet.folderID,
              let folder = store.library.manifest.folders.first(where: { $0.id == folderID })
        else {
            return "Unfiled"
        }
        return folder.name
    }

    private func tagColors(for snippet: Snippet) -> [Color] {
        store.library.manifest.tags
            .filter { snippet.tagIDs.contains($0.id) }
            .map { Color(hex: $0.colorHex) }
    }
}

private struct SnippetCard: View {
    var snippet: Snippet
    var isSelected: Bool
    var theme: JanusTheme
    var folderName: String
    var tagColors: [Color]
    var defaultPrefix: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(snippet.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    TrustBadge(trust: snippet.trust)
                }

                HStack(spacing: 6) {
                    ForEach(snippet.triggers.prefix(2)) { trigger in
                        Text(CompiledSnippetMatcher.effectiveTrigger(trigger, defaultPrefix: defaultPrefix))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(theme.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(theme.accent.opacity(0.18), in: Capsule())
                    }

                    if let firstLine = snippet.markdown.split(separator: "\n").first {
                        Text(firstLine)
                            .font(.caption)
                            .foregroundStyle(theme.mutedText)
                            .lineLimit(1)
                    }
                }

                HStack {
                    Text(folderName)
                        .font(.caption2)
                        .foregroundStyle(theme.subtleText)
                    Spacer()
                    HStack(spacing: 5) {
                        ForEach(Array(tagColors.enumerated()), id: \.offset) { _, color in
                            Circle()
                                .fill(color)
                                .frame(width: 7, height: 7)
                        }
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? theme.selected : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(isSelected ? theme.accent.opacity(0.65) : Color.clear, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct TrustBadge: View {
    var trust: TrustState

    var body: some View {
        Text(label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }

    private var label: String {
        switch trust {
        case .trusted: "Trusted"
        case .untrusted: "Blocked"
        case .packageReviewRequired: "Review"
        case .disabled: "Off"
        }
    }

    private var color: Color {
        switch trust {
        case .trusted: .green
        case .untrusted: .red
        case .packageReviewRequired: .orange
        case .disabled: .secondary
        }
    }
}

private struct ConflictStrip: View {
    var report: ConflictReport
    var theme: JanusTheme

    var body: some View {
        if report.triggerConflicts.isEmpty && report.tagColorIssues.isEmpty && report.bestEffortShortcutWarnings.isEmpty {
            EmptyView()
        } else {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                Text("\(report.triggerConflicts.count) trigger conflicts · \(report.bestEffortShortcutWarnings.count) best-effort shortcut warnings")
                    .lineLimit(1)
                Spacer()
            }
            .font(.caption)
            .padding(8)
            .background(theme.elevated)
        }
    }
}
