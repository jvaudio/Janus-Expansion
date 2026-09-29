import JanusCore
import SwiftUI

/// Sync: a status banner tinted by phase, the GitHub repository, setup steps, and the
/// reviewed preview and timeline once a sync has run.
struct SyncSettingsPage: View {
    @EnvironmentObject private var store: JanusStore
    var theme: JanusTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            statusBanner

            if let preview = store.pendingGitHubSyncPreview {
                SyncPreviewGroup(preview: preview, theme: theme)
            }

            SettingsGroup(title: "GitHub repository", theme: theme) {
                SettingsFieldRow(
                    label: "Remote URL",
                    labelWidth: 110,
                    text: Binding(
                        get: { store.library.manifest.settings.githubRemote ?? "" },
                        set: { store.updateGitHubRemote($0) }
                    ),
                    placeholder: "https://github.com/you/janus-snippets.git",
                    theme: theme
                )
                GroupedDivider(theme: theme)
                SettingsFieldRow(
                    label: "Branch",
                    labelWidth: 110,
                    text: Binding(
                        get: { store.library.manifest.settings.githubBranch },
                        set: { store.updateGitHubBranch($0) }
                    ),
                    placeholder: "main",
                    theme: theme,
                    inputWidth: 180
                ) {
                    Spacer(minLength: 0)
                    Button("Direct Sync Now") {
                        store.startGitHubSync()
                    }
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 15, verticalPadding: 7))
                    .disabled(isBusy)
                    .help("Push and pull in one step. Preview first when remote changes are expected.")
                }
            }

            SettingsGroup(title: "Setup", theme: theme) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(Self.setupSteps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .top, spacing: 12) {
                            Text("\(index + 1)")
                                .janusFont(theme, .xs, .heavy)
                                .foregroundStyle(theme.accent)
                                .frame(width: theme.s(24), height: theme.s(24))
                                .background(theme.tint, in: Circle())
                            Text(step)
                                .janusFont(theme, .m, lineHeight: 1.5)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 11)
                        SettingsRowRule(theme: theme)
                    }
                    Text("\(Image(systemName: "exclamationmark.triangle")) Never put tokens in the remote URL. Use SSH, Git Credential Manager, or the macOS credential helper.")
                        .janusFont(theme, .s, .semibold, lineHeight: 1.45)
                        .foregroundStyle(theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 12)
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 18)
            }

            if !store.gitHubSyncTimeline.isEmpty {
                SyncTimelineGroup(events: store.gitHubSyncTimeline, theme: theme)
            }
        }
    }

    private static let setupSteps = [
        "Create a private GitHub repository, for example janus-snippets.",
        "Paste the clone URL above. SSH works with your key; HTTPS works with a cached credential.",
        "Verify access in Terminal with git ls-remote <repo-url> — Janus disables interactive Git prompts.",
        "Preview Sync shows uploads, downloads, conflicts, and trust changes. Apply Reviewed commits and pushes."
    ]

    private var isBusy: Bool {
        store.isPreviewingGitHubSync || store.syncState == .syncing || store.syncState == .checking
    }

    private var canApplyReviewed: Bool {
        guard let preview = store.pendingGitHubSyncPreview else { return false }
        return !preview.hasBlockingConflicts && !isBusy
    }

    // MARK: Status banner

    private struct Status {
        var label: String
        var subtitle: String
        var color: Color
    }

    private var status: Status {
        let branch = store.library.manifest.settings.githubBranch
        if let preview = store.pendingGitHubSyncPreview, !isBusy {
            if preview.hasBlockingConflicts {
                return Status(
                    label: "Conflicts need resolution",
                    subtitle: "Choose how to resolve each conflict below. Apply Reviewed stays off until every conflict is resolved.",
                    color: theme.warn
                )
            }
            return Status(
                label: "Review ready",
                subtitle: "Previewed against the remote. Remote action, trust, regex, or app-scope changes stay review-required.",
                color: theme.accent
            )
        }

        switch store.syncState {
        case .notConfigured:
            return Status(label: "Not configured", subtitle: "Add a remote URL and branch before previewing sync.", color: theme.muted)
        case .checking:
            return Status(label: "Checking sync", subtitle: "Building a preview against the remote…", color: theme.accent)
        case .syncing:
            return Status(label: "Syncing", subtitle: "Pushing and pulling reviewed changes…", color: theme.accent)
        case .synced:
            return Status(label: "Up to date", subtitle: "Last synced just now · \(branch). Local and remote match.", color: theme.ok)
        case .unsynced:
            return Status(
                label: "Unsynced changes",
                subtitle: "You have local edits that aren’t on the remote yet. Preview to review before applying.",
                color: theme.warn
            )
        case let .error(message):
            return Status(label: "Sync needs attention", subtitle: message, color: theme.bad)
        }
    }

    private var statusBanner: some View {
        let status = status
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                // CSS `flex: 1; min-width: 240px`: the buttons wrap below only when the text
                // would get narrower than that.
                statusText(status)
                    .frame(minWidth: 240, idealWidth: 240, maxWidth: .infinity, alignment: .leading)
                statusButtons
            }
            VStack(alignment: .leading, spacing: 16) {
                statusText(status)
                    .frame(maxWidth: .infinity, alignment: .leading)
                statusButtons
            }
        }
        .padding(.vertical, 19)
        .padding(.horizontal, 21)
        .janusSurface(status.color.opacity(0.10), cornerRadius: 18, border: status.color.opacity(0.32))
    }

    private func statusText(_ status: Status) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(status.label)
                .janusFont(theme, .l, .bold)
                .foregroundStyle(status.color)
            Text(status.subtitle)
                .janusFont(theme, .s, lineHeight: 1.45)
                .foregroundStyle(theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            if let preview = store.pendingGitHubSyncPreview, !isBusy {
                FlowLayout(spacing: 8, rowSpacing: 8) {
                    diffCapsule("↑ \(preview.uploadCount) to upload", color: theme.accent, fill: theme.tint)
                    diffCapsule("↓ \(preview.downloadCount) to download", color: theme.accent, fill: theme.tint)
                    let conflictColor = preview.conflictCount == 0 ? theme.ok : theme.warn
                    diffCapsule(
                        preview.conflictCount == 1 ? "1 conflict" : "\(preview.conflictCount) conflicts",
                        color: conflictColor,
                        fill: conflictColor.opacity(0.14)
                    )
                }
                .padding(.top, 12)
            }
        }
    }

    private func diffCapsule(_ label: String, color: Color, fill: Color) -> some View {
        StatusCapsule(label: label, color: color, theme: theme, textStyle: .xs, weight: .emphasized, horizontalPadding: 11, verticalPadding: 4, fill: fill)
    }

    private var statusButtons: some View {
        HStack(spacing: 8) {
            Button(store.isPreviewingGitHubSync ? "Previewing…" : "Preview Sync") {
                store.previewGitHubSync()
            }
            // No border, so one more point of padding than Apply Reviewed keeps the pair level.
            .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .s, weight: .emphasized, horizontalPadding: 18, verticalPadding: 10))
            .disabled(isBusy)

            Button("Apply Reviewed") {
                store.startGitHubSync()
            }
            .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .emphasized, horizontalPadding: 18, verticalPadding: 9))
            .disabled(!canApplyReviewed)
            .help(canApplyReviewed ? "Commit and push the reviewed changes" : "Preview Sync first")
        }
        .fixedSize()
    }
}

