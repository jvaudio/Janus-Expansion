import JanusCore
import SwiftUI

/// Library Health: usage metrics, then issues, suggestions, and reviews as action cards.
struct LibraryHealthView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var tab: HealthTab = .issues
    @State private var reviewNoteDrafts: [UUID: String] = [:]
    @State private var pendingResolutionPlan: SnippetSuggestionResolutionPlan?
    @State private var resolutionErrors: [String: String] = [:]
    @State private var entranceStamp = Date()
    @State private var comparingPairID: String?
    @State private var isReviewingTagSuggestions = false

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
                            .janusFont(theme, .m)
                        Text("Stays on this Mac")
                            .janusFont(theme, .xs)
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
                        case .similar:
                            similar(theme: theme)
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
        .onDisappear {
            store.cancelAIHealthResolution()
        }
    }

    // MARK: Issues

    @ViewBuilder
    private func issues(theme: JanusTheme) -> some View {
        let issues = store.libraryHealthIssues
        if issues.isEmpty {
            EmptyHealthCard(text: "Library looks healthy. Conflicts, review items, failures, and stale snippets will appear here.", theme: theme)
        } else {
            ForEach(Array(issues.enumerated()), id: \.element.presentationID) { index, issue in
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

    // MARK: Similar

    @ViewBuilder
    private func similar(theme: JanusTheme) -> some View {
        let pairs = store.similarSnippetPairs
        let ordered = pairs.filter { $0.kind == .meaningMatch } + pairs.filter { $0.kind == .inconsistent }
        let tagSuggestions = store.tagFolderSuggestions
        let showsBulk = !tagSuggestions.isEmpty && !store.isBulkTagSuggestionDismissed

        if ordered.isEmpty && !showsBulk {
            EmptyHealthCard(text: "No similar snippets. Janus compares wording across your library and lists snippets that say the same thing, or promise different things, here.", theme: theme)
        } else {
            ForEach(Array(ordered.enumerated()), id: \.element.id) { index, pair in
                similarPairCard(pair, theme: theme)
                    .janusEntrance(.healthRow, index: index, stamp: entranceStamp)
            }
            if showsBulk {
                bulkSuggestionCard(tagSuggestions, theme: theme)
                    .janusEntrance(.healthRow, index: ordered.count, stamp: entranceStamp)
            }
        }
    }

    @ViewBuilder
    private func similarPairCard(_ pair: SimilarSnippetPair, theme: JanusTheme) -> some View {
        let isComparing = comparingPairID == pair.id
        switch pair.kind {
        case .meaningMatch:
            HealthCard(
                label: "Meaning match",
                color: theme.info,
                snippet: store.similarPairTitle(pair),
                message: "These say the same thing in different words — \(pair.percent)% similar.",
                hint: store.similarPairHint(pair),
                theme: theme,
                extraBelowActions: true
            ) {
                HealthActionButton(title: "Compare", theme: theme) { toggleCompare(pair) }
                HealthActionButton(title: "Keep Both", theme: theme) { store.keepBothSimilar(pair) }
                HealthActionButton(title: "Mark as Variants", role: .primary, theme: theme) { store.markSimilarAsVariants(pair) }
            } extra: {
                if isComparing {
                    SimilarCompareView(pair: pair, theme: theme)
                }
            }
        case .inconsistent:
            let mismatch = pair.mismatches.first
            HealthCard(
                label: "Inconsistent",
                color: theme.warn,
                snippet: store.similarPairTitle(pair),
                message: mismatch.map { "Similar wording, different promise: “\($0.first.phrase)” vs “\($0.second.phrase)”." }
                    ?? "Similar wording, different promise.",
                hint: "Flagged for you to decide — Janus never merges policies automatically",
                theme: theme,
                extraBelowActions: true
            ) {
                HealthActionButton(title: "Compare", theme: theme) { toggleCompare(pair) }
                HealthActionButton(title: "Open Owner", theme: theme) { store.openSimilarOwner(pair) }
            } extra: {
                if isComparing {
                    VStack(alignment: .leading, spacing: 10) {
                        SimilarCompareView(pair: pair, theme: theme)
                        HStack(spacing: 6) {
                            HealthActionButton(title: "Open \(store.maintenanceSnippetLabel(pair.firstID))", theme: theme) {
                                store.openMaintenanceSnippet(pair.firstID)
                            }
                            HealthActionButton(title: "Keep Both", theme: theme) { store.keepBothSimilar(pair) }
                        }
                    }
                }
            }
        }
    }

    private func toggleCompare(_ pair: SimilarSnippetPair) {
        withAnimation(.janus(0.2)) {
            comparingPairID = comparingPairID == pair.id ? nil : pair.id
        }
    }

    private func bulkSuggestionCard(_ suggestions: [TagFolderSuggestion], theme: JanusTheme) -> some View {
        let untagged = store.untaggedSnippetCount
        return HealthCard(
            label: "Bulk suggestion",
            color: theme.accent,
            snippet: untagged == 1 ? "1 untagged snippet" : "\(untagged) untagged snippets",
            message: "Suggested tags and folders based on what each snippet says.",
            hint: nil,
            theme: theme,
            extraBelowActions: true
        ) {
            HealthActionButton(title: "Dismiss", theme: theme) {
                isReviewingTagSuggestions = false
                store.dismissBulkTagSuggestions()
            }
            HealthActionButton(
                title: suggestions.count == 1 ? "Review 1 Suggestion" : "Review \(suggestions.count) Suggestions",
                role: .primary,
                theme: theme
            ) {
                withAnimation(.janus(0.2)) { isReviewingTagSuggestions.toggle() }
            }
        } extra: {
            if isReviewingTagSuggestions {
                VStack(spacing: 0) {
                    ForEach(suggestions) { suggestion in
                        TagSuggestionRow(suggestion: suggestion, theme: theme)
                    }
                }
                .padding(.top, 12)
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
                .janusFont(theme, .m)
            Text("Local and explainable")
                .janusFont(theme, .xs)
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
                let resolutionPlan = store.resolutionPlan(for: suggestion)
                let aiAvailability = store.aiHealthResolutionAvailability(for: suggestion)
                let isGeneratingAI = store.healthAIResolvingSuggestionID == suggestion.id
                HealthCard(
                    label: suggestion.title,
                    color: resolutionPlan == nil ? theme.info : theme.accent,
                    snippet: snippetTitle(suggestion.snippetID),
                    message: suggestion.message,
                    hint: suggestion.explanation,
                    theme: theme
                ) {
                    HealthActionButton(title: "Dismiss", theme: theme) { store.dismissSuggestion(suggestion) }
                    if let resolutionPlan {
                        if case .removeExactDuplicates = resolutionPlan {
                            HealthActionButton(title: "Open", theme: theme) { store.applySuggestion(suggestion) }
                            HealthActionButton(title: "Resolve", role: .primary, theme: theme) {
                                pendingResolutionPlan = resolutionPlan
                                resolutionErrors[suggestion.id] = nil
                            }
                        } else {
                            HealthActionButton(title: "Resolve", role: .primary, theme: theme) {
                                apply(resolutionPlan, for: suggestion)
                            }
                        }
                    } else {
                        HealthActionButton(title: "Open", theme: theme) { store.applySuggestion(suggestion) }
                    }
                    if aiAvailability.isEligible {
                        HealthActionButton(
                            title: isGeneratingAI ? "Generating…" : "Resolve with AI",
                            theme: theme,
                            isDisabled: !aiAvailability.isEnabled || store.healthAIResolvingSuggestionID != nil,
                            help: store.healthAIResolvingSuggestionID != nil && !isGeneratingAI
                                ? "Wait for the current on-device proposal to finish."
                                : aiAvailability.message
                        ) {
                            store.generateAIHealthResolution(for: suggestion)
                        }
                    }
                } extra: {
                    resolutionDetails(for: suggestion, theme: theme)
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
                                .janusFont(theme, .xs)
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
                            .janusFont(theme, .s)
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

    @ViewBuilder
    private func resolutionDetails(for suggestion: SnippetSuggestion, theme: JanusTheme) -> some View {
        if let error = resolutionErrors[suggestion.id] {
            Text(error)
                .janusFont(theme, .xs)
                .foregroundStyle(theme.bad)
                .padding(.top, 10)
        }

        if let pendingResolutionPlan,
           pendingResolutionPlan.suggestionID == suggestion.id,
           case let .removeExactDuplicates(_, survivorID, duplicateIDs) = pendingResolutionPlan {
            VStack(alignment: .leading, spacing: 10) {
                Divider().overlay(theme.line)

                Text("Confirm duplicate cleanup")
                    .janusFont(theme, .s, .bold)

                ResolutionSnippetRow(
                    label: "Keep",
                    title: resolutionSnippetTitle(survivorID),
                    systemImage: "checkmark.circle.fill",
                    color: theme.ok,
                    theme: theme
                )

                ForEach(duplicateIDs, id: \.self) { snippetID in
                    ResolutionSnippetRow(
                        label: "Remove",
                        title: resolutionSnippetTitle(snippetID),
                        systemImage: "trash",
                        color: theme.bad,
                        theme: theme
                    )
                }

                Text("Usage history from all copies will be combined into the retained snippet.")
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)

                HStack(spacing: 8) {
                    HealthActionButton(title: "Cancel", theme: theme) {
                        self.pendingResolutionPlan = nil
                        resolutionErrors[suggestion.id] = nil
                    }
                    HealthActionButton(title: "Confirm Resolve", role: .danger, theme: theme) {
                        apply(pendingResolutionPlan, for: suggestion)
                    }
                }
            }
            .padding(.top, 12)
        }

        if store.healthAIResolvingSuggestionID == suggestion.id {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Apple Intelligence is preparing an on-device proposal…")
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.muted)
            }
            .padding(.top, 12)
            .accessibilityElement(children: .combine)
        }

        if let status = store.healthAIStatusBySuggestionID[suggestion.id] {
            Text(status)
                .janusFont(theme, .xs)
                .foregroundStyle(theme.bad)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }

        if let proposal = store.healthAIProposal,
           proposal.suggestionID == suggestion.id {
            aiProposalDetails(proposal, for: suggestion, theme: theme)
        }
    }

    private func aiProposalDetails(
        _ proposal: AIHealthResolutionProposal,
        for suggestion: SnippetSuggestion,
        theme: JanusTheme
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider().overlay(theme.line)

            HStack(spacing: 7) {
                Image(systemName: "apple.intelligence")
                    .foregroundStyle(theme.accent)
                Text("AI proposal — review before applying")
                    .janusFont(theme, .s, .bold)
            }

            ForEach(Array(proposal.changes.enumerated()), id: \.offset) { _, change in
                switch change {
                case let .replaceTrigger(snippetID, currentTrigger, proposedTrigger):
                    AIProposalChangeGroup(
                        title: resolutionSnippetTitle(snippetID),
                        rows: [AIProposalChangeRow.Value(
                            field: "Shortcut",
                            before: currentTrigger,
                            after: proposedTrigger
                        )],
                        theme: theme
                    )
                case let .setMetadata(snippetID, proposedTitle, proposedTrigger):
                    let snippet = store.library.snippets.first { $0.id == snippetID }
                    let currentTitle = snippet?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let currentTriggers = snippet?.triggers.map {
                        CompiledSnippetMatcher.effectiveTrigger(
                            $0,
                            defaultPrefix: store.library.manifest.settings.defaultPrefix
                        )
                    }.joined(separator: ", ") ?? ""
                    AIProposalChangeGroup(
                        title: currentTitle.isEmpty ? "Untitled snippet" : currentTitle,
                        rows: [
                            AIProposalChangeRow.Value(
                                field: "Title",
                                before: currentTitle.isEmpty ? "Untitled" : currentTitle,
                                after: proposedTitle
                            ),
                            AIProposalChangeRow.Value(
                                field: "Shortcut",
                                before: currentTriggers.isEmpty ? "None" : currentTriggers,
                                after: proposedTrigger
                            )
                        ],
                        theme: theme
                    )
                }
            }

            if !proposal.rationale.isEmpty {
                Text(proposal.rationale)
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Only the values shown above will change. Snippet content and protected settings remain untouched.")
                .janusFont(theme, .xs)
                .foregroundStyle(theme.faint)

            HStack(spacing: 8) {
                HealthActionButton(title: "Cancel", theme: theme) {
                    store.cancelAIHealthProposal(for: suggestion.id)
                }
                HealthActionButton(title: "Apply", role: .primary, theme: theme) {
                    store.applyAIHealthProposal(for: suggestion.id)
                }
            }
        }
        .padding(.top, 12)
    }

    private func apply(
        _ plan: SnippetSuggestionResolutionPlan,
        for suggestion: SnippetSuggestion
    ) {
        do {
            try store.applySuggestionResolution(plan)
            pendingResolutionPlan = nil
            resolutionErrors[suggestion.id] = nil
        } catch {
            pendingResolutionPlan = nil
            resolutionErrors[suggestion.id] = "This suggestion changed before it could be resolved. Review the updated card and try again."
        }
    }

    private func resolutionSnippetTitle(_ snippetID: UUID) -> String {
        guard let snippet = store.library.snippets.first(where: { $0.id == snippetID }) else {
            return "Unavailable snippet"
        }
        let title = snippet.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "Untitled snippet" : title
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
    case similar
    case suggestions
    case reviews

    var label: String {
        switch self {
        case .issues: "Issues"
        case .similar: "Similar"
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
                .janusFont(theme, .xs, .emphasized)
                .foregroundStyle(theme.faint)
            Text(value)
                .janusFont(theme, .xxl, .bold)
                .monospacedDigit()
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
            .janusFont(theme, .m)
            .foregroundStyle(theme.muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .padding(.horizontal, 16)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct ResolutionSnippetRow: View {
    var label: String
    var title: String
    var systemImage: String
    var color: Color
    var theme: JanusTheme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(color)
                .frame(width: 16)
            Text(label)
                .janusFont(theme, .xs, .bold)
                .foregroundStyle(theme.faint)
                .frame(width: 52, alignment: .leading)
            Text(title)
                .janusFont(theme, .s)
                .foregroundStyle(theme.text)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct AIProposalChangeGroup: View {
    var title: String
    var rows: [AIProposalChangeRow.Value]
    var theme: JanusTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .janusFont(theme, .xs, .bold)
                .foregroundStyle(theme.muted)
            ForEach(rows) { row in
                AIProposalChangeRow(value: row, theme: theme)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .janusSurface(theme.field, cornerRadius: 10, border: theme.line)
    }
}

private struct AIProposalChangeRow: View {
    struct Value: Identifiable {
        /// Field names are unique within a change group.
        var id: String { field }
        var field: String
        var before: String
        var after: String
    }

    var value: Value
    var theme: JanusTheme

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
            GridRow {
                Text(value.field)
                    .janusFont(theme, .xs, .bold)
                    .foregroundStyle(theme.faint)
                Text("Before")
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                Text(value.before)
                    .janusFont(theme, .xs, mono: true)
                    .foregroundStyle(theme.muted)
                    .textSelection(.enabled)
            }
            GridRow {
                Color.clear.frame(width: 1, height: 1)
                Text("After")
                    .janusFont(theme, .xs, .bold)
                    .foregroundStyle(theme.accent)
                Text(value.after)
                    .janusFont(theme, .xs, .bold, mono: true)
                    .foregroundStyle(theme.text)
                    .textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .combine)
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
    /// Expanded detail (Compare, review lists) goes under the actions instead of above them.
    var extraBelowActions = false
    @ViewBuilder var actions: Actions
    @ViewBuilder var extra: Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                StatusCapsule(label: label, color: color, theme: theme, fillOpacity: 0.15, weight: .bold)
                if let snippet {
                    Text(snippet)
                        .janusFont(theme, .s)
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                }
            }

            Text(message)
                .janusFont(theme, .m, lineHeight: 1.45)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            if let hint, !hint.isEmpty {
                Text(hint)
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
            }

            if !extraBelowActions {
                extra
            }

            FlowLayout(spacing: 6, rowSpacing: 6) {
                actions
            }
            .padding(.top, 12)

            if extraBelowActions {
                extra
            }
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
    var isDisabled = false
    var help = ""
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
            .disabled(isDisabled)
            .help(help)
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

// MARK: - Similar

/// Both snippets side by side, with the words only one of them uses highlighted.
private struct SimilarCompareView: View {
    @EnvironmentObject private var store: JanusStore
    var pair: SimilarSnippetPair
    var theme: JanusTheme

    var body: some View {
        let first = store.library.snippets.first { $0.id == pair.firstID }?.markdown ?? ""
        let second = store.library.snippets.first { $0.id == pair.secondID }?.markdown ?? ""
        let segments = LibrarySimilarityService.wordDiff(first, second)

        VStack(alignment: .leading, spacing: 10) {
            Divider().overlay(theme.line)
            HStack(alignment: .top, spacing: 10) {
                column(
                    title: store.maintenanceSnippetLabel(pair.firstID),
                    runs: segments.compactMap { segment in
                        switch segment.operation {
                        case .equal: InlineRun.plain(segment.text)
                        case .removed: highlighted(segment.text, color: theme.warn)
                        case .added: nil
                        }
                    }
                )
                column(
                    title: store.maintenanceSnippetLabel(pair.secondID),
                    runs: segments.compactMap { segment in
                        switch segment.operation {
                        case .equal: InlineRun.plain(segment.text)
                        case .added: highlighted(segment.text, color: theme.info)
                        case .removed: nil
                        }
                    }
                )
            }
            Text("Highlighted words appear in only one of the snippets. Janus never merges them for you.")
                .janusFont(theme, .xs)
                .foregroundStyle(theme.faint)
        }
        .padding(.top, 12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Comparison")
    }

    private func column(title: String, runs: [InlineRun]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .janusFont(theme, .xs, .bold)
                .foregroundStyle(theme.muted)
                .lineLimit(1)
            InlineRunsText(runs: runs.isEmpty ? [.plain(" ")] : runs, baseSize: theme.size(.s), baseColor: theme.text, lineHeight: 1.5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .janusSurface(theme.field, cornerRadius: 10, border: theme.line)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func highlighted(_ text: String, color: Color) -> InlineRun {
        // Keep trailing whitespace outside the highlight.
        let trimmed = text.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        return InlineRun(text: trimmed, color: theme.text, fill: color.opacity(0.22), horizontalPadding: 2, cornerRadius: 4)
    }
}

/// One proposed set of tags and folder for an untagged snippet, accepted or skipped on its own.
private struct TagSuggestionRow: View {
    @EnvironmentObject private var store: JanusStore
    var suggestion: TagFolderSuggestion
    var theme: JanusTheme

    var body: some View {
        let library = store.library
        let title = store.maintenanceSnippetLabel(suggestion.snippetID)
        let tags = suggestion.tagIDs.compactMap { id in library.manifest.tags.first { $0.id == id } }
        let folder = suggestion.folderID.flatMap { id in library.manifest.folders.first { $0.id == id } }

        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .janusFont(theme, .s, .semibold)
                    .lineLimit(1)
                FlowLayout(spacing: 6, rowSpacing: 6) {
                    ForEach(tags) { tag in
                        StatusCapsule(label: "# \(tag.name)", color: Color(hex: tag.colorHex), theme: theme)
                    }
                    ForEach(suggestion.newTagNames, id: \.self) { name in
                        StatusCapsule(label: "+ # \(name)", color: theme.accent, theme: theme, fill: theme.tint)
                    }
                    if let folder {
                        HStack(spacing: 4) {
                            Image(systemName: "folder")
                                .font(.system(size: theme.size(.xs) - 1, weight: .semibold))
                            Text(folder.name)
                                .janusFont(theme, .xs, .emphasized)
                                .lineLimit(1)
                        }
                        .foregroundStyle(theme.muted)
                        .fixedSize()
                        .padding(.horizontal, 9)
                        .padding(.vertical, 2)
                        .background(theme.surface, in: Capsule(style: .continuous))
                    }
                }
                if !suggestion.reason.isEmpty {
                    Text(suggestion.reason)
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.faint)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HealthActionButton(title: "Skip", theme: theme) { store.skipTagFolderSuggestion(suggestion) }
            HealthActionButton(title: "Accept", role: .primary, theme: theme) { store.acceptTagFolderSuggestion(suggestion) }
        }
        .padding(.vertical, 9)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
        .accessibilityElement(children: .contain)
    }
}
