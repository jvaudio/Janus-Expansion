import JanusCore
import SwiftUI

struct LibraryHealthView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var reviewNoteDrafts: [UUID: String] = [:]

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
        let summary = store.libraryUsageSummary
        let issues = store.libraryHealthIssues
        let suggestions = store.snippetSuggestions
        let reviews = store.pendingReviewRecords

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
                            if issue.kind == .conflict,
                               let snippetID = issue.snippetID,
                               let conflict = store.conflict(containing: snippetID) {
                                LibraryConflictIssueRow(
                                    issue: issue,
                                    conflict: conflict,
                                    snippetTitle: snippetTitle(for: issue),
                                    theme: theme
                                ) {
                                    store.selectHealthIssue(issue)
                                } rename: {
                                    store.renameConflictingTrigger(snippetID: snippetID)
                                } scope: {
                                    store.scopeConflictSnippetToCurrentApp(snippetID: snippetID)
                                } disable: {
                                    store.disableConflictSnippet(snippetID: snippetID)
                                } keepTrustedLocal: {
                                    store.keepTrustedLocalForConflict(snippetID: snippetID)
                                }
                            } else {
                                Button {
                                    store.selectHealthIssue(issue)
                                } label: {
                                    LibraryHealthIssueRow(issue: issue, snippetTitle: snippetTitle(for: issue), theme: theme)
                                }
                                .buttonStyle(.plain)
                            }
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

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Button {
                            store.requestNewSnippet()
                        } label: {
                            Label("Request Snippet", systemImage: "text.badge.plus")
                        }

                        Spacer()
                    }

                    if reviews.isEmpty {
                        ContentUnavailableView("No Pending Reviews", systemImage: "checkmark.seal", description: Text("Snippet requests, outdated flags, import reviews, and promotions will appear here."))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List(reviews) { record in
                            SnippetReviewRecordRow(
                                record: record,
                                snippetTitle: snippetTitle(for: record),
                                channelName: channelName(for: record),
                                noteDraft: Binding(
                                    get: { reviewNoteDrafts[record.id, default: ""] },
                                    set: { reviewNoteDrafts[record.id] = $0 }
                                ),
                                theme: theme
                            ) {
                                store.addReviewNote(record.id, note: reviewNoteDrafts[record.id, default: ""])
                                reviewNoteDrafts[record.id] = ""
                            } approve: {
                                store.approveReview(record.id)
                            } reject: {
                                store.rejectReview(record.id)
                            }
                        }
                        .listStyle(.inset)
                    }
                }
                .tabItem {
                    Label("Reviews", systemImage: "checkmark.shield")
                }
            }
        }
        .padding(20)
        .frame(width: 760, height: 600)
        .onboardingAnchor(.libraryHealth)
        .accessibilityLabel("Library Health sheet")
    }

    private func snippetTitle(for issue: LibraryHealthIssue) -> String? {
        guard let snippetID = issue.snippetID else { return nil }
        return store.library.snippets.first { $0.id == snippetID }?.title
    }

    private func snippetTitle(for suggestion: SnippetSuggestion) -> String? {
        guard let snippetID = suggestion.snippetID else { return nil }
        return store.library.snippets.first { $0.id == snippetID }?.title
    }

    private func snippetTitle(for record: SnippetReviewRecord) -> String? {
        guard let snippetID = record.snippetID else { return nil }
        return store.library.snippets.first { $0.id == snippetID }?.title
    }

    private func channelName(for record: SnippetReviewRecord) -> String? {
        guard let channelID = record.channelID else { return nil }
        return store.library.manifest.channels.first { $0.id == channelID }?.name
    }

    private func savedTimeLabel(_ seconds: Int) -> String {
        if seconds >= 60 {
            return "\(seconds / 60)m"
        }
        return "\(seconds)s"
    }
}

private struct SnippetReviewRecordRow: View {
    var record: SnippetReviewRecord
    var snippetTitle: String?
    var channelName: String?
    @Binding var noteDraft: String
    var theme: JanusTheme
    var addNote: () -> Void
    var approve: () -> Void
    var reject: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label(record.kind.label, systemImage: record.kind.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.blue)
                if let snippetTitle {
                    Text(snippetTitle)
                        .font(.caption)
                        .foregroundStyle(theme.mutedText)
                }
                Spacer()
                Text(record.status.label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
            }

            Text(record.title)
                .font(.callout.weight(.semibold))

            if !record.body.isEmpty {
                Text(record.body)
                    .font(.callout)
                    .foregroundStyle(.primary)
            }

            if let channelName {
                Text("Channel: \(channelName)")
                    .font(.caption)
                    .foregroundStyle(theme.mutedText)
            }

            if !record.notes.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(record.notes) { note in
                        Text("\(note.author): \(note.body)")
                    }
                }
                .font(.caption)
                .foregroundStyle(theme.mutedText)
            }

            HStack {
                TextField("Review note", text: $noteDraft)
                    .textFieldStyle(.roundedBorder)

                Button("Add Note") {
                    addNote()
                }
                .disabled(noteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack {
                Spacer()
                Button("Reject", role: .destructive) {
                    reject()
                }
                Button("Approve") {
                    approve()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.vertical, 6)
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
        case .pendingReview: "Pending"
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
        case .pendingReview: "checkmark.shield"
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

private struct LibraryConflictIssueRow: View {
    var issue: LibraryHealthIssue
    var conflict: TriggerConflict
    var snippetTitle: String?
    var theme: JanusTheme
    var open: () -> Void
    var rename: () -> Void
    var scope: () -> Void
    var disable: () -> Void
    var keepTrustedLocal: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            LibraryHealthIssueRow(issue: issue, snippetTitle: snippetTitle, theme: theme)

            HStack(spacing: 8) {
                Text(conflict.provenanceSummary)
                    .font(.caption)
                    .foregroundStyle(theme.mutedText)

                Spacer()

                Button("Open") {
                    open()
                }
                .font(.caption)

                Button("Rename") {
                    rename()
                }
                .font(.caption)

                Button("Scope") {
                    scope()
                }
                .font(.caption)

                if conflict.suggestedFixes.contains(.keepTrustedLocal) {
                    Button("Keep Local") {
                        keepTrustedLocal()
                    }
                    .font(.caption)
                }

                Button("Disable", role: .destructive) {
                    disable()
                }
                .font(.caption)
            }
        }
        .padding(.vertical, 5)
    }
}