// MARK: - Preview

/// The reviewed sync preview: counts, trust warnings, and each change with conflict choices.
private struct SyncPreviewGroup: View {
    var preview: GitHubSyncPreview
    var theme: JanusTheme

    var body: some View {
        SettingsGroup(title: "Sync preview", theme: theme) {
            VStack(alignment: .leading, spacing: 12) {
                SettingsFactGrid(theme: theme) {
                    SettingsFactTile(label: "Local snippets", value: "\(preview.localSnippetCount)", theme: theme)
                    SettingsFactTile(label: "Remote snippets", value: "\(preview.remoteSnippetCount)", theme: theme)
                    SettingsFactTile(label: "Review required", value: "\(preview.reviewRequiredCount)", valueColor: preview.reviewRequiredCount > 0 ? theme.warn : nil, theme: theme)
                    SettingsFactTile(label: "Branch", value: preview.branch, theme: theme)
                }

                if preview.hasRemoteTrustChanges {
                    note("Remote action, package, trust, regex, or app-scope changes will remain review-required after sync.", color: theme.warn)
                }
                if preview.hasBlockingConflicts {
                    note("Conflicting snippets need explicit resolution before reviewed sync can apply.", color: theme.bad)
                }
                ForEach(preview.warnings, id: \.self) { warning in
                    note(warning, color: theme.warn)
                }
            }
            .padding(.vertical, 16)
            .padding(.horizontal, 18)

            let changes = preview.changes.filter { $0.kind != .unchanged }
            if changes.isEmpty {
                SettingsRowRule(theme: theme)
                Text("No changes. Local and remote libraries already match.")
                    .janusFont(theme, .s)
                    .foregroundStyle(theme.muted)
                    .padding(.vertical, 13)
                    .padding(.horizontal, 18)
            } else {
                ForEach(changes) { change in
                    SettingsRowRule(theme: theme)
                    SyncChangeRow(change: change, theme: theme)
                }
            }
        }
    }

