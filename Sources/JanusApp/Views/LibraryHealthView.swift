import JanusCore
import SwiftUI

/// Library Health: usage metrics, then issues, suggestions, and reviews as action cards.
struct LibraryHealthView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var tab: HealthTab = .issues
    @State private var reviewNoteDrafts: [UUID: String] = [:]
    @State private var entranceStamp = Date()

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
        let summary = store.libraryUsageSummary

        VStack(spacing: 0) {
            SheetHeader(
                systemImage: "heart",
                title: "Library Health",
                subtitle: "Conflicts, suggestions, and reviews across your library.",
                theme: theme
            )

            HuggingScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: theme.s(150)), spacing: 10)], spacing: 10) {
                        MetricTile(label: "Expansions", value: summary.expansionCount.formatted(), color: theme.text, theme: theme)
                        MetricTile(label: "Failures", value: summary.failedExpansionCount.formatted(), color: summary.failedExpansionCount > 0 ? theme.bad : theme.text, theme: theme)
                        MetricTile(label: "Time saved", value: savedTimeLabel(summary.estimatedSecondsSaved), color: theme.ok, theme: theme)
                        MetricTile(label: "Tracked", value: summary.trackedSnippetCount.formatted(), color: theme.text, theme: theme)
                    }

                    HStack(spacing: 12) {
                        JanusToggle(
                            isOn: Binding(
                                get: { store.library.manifest.settings.usageTrackingEnabled },
                                set: { store.setUsageTrackingEnabled($0) }
                            ),
                            theme: theme,
                            size: .small,
                            accessibilityLabel: "Usage tracking"
                        )
                        Text("Usage tracking")
                            .font(theme.font(.m))
                        Text("Stays on this Mac")
                            .font(theme.font(.xs))
                            .foregroundStyle(theme.faint)
                        Spacer(minLength: 8)
                        Button("Reset Usage") {
                            store.resetUsageMetrics()
                        }
                        .buttonStyle(PillButtonStyle(theme: theme, kind: .text(theme.bad), textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 6))
                    }
                    .padding(.vertical, 16)

                    CapsuleSegmented(
                        options: HealthTab.allCases.map { SegmentOption(value: $0, label: $0.label) },
                        selection: $tab,
                        theme: theme,
                        segmentHorizontalPadding: 15,
                        accessibilityLabel: "Library Health view"
                    )
                    .padding(.bottom, 12)

                    VStack(spacing: 8) {
                        switch tab {
                        case .issues:
                            issues(theme: theme)
                        case .suggestions:
                            suggestions(theme: theme)
                        case .reviews:
                            reviews(theme: theme)
                        }
                    }
                    .id(tab)
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 20)
            }
        }
        .onboardingAnchor(.libraryHealth)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Library Health")
        .onChange(of: tab) { _, _ in
            entranceStamp = Date()
        }
    }

    // MARK: Issues

    @ViewBuilder
    private func issues(theme: JanusTheme) -> some View {
        let issues = store.libraryHealthIssues
        if issues.isEmpty {
            EmptyHealthCard(text: "Library looks healthy. Conflicts, review items, failures, and stale snippets will appear here.", theme: theme)
        } else {
            ForEach(Array(issues.enumerated()), id: \.element.id) { index, issue in
                if issue.kind == .conflict, let snippetID = issue.snippetID, let conflict = store.conflict(containing: snippetID) {
                    HealthCard(
                        label: issue.kind.label,
                        color: severityColor(issue.severity, theme: theme),
                        snippet: snippetTitle(issue.snippetID),
                        message: issue.message,
                        hint: conflict.provenanceSummary,
                        theme: theme
                    ) {
                        HealthActionButton(title: "Open", theme: theme) { store.selectHealthIssue(issue) }
                        HealthActionButton(title: "Rename", theme: theme) { store.renameConflictingTrigger(snippetID: snippetID) }
                        HealthActionButton(title: "Scope", theme: theme) { store.scopeConflictSnippetToCurrentApp(snippetID: snippetID) }
                        if conflict.suggestedFixes.contains(.keepTrustedLocal) {
                            HealthActionButton(title: "Keep Local", theme: theme) { store.keepTrustedLocalForConflict(snippetID: snippetID) }
                        }
                        HealthActionButton(title: "Disable", role: .danger, theme: theme) { store.disableConflictSnippet(snippetID: snippetID) }
                    }
                    .janusEntrance(.healthRow, index: index, stamp: entranceStamp)
                } else {
                    HealthCard(
                        label: issue.kind.label,
                        color: severityColor(issue.severity, theme: theme),
                        snippet: snippetTitle(issue.snippetID),
                        message: issue.message,
                        hint: nil,
                        theme: theme
                    ) {
                        if issue.snippetID != nil {
                            HealthActionButton(title: "Open", theme: theme) { store.selectHealthIssue(issue) }
                        }
                    }
                    .janusEntrance(.healthRow, index: index, stamp: entranceStamp)
                }
            }
        }
    }

    // MARK: Suggestions

    @ViewBuilder
    private func suggestions(theme: JanusTheme) -> some View {
        let suggestions = store.snippetSuggestions
        HStack(spacing: 12) {
            JanusToggle(
                isOn: Binding(
                    get: { store.library.manifest.settings.snippetSuggestionsEnabled },
                    set: { store.setSnippetSuggestionsEnabled($0) }
                ),
                theme: theme,
                size: .small,
                accessibilityLabel: "Suggestions"
            )
            Text("Suggestions")
                .font(theme.font(.m))
            Text("Local and explainable")
                .font(theme.font(.xs))
                .foregroundStyle(theme.faint)
            Spacer(minLength: 0)
        }
        .padding(.bottom, 4)

        if !store.library.manifest.settings.snippetSuggestionsEnabled {
            EmptyHealthCard(text: "Suggestions are off. Turn them on to see local, explainable recommendations.", theme: theme)
        } else if suggestions.isEmpty {
            EmptyHealthCard(text: "No suggestions right now. Janus suggests trigger names, conflict reviews, and cleanup here.", theme: theme)
        } else {
            ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                HealthCard(
                    label: suggestion.title,
                    color: suggestion.kind == .suggestedTrigger ? theme.accent : theme.info,
                    snippet: snippetTitle(suggestion.snippetID),
                    message: suggestion.message,
                    hint: suggestion.explanation,
                    theme: theme
                ) {
                    HealthActionButton(title: "Dismiss", theme: theme) { store.dismissSuggestion(suggestion) }
                    if suggestion.kind == .suggestedTrigger {
                        HealthActionButton(title: "Add \(suggestion.proposedTrigger ?? "Trigger")", role: .primary, theme: theme) {
                            store.applySuggestion(suggestion)
                        }
                    } else {
                        HealthActionButton(title: "Open", theme: theme) { store.applySuggestion(suggestion) }
                    }
                }
                .janusEntrance(.healthRow, index: index, stamp: entranceStamp)
            }
        }
    }

    // MARK: Reviews

    @ViewBuilder
    private func reviews(theme: JanusTheme) -> some View {
        let reviews = store.pendingReviewRecords
        HStack {
            Button("Request Snippet") {
                store.requestNewSnippet()
            }
            .buttonStyle(PillButtonStyle(theme: theme, kind: .outline, textStyle: .xs, weight: .emphasized, horizontalPadding: 13, verticalPadding: 6))
            Spacer(minLength: 0)
        }
        .padding(.bottom, 4)

        if reviews.isEmpty {
            EmptyHealthCard(text: "No pending reviews. Snippet requests, outdated flags, import reviews, and promotions appear here.", theme: theme)
        } else {
            ForEach(Array(reviews.enumerated()), id: \.element.id) { index, record in
                HealthCard(
                    label: record.kind.label,
                    color: theme.accent,
                    snippet: snippetTitle(record.snippetID) ?? record.title,
                    message: record.body.isEmpty ? record.title : record.body,
                    hint: channelName(record.channelID).map { "Channel: \($0)" },
                    theme: theme
                ) {
                    HealthActionButton(title: "Reject", role: .danger, theme: theme) { store.rejectReview(record.id) }
                    HealthActionButton(title: "Approve", role: .primary, theme: theme) { store.approveReview(record.id) }
                } extra: {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(record.notes) { note in
                            Text("\(note.author): \(note.body)")
                                .font(theme.font(.xs))
                                .foregroundStyle(theme.muted)
                        }
                        HStack(spacing: 8) {
                            TextField(
                                "",
                                text: Binding(
                                    get: { reviewNoteDrafts[record.id, default: ""] },
                                    set: { reviewNoteDrafts[record.id] = $0 }
                                ),
                                prompt: Text("Review note").foregroundStyle(theme.faint)
                            )
                            .textFieldStyle(.plain)
                            .font(theme.font(.s))
                            .padding(.vertical, 8)
                            .padding(.horizontal, 12)
                            .janusSurface(theme.field, cornerRadius: 10, border: theme.line)
                            .accessibilityLabel("Review note")
                            Button("Add Note") {
                                store.addReviewNote(record.id, note: reviewNoteDrafts[record.id, default: ""])
                                reviewNoteDrafts[record.id] = ""
                            }
                            .buttonStyle(PillButtonStyle(theme: theme, kind: .outline, textStyle: .xs, weight: .emphasized, horizontalPadding: 13, verticalPadding: 6))
                            .disabled(reviewNoteDrafts[record.id, default: ""].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    .padding(.top, 10)
                }
                .janusEntrance(.healthRow, index: index, stamp: entranceStamp)
            }
        }
    }

    // MARK: Helpers

    private func snippetTitle(_ snippetID: UUID?) -> String? {
        guard let snippetID else { return nil }
        return store.library.snippets.first { $0.id == snippetID }?.title
    }

    private func channelName(_ channelID: UUID?) -> String? {
        guard let channelID else { return nil }
        return store.library.manifest.channels.first { $0.id == channelID }?.name
    }

    private func severityColor(_ severity: ExpansionDiagnosticSeverity, theme: JanusTheme) -> Color {
        switch severity {
        case .info: theme.info
        case .warning: theme.warn
        case .error: theme.bad
        }
    }

    private func savedTimeLabel(_ seconds: Int) -> String {
        if seconds >= 3_600 {
            return "\(seconds / 3_600)h \((seconds % 3_600) / 60)m"
        }
        if seconds >= 60 {
            return "\(seconds / 60)m"
        }
        return "\(seconds)s"
    }
}

private enum HealthTab: String, CaseIterable {
    case issues
    case suggestions
    case reviews

    var label: String {
        switch self {
        case .issues: "Issues"
        case .suggestions: "Suggestions"
        case .reviews: "Reviews"
        }
    }
}

private struct MetricTile: View {
    var label: String
    var value: String
    var color: Color
    var theme: JanusTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(theme.font(.xs, .emphasized))
                .foregroundStyle(theme.faint)
            Text(value)
                .font(theme.font(.xxl, .bold).monospacedDigit())
                .janusTracking(-0.02, size: theme.size(.xxl))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct EmptyHealthCard: View {
    var text: String
    var theme: JanusTheme

    var body: some View {
        Text(text)
            .font(theme.font(.m))
            .foregroundStyle(theme.muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .padding(.horizontal, 16)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// A health row card: kind capsule + snippet, message, optional hint, and action pills.
private struct HealthCard<Actions: View, Extra: View>: View {
    var label: String
    var color: Color
    var snippet: String?
    var message: String
    var hint: String?
    var theme: JanusTheme
    @ViewBuilder var actions: Actions
    @ViewBuilder var extra: Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                StatusCapsule(label: label, color: color, theme: theme, fillOpacity: 0.15, weight: .bold)
                if let snippet {
                    Text(snippet)
                        .font(theme.font(.s))
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                }
            }

            Text(message)
                .font(theme.font(.m))
                .janusLineHeight(1.45, size: theme.size(.m))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            if let hint, !hint.isEmpty {
                Text(hint)
                    .font(theme.font(.xs))
                    .foregroundStyle(theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
            }

            extra

            FlowLayout(spacing: 6, rowSpacing: 6) {
                actions
            }
            .padding(.top, 12)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

extension HealthCard where Extra == EmptyView {
    init(
        label: String,
        color: Color,
        snippet: String?,
        message: String,
        hint: String?,
        theme: JanusTheme,
        @ViewBuilder actions: () -> Actions
    ) {
        self.label = label
        self.color = color
        self.snippet = snippet
        self.message = message
        self.hint = hint
        self.theme = theme
        self.actions = actions()
        self.extra = EmptyView()
    }
}

private enum HealthActionRole {
    case normal
    case danger
    case primary
}

private struct HealthActionButton: View {
    var title: String
    var role: HealthActionRole = .normal
    var theme: JanusTheme
    var action: () -> Void

    var body: some View {
        // Primary actions keep a transparent 1pt border in the design, so they match the outline size.
        let borderInset: CGFloat = role == .primary ? 1 : 0
        Button(title, action: action)
            .buttonStyle(PillButtonStyle(
                theme: theme,
                kind: role == .primary ? .primary : .outline,
                textStyle: .xs,
                weight: .emphasized,
                horizontalPadding: 13 + borderInset,
                verticalPadding: 6 + borderInset,
                foregroundOverride: role == .danger ? theme.bad : nil
            ))
    }
}

extension LibraryHealthIssueKind {
    var label: String {
        switch self {
        case .conflict: "Conflict"
        case .unusedSnippet: "Unused"
        case .reviewRequired: "Review"
        case .failedExpansion: "Failure"
        case .missingMetadata: "Metadata"
        case .staleSnippet: "Stale"
        case .pendingReview: "Pending"
        }
    }
}
