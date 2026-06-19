import JanusCore
import SwiftUI

struct LibraryHealthView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
        let summary = store.libraryUsageSummary
        let issues = store.libraryHealthIssues
        let suggestions = store.snippetSuggestions

        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Library Health", systemImage: "heart.text.square")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Close") {
                    dismiss()
                }
            }

            HStack(spacing: 10) {
                HealthSummaryTile(title: "Expansions", value: "\(summary.expansionCount)", theme: theme)
                HealthSummaryTile(title: "Failures", value: "\(summary.failedExpansionCount)", theme: theme)
                HealthSummaryTile(title: "Saved", value: savedTimeLabel(summary.estimatedSecondsSaved), theme: theme)
                HealthSummaryTile(title: "Tracked", value: "\(summary.trackedSnippetCount)", theme: theme)
            }

            HStack {
                Toggle("Usage Tracking", isOn: Binding(
                    get: { store.library.manifest.settings.usageTrackingEnabled },
                    set: { store.setUsageTrackingEnabled($0) }
                ))
                .toggleStyle(.switch)

                Spacer()

                Button(role: .destructive) {
                    store.resetUsageMetrics()
                } label: {
                    Label("Reset Usage", systemImage: "arrow.counterclockwise")
                }
            }

            Divider()

            TabView {
                Group {
                    if issues.isEmpty {
                        ContentUnavailableView("Library Looks Healthy", systemImage: "checkmark.seal", description: Text("Conflicts, review items, failures, and stale snippets will appear here."))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List(issues) { issue in
                            Button {
                                store.selectHealthIssue(issue)
                            } label: {
                                LibraryHealthIssueRow(issue: issue, snippetTitle: snippetTitle(for: issue), theme: theme)
                            }
                            .buttonStyle(.plain)
                        }
                        .listStyle(.inset)
                    }
                }
                .tabItem {
                    Label("Issues", systemImage: "exclamationmark.triangle")
                }

                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Suggestions", isOn: Binding(
                        get: { store.library.manifest.settings.snippetSuggestionsEnabled },
                        set: { store.setSnippetSuggestionsEnabled($0) }
                    ))
                    .toggleStyle(.switch)

                    if !store.library.manifest.settings.snippetSuggestionsEnabled {
                        ContentUnavailableView("Suggestions Disabled", systemImage: "lightbulb.slash", description: Text("Enable suggestions to see local, explainable recommendations."))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if suggestions.isEmpty {
                        ContentUnavailableView("No Suggestions", systemImage: "lightbulb", description: Text("Janus will suggest trigger names, conflict reviews, and cleanup opportunities here."))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List(suggestions) { suggestion in
                            SnippetSuggestionRow(
                                suggestion: suggestion,
                                snippetTitle: snippetTitle(for: suggestion),
                                theme: theme
                            ) {
                                store.applySuggestion(suggestion)
                            } dismiss: {
                                store.dismissSuggestion(suggestion)
                            }
                        }
                        .listStyle(.inset)
                    }
                }
                .tabItem {
                    Label("Suggestions", systemImage: "lightbulb")
                }
            }
        }
        .padding(20)
        .frame(width: 760, height: 600)
    }

    private func snippetTitle(for issue: LibraryHealthIssue) -> String? {
        guard let snippetID = issue.snippetID else { return nil }
        return store.library.snippets.first { $0.id == snippetID }?.title
    }

    private func snippetTitle(for suggestion: SnippetSuggestion) -> String? {
        guard let snippetID = suggestion.snippetID else { return nil }
        return store.library.snippets.first { $0.id == snippetID }?.title
    }

    private func savedTimeLabel(_ seconds: Int) -> String {
        if seconds >= 60 {
            return "\(seconds / 60)m"
        }
        return "\(seconds)s"
    }
}

private struct HealthSummaryTile: View {
    var title: String
    var value: String
    var theme: JanusTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.mutedText)
            Text(value)
                .font(.title3.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.elevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(theme.border, lineWidth: 1)
        }
    }
}

private struct SnippetSuggestionRow: View {
    var suggestion: SnippetSuggestion
    var snippetTitle: String?
    var theme: JanusTheme
    var apply: () -> Void
    var dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(.blue)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(suggestion.title)
                        .font(.callout.weight(.semibold))
                    if let snippetTitle {
                        Text(snippetTitle)
                            .font(.caption)
                            .foregroundStyle(theme.mutedText)
                    }
                    Spacer()
                }

                Text(suggestion.message)
                    .font(.callout)
                    .foregroundStyle(.primary)

                Text(suggestion.explanation)
                    .font(.caption)
                    .foregroundStyle(theme.mutedText)

                HStack {
                    if let proposedTrigger = suggestion.proposedTrigger {
                        Text(proposedTrigger)
                            .font(.caption.monospaced().weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(theme.selected, in: Capsule())
                    }

                    Spacer()

                    Button("Dismiss") {
                        dismiss()
                    }
                    .font(.caption)

                    Button(actionTitle) {
                        apply()
                    }
                    .font(.caption.weight(.semibold))
                }
            }
        }
        .padding(.vertical, 5)
    }

    private var actionTitle: String {
        switch suggestion.kind {
        case .suggestedTrigger:
            "Add Trigger"
        case .conflictWarning, .similarSnippet, .unusedCleanup, .staleCleanup, .reviewRequired:
            "Open"
        }
    }

    private var icon: String {
        switch suggestion.kind {
        case .suggestedTrigger:
            "text.badge.plus"
        case .conflictWarning:
            "exclamationmark.triangle"
        case .similarSnippet:
            "rectangle.on.rectangle"
        case .unusedCleanup:
            "tray"
        case .staleCleanup:
            "clock"
        case .reviewRequired:
            "checkmark.shield"
        }
    }
}

private struct LibraryHealthIssueRow: View {
    var issue: LibraryHealthIssue
    var snippetTitle: String?
    var theme: JanusTheme

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(color)
                    if let snippetTitle {
                        Text(snippetTitle)
                            .font(.caption)
                            .foregroundStyle(theme.mutedText)
                    }
                    Spacer()
                }
                Text(issue.message)
                    .font(.callout)
                    .foregroundStyle(.primary)
            }
        }
        .padding(.vertical, 5)
    }

    private var label: String {
        switch issue.kind {
        case .conflict: "Conflict"
        case .unusedSnippet: "Unused"
        case .reviewRequired: "Review"
        case .failedExpansion: "Failure"
        case .missingMetadata: "Metadata"
        case .staleSnippet: "Stale"
        }
    }

    private var icon: String {
        switch issue.kind {
        case .conflict: "exclamationmark.triangle"
        case .unusedSnippet: "tray"
        case .reviewRequired: "checkmark.shield"
        case .failedExpansion: "xmark.octagon"
        case .missingMetadata: "tag"
        case .staleSnippet: "clock"
        }
    }

    private var color: Color {
        switch issue.severity {
        case .info:
            return .blue
        case .warning:
            return .orange
        case .error:
            return .red
        }
    }
}