    private func note(_ text: String, color: Color) -> some View {
        Text("\(Image(systemName: "exclamationmark.triangle")) \(text)")
            .janusFont(theme, .s, .semibold)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct SyncChangeRow: View {
    @EnvironmentObject private var store: JanusStore
    var change: GitHubSyncSnippetChange
    var theme: JanusTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                StatusCapsule(label: kindLabel, color: kindColor, theme: theme, textStyle: .xs, weight: .emphasized, horizontalPadding: 9, verticalPadding: 2)
                if change.requiresReview {
                    StatusCapsule(label: "Review", color: theme.warn, theme: theme, fillOpacity: 0.16)
                }
                Text(change.title)
                    .janusFont(theme, .m, .semibold)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            let titles = [change.localTitle.map { "Local: \($0)" }, change.remoteTitle.map { "Remote: \($0)" }].compactMap { $0 }
            if !titles.isEmpty {
                Text(titles.joined(separator: "   "))
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.muted)
            }
            if !triggerSummary.isEmpty {
                Text(triggerSummary)
                    .janusFont(theme, .xs, mono: true)
                    .foregroundStyle(theme.muted)
            }
            ForEach(change.reviewReasons, id: \.self) { reason in
                Text(reason)
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if change.kind == .conflict {
                FlowLayout(spacing: 6, rowSpacing: 6) {
                    resolutionButton("Keep Local", .keepLocal)
                    resolutionButton("Accept Remote", .acceptRemoteReviewRequired)
                    resolutionButton("Duplicate Remote", .duplicateRemote)
                    resolutionButton("Rename Local", .renameLocalTrigger)
                    resolutionButton("Disable Local", .disableLocal, kind: .destructive)
                    resolutionButton("Merge Bodies", .manualMerge)
                }
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func resolutionButton(
        _ title: String,
        _ choice: GitHubSyncConflictResolutionChoice,
        kind: PillKind = .outline
    ) -> some View {
        Button(title) {
            store.resolveGitHubSyncConflict(snippetID: change.snippetID, choice: choice)
        }
        .buttonStyle(PillButtonStyle(theme: theme, kind: kind, textStyle: .xs, weight: .semibold, horizontalPadding: 11, verticalPadding: 4))
    }

    private var kindLabel: String {
        switch change.kind {
        case .uploadLocal: "Upload"
        case .downloadRemote: "Download"
        case .unchanged: "Unchanged"
        case .conflict: "Conflict"
        }
    }

    private var kindColor: Color {
        switch change.kind {
        case .uploadLocal: theme.accent
        case .downloadRemote: theme.ok
        case .unchanged: theme.muted
        case .conflict: theme.bad
        }
    }

    private var triggerSummary: String {
        let local = change.localTriggerSummary.joined(separator: ", ")
        let remote = change.remoteTriggerSummary.joined(separator: ", ")

        switch (local.isEmpty, remote.isEmpty) {
        case (true, true):
            return ""
        case (false, true):
            return "Local triggers: \(local)"
        case (true, false):
            return "Remote triggers: \(remote)"
        case (false, false):
            return "Triggers: \(local == remote ? local : "\(local) → \(remote)")"
        }
    }
}

// MARK: - Timeline

private struct SyncTimelineGroup: View {
    var events: [GitHubSyncTimelineEvent]
    var theme: JanusTheme

    var body: some View {
        SettingsGroup(title: "Sync timeline", theme: theme) {
            ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
                if index > 0 {
                    GroupedDivider(theme: theme)
                }
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: icon(for: event.status))
                        .font(.system(size: theme.size(.s), weight: .semibold))
                        .foregroundStyle(color(for: event.status))
                        .frame(width: theme.s(18))
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(label(for: event.phase))
                                .janusFont(theme, .s, .semibold)
                            Spacer(minLength: 8)
                            Text(event.occurredAt, style: .time)
                                .janusFont(theme, .xs)
                                .foregroundStyle(theme.faint)
                        }
                        Text(event.message)
                            .janusFont(theme, .xs)
                            .foregroundStyle(theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        if let command = event.command {
                            Text(command)
                                .janusFont(theme, .xs, mono: true)
                                .foregroundStyle(theme.faint)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.vertical, 11)
                .padding(.horizontal, 18)
            }
        }
    }

    private func label(for phase: GitHubSyncTimelinePhase) -> String {
        switch phase {
        case .repositoryPrepared: "Repository"
        case .remoteConfigured: "Remote"
        case .remoteFetched: "Fetch"
        case .previewBuilt: "Preview"
        case .mergedLibrary: "Merge"
        case .libraryWritten: "Write"
        case .committed: "Commit"
        case .pushed: "Push"
        }
    }

    private func icon(for status: GitHubSyncTimelineStatus) -> String {
        switch status {
        case .started: "circle"
        case .succeeded: "checkmark.circle.fill"
        case .skipped: "minus.circle"
        case .failed: "xmark.circle.fill"
        }
    }

    private func color(for status: GitHubSyncTimelineStatus) -> Color {
        switch status {
        case .started: theme.info
        case .succeeded: theme.ok
        case .skipped: theme.faint
        case .failed: theme.bad
        }
    }
}
