import JanusCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: JanusStore
    @State private var accentHexDraft = ""
    @State private var accentHexInvalid = false

    var body: some View {
        TabView {
            general
                .tabItem { Label("General", systemImage: "gearshape") }

            permissions
                .tabItem { Label("Permissions", systemImage: "hand.raised") }

            sync
                .tabItem { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }

            theme
                .tabItem { Label("Theme", systemImage: "paintpalette") }

            channels
                .tabItem { Label("Channels", systemImage: "person.2") }

            ai
                .tabItem { Label("AI", systemImage: "sparkles") }

            packages
                .tabItem { Label("Packages", systemImage: "shippingbox") }
        }
        .frame(width: 720, height: 560)
        .padding()
        .onboardingAnchor(.settings)
        .accessibilityLabel("Janus Settings")
        .preferredColorScheme(JanusTheme.preferredColorScheme(for: store.library.manifest.settings.appearanceMode))
        .sheet(isPresented: $store.isImportSheetPresented) {
            EspansoImportSheet()
                .environmentObject(store)
        }
        .onAppear {
            accentHexDraft = store.library.manifest.settings.accentColorHex
        }
    }

    private var general: some View {
        Form {
            TextField("Default prefix", text: Binding(
                get: { store.library.manifest.settings.defaultPrefix },
                set: { store.library.manifest.settings.defaultPrefix = $0 }
            ))

            Toggle("Enable expansion", isOn: Binding(
                get: { store.library.manifest.settings.expansionEnabled },
                set: { store.library.manifest.settings.expansionEnabled = $0 }
            ))

            Toggle("Prefer rich paste when available", isOn: Binding(
                get: { store.library.manifest.settings.richPasteEnabled },
                set: { store.library.manifest.settings.richPasteEnabled = $0 }
            ))
        }
        .padding()
    }

    private var permissions: some View {
        PermissionsPane(expansionService: store.expansionService, activeTriggerSummary: store.activeTriggerSummary) {
            store.refreshExpansionPermission(prompt: true)
        } runManualExpansionTest: {
            store.runManualExpansionTest()
        }
    }

    private var sync: some View {
        Form {
            Section("GitHub Repository") {
                TextField("Remote URL", text: Binding(
                    get: { store.library.manifest.settings.githubRemote ?? "" },
                    set: { store.updateGitHubRemote($0) }
                ))
                .textFieldStyle(.roundedBorder)

                TextField("Branch", text: Binding(
                    get: { store.library.manifest.settings.githubBranch },
                    set: { store.updateGitHubBranch($0) }
                ))
                .textFieldStyle(.roundedBorder)

                LabeledContent("Status", value: store.syncStatus)
                LabeledContent("Indicator") {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(syncIndicatorColor)
                            .frame(width: 9, height: 9)
                        Text(store.syncState.label)
                    }
                }

                HStack {
                    Button {
                        store.previewGitHubSync()
                    } label: {
                        Label(store.isPreviewingGitHubSync ? "Building Preview" : "Preview Sync", systemImage: "doc.text.magnifyingglass")
                    }
                    .disabled(store.isPreviewingGitHubSync)

                    Button {
                        store.startGitHubSync()
                    } label: {
                        Label("Apply Reviewed Sync", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(store.pendingGitHubSyncPreview?.hasBlockingConflicts ?? true)
                }
            }

            if let preview = store.pendingGitHubSyncPreview {
                SyncPreviewSection(preview: preview)
            }

            if !store.gitHubSyncTimeline.isEmpty {
                SyncTimelineSection(events: store.gitHubSyncTimeline)
            }

            Section("Direct Sync") {
                Button {
                    store.startGitHubSync()
                } label: {
                    Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                }
                Text("Direct sync is available for recovery and existing workflows. Preview first when remote changes are expected.")
                    .foregroundStyle(.secondary)
            }

            Section("Setup") {
                Text("1. Create a private GitHub repository for Janus, for example `janus-snippets`.")
                Text("2. Paste the repository clone URL above. SSH URLs work if your SSH key is already added to GitHub. HTTPS URLs work if Git can use a cached GitHub credential or personal access token.")
                Text("3. Before syncing from Janus, verify the URL in Terminal with `git ls-remote <repo-url>`. Janus disables interactive Git prompts, so credentials need to be available first.")
                Text("4. Preview Sync shows uploads, downloads, conflicts, and remote trust changes. Apply Reviewed Sync stores `library.json`, merges snippets by newest update time, commits, and pushes to the selected branch.")
                Text("Do not put tokens in the remote URL. Use SSH, Git Credential Manager, or the macOS Git credential helper instead.")
                    .foregroundStyle(.secondary)
                Link("GitHub authentication docs", destination: URL(string: "https://docs.github.com/en/authentication")!)
            }
        }
        .padding()
    }

    private var syncIndicatorColor: Color {
        switch store.syncState {
        case .synced:
            return .green
        case .unsynced:
            return .orange
        case .checking, .syncing:
            return .blue
        case .error:
            return .red
        case .notConfigured:
            return .secondary
        }
    }

    private var theme: some View {
        Form {
            Section("Appearance") {
                Picker("Mode", selection: Binding(
                    get: { store.library.manifest.settings.appearanceMode },
                    set: { store.updateAppearanceMode($0) }
                )) {
                    ForEach(AppearanceMode.allCases, id: \.self) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("Accent Color") {
                TextField("Hex value", text: Binding(
                    get: { accentHexDraft },
                    set: { value in
                        accentHexDraft = value
                        accentHexInvalid = !store.updateAccentColorHex(value)
                    }
                ))
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    if let normalized = ThemeColorValidator.normalizedHex(accentHexDraft) {
                        accentHexDraft = normalized
                        _ = store.updateAccentColorHex(normalized)
                        accentHexInvalid = false
                    }
                }

                if accentHexInvalid {
                    Text("Enter a valid 3 or 6 digit hex color, such as #7C6DFF.")
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                HStack(spacing: 10) {
                    ForEach(accentSwatches, id: \.self) { hex in
                        Button {
                            accentHexDraft = hex
                            _ = store.updateAccentColorHex(hex)
                            accentHexInvalid = false
                        } label: {
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 24, height: 24)
                                .overlay {
                                    Circle()
                                        .stroke(store.library.manifest.settings.accentColorHex == hex ? Color.primary : Color.clear, lineWidth: 2)
                                }
                        }
                        .buttonStyle(.plain)
                        .help(hex)
                    }
                }

                HStack(spacing: 12) {
                    Text("Preview")
                        .foregroundStyle(.secondary)
                    Text(":gm")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(hex: store.library.manifest.settings.accentColorHex))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(hex: store.library.manifest.settings.accentColorHex).opacity(0.18), in: Capsule())
                    Button("Primary Action") {}
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: store.library.manifest.settings.accentColorHex))
                }
            }
        }
        .padding()
    }

    private var accentSwatches: [String] {
        ["#7C6DFF"] + store.library.manifest.tags.map(\.colorHex)
    }

    private var packages: some View {
        Form {
            Toggle("Require trust for package actions", isOn: Binding(
                get: { store.library.manifest.settings.packageActionsRequireTrust },
                set: { store.library.manifest.settings.packageActionsRequireTrust = $0 }
            ))

            if store.library.manifest.packages.isEmpty {
                ContentUnavailableView("No Packages", systemImage: "shippingbox", description: Text("Import an Espanso package to manage trust and updates here."))
            } else {
                ForEach(store.library.manifest.packages) { package in
                    PackageSettingsRow(package: package)
                }
            }

            if !store.library.manifest.packageRollbackSnapshots.isEmpty {
                Section("Rollback Snapshots") {
                    ForEach(store.library.manifest.packageRollbackSnapshots) { snapshot in
                        PackageRollbackSnapshotRow(snapshot: snapshot)
                    }
                }
            }
        }
        .padding()
    }

    private var channels: some View {
        Form {
            Section("Subscriptions") {
                Button {
                    store.addTeamChannelSubscription()
                } label: {
                    Label("Subscribe to Team Channel", systemImage: "plus")
                }

                Text("Team channels are read-only subscriptions in this build. Personal snippets stay separate from shared channel updates.")
                    .foregroundStyle(.secondary)
            }

            ForEach(store.channelSummaries) { summary in
                ChannelSettingsRow(summary: summary)
            }
        }
        .padding()
    }

    private var ai: some View {
        Form {
            Section("AI Assistance") {
                Toggle("Enable AI-assisted drafting", isOn: Binding(
                    get: { store.library.manifest.settings.aiAssistance.isEnabled },
                    set: { store.setAIAssistanceEnabled($0) }
                ))

                TextField("Provider", text: Binding(
                    get: { store.library.manifest.settings.aiAssistance.providerName },
                    set: { store.updateAIProviderName($0) }
                ))
                .textFieldStyle(.roundedBorder)

                TextField("Model", text: Binding(
                    get: { store.library.manifest.settings.aiAssistance.modelName },
                    set: { store.updateAIModelName($0) }
                ))
                .textFieldStyle(.roundedBorder)

                TextField("Endpoint description", text: Binding(
                    get: { store.library.manifest.settings.aiAssistance.endpointDescription },
                    set: { store.updateAIEndpointDescription($0) }
                ))
                .textFieldStyle(.roundedBorder)

                TextField("Keychain or environment reference", text: Binding(
                    get: { store.library.manifest.settings.aiAssistance.apiKeyReference ?? "" },
                    set: { store.updateAIKeyReference($0) }
                ))
                .textFieldStyle(.roundedBorder)

                LabeledContent("Status", value: store.library.manifest.settings.aiAssistance.isConfigured ? "Configured" : "Incomplete")
            }

            Section("Review Boundary") {
                Text("AI drafts are user-invoked, stored separately from snippets, and require review before saving or inserting.")
                Text("Deterministic expansion, template rendering, and trigger matching do not depend on AI.")
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
    }
}

private struct SyncTimelineSection: View {
    var events: [GitHubSyncTimelineEvent]

    var body: some View {
        Section("Sync Timeline") {
            ForEach(events) { event in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: icon(for: event.status))
                        .foregroundStyle(color(for: event.status))
                        .frame(width: 18)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(label(for: event.phase))
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(event.occurredAt, style: .time)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Text(event.message)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if let command = event.command {
                            Text(command)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(.vertical, 3)
            }
        }
    }

    private func label(for phase: GitHubSyncTimelinePhase) -> String {
        switch phase {
        case .repositoryPrepared:
            return "Repository"
        case .remoteConfigured:
            return "Remote"
        case .remoteFetched:
            return "Fetch"
        case .previewBuilt:
            return "Preview"
        case .mergedLibrary:
            return "Merge"
        case .libraryWritten:
            return "Write"
        case .committed:
            return "Commit"
        case .pushed:
            return "Push"
        }
    }

    private func icon(for status: GitHubSyncTimelineStatus) -> String {
        switch status {
        case .started:
            return "circle"
        case .succeeded:
            return "checkmark.circle.fill"
        case .skipped:
            return "minus.circle"
        case .failed:
            return "xmark.circle.fill"
        }
    }

    private func color(for status: GitHubSyncTimelineStatus) -> Color {
        switch status {
        case .started:
            return .blue
        case .succeeded:
            return .green
        case .skipped:
            return .secondary
        case .failed:
            return .red
        }
    }
}

private struct ChannelSettingsRow: View {
    @EnvironmentObject private var store: JanusStore
    var summary: LibraryChannelSummary

    var body: some View {
        Section(summary.channel.name) {
            LabeledContent("Kind", value: summary.channel.kind.label)
            LabeledContent("Trust policy", value: summary.channel.trustPolicy.label)
            LabeledContent("Edit rights", value: summary.channel.editRights.label)
            LabeledContent("Update policy", value: summary.channel.updatePolicy.label)
            LabeledContent("Snippets", value: "\(summary.snippetCount)")
            LabeledContent("Review required", value: "\(summary.reviewRequiredCount)")
            LabeledContent("Pending reviews", value: "\(store.pendingReviewCount(for: summary.channel.id))")

            if let owner = summary.channel.owner {
                LabeledContent("Owner", value: owner.contact.map { "\(owner.name) <\($0)>" } ?? owner.name)
            }

            if let provenance = summary.channel.provenanceNote, !provenance.isEmpty {
                Text(provenance)
                    .foregroundStyle(.secondary)
            }

            if summary.channel.kind != .personal {
                Button(role: .destructive) {
                    store.unsubscribeChannel(summary.channel.id)
                } label: {
                    Label("Unsubscribe", systemImage: "minus.circle")
                }
            }
        }
    }
}

private struct SyncPreviewSection: View {
    var preview: GitHubSyncPreview

    var body: some View {
        Section("Sync Preview") {
            LabeledContent("Branch", value: preview.branch)
            LabeledContent("Local snippets", value: "\(preview.localSnippetCount)")
            LabeledContent("Remote snippets", value: "\(preview.remoteSnippetCount)")
            LabeledContent("Uploads", value: "\(preview.uploadCount)")
            LabeledContent("Downloads", value: "\(preview.downloadCount)")
            LabeledContent("Conflicts", value: "\(preview.conflictCount)")
            LabeledContent("Review required", value: "\(preview.reviewRequiredCount)")

            if preview.hasRemoteTrustChanges {
                Label("Remote action, package, trust, regex, or app-scope changes will remain review-required after sync.", systemImage: "checkmark.shield")
                    .foregroundStyle(.orange)
            }

            if preview.hasBlockingConflicts {
                Label("Conflicting snippets need explicit resolution before reviewed sync can apply.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            }

            ForEach(preview.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }

            if preview.changes.isEmpty {
                ContentUnavailableView("No Changes", systemImage: "checkmark.circle", description: Text("Local and remote libraries already match."))
            } else {
                ForEach(preview.changes.filter { $0.kind != .unchanged }) { change in
                    SyncPreviewChangeRow(change: change)
                }
            }
        }
    }
}

private struct SyncPreviewChangeRow: View {
    var change: GitHubSyncSnippetChange

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Label(kindLabel, systemImage: kindIcon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(kindColor)

                Spacer()

                if change.requiresReview {
                    Label("Review", systemImage: "checkmark.shield")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            }

            Text(change.title)
                .font(.headline)

            HStack(spacing: 12) {
                if let localTitle = change.localTitle {
                    Text("Local: \(localTitle)")
                }
                if let remoteTitle = change.remoteTitle {
                    Text("Remote: \(remoteTitle)")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if !triggerSummary.isEmpty {
                Text(triggerSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !change.reviewReasons.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(change.reviewReasons, id: \.self) { reason in
                        Text(reason)
                    }
                }
                .font(.caption)
                .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 5)
    }

    private var kindLabel: String {
        switch change.kind {
        case .uploadLocal:
            return "Upload local"
        case .downloadRemote:
            return "Download remote"
        case .unchanged:
            return "Unchanged"
        case .conflict:
            return "Conflict"
        }
    }

    private var kindIcon: String {
        switch change.kind {
        case .uploadLocal:
            return "arrow.up.circle"
        case .downloadRemote:
            return "arrow.down.circle"
        case .unchanged:
            return "checkmark.circle"
        case .conflict:
            return "exclamationmark.triangle"
        }
    }

    private var kindColor: Color {
        switch change.kind {
        case .uploadLocal:
            return .blue
        case .downloadRemote:
            return .green
        case .unchanged:
            return .secondary
        case .conflict:
            return .red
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
            return "Triggers: \(local == remote ? local : "\(local) -> \(remote)")"
        }
    }
}

private struct PackageSettingsRow: View {
    @EnvironmentObject private var store: JanusStore
    var package: PackageRecord

    var body: some View {
        Section(package.title) {
            LabeledContent("Name", value: package.name)
            if let version = package.version {
                LabeledContent("Version", value: version)
            }
            if let author = package.author {
                LabeledContent("Author", value: author)
            }
            LabeledContent("Source", value: sourceLabel)
            if let channel = packageChannel {
                LabeledContent("Channel", value: channel.name)
                LabeledContent("Channel trust", value: channel.trustPolicy.label)
                LabeledContent("Update policy", value: channel.updatePolicy.label)
            }
            LabeledContent("Trust", value: package.trust.rawValue)
            if package.isPinned {
                LabeledContent("Pinned", value: package.pinnedVersion ?? package.version ?? "Installed version")
            }
            LabeledContent("Snippets", value: "\(snippetCount)")
            LabeledContent("Pending reviews", value: "\(store.pendingReviewCount(for: package))")
            LabeledContent("Rollback snapshots", value: "\(store.rollbackSnapshotCount(for: package.id))")

            if !package.packageDescription.isEmpty {
                Text(package.packageDescription)
                    .foregroundStyle(.secondary)
            }

            if !package.warnings.isEmpty {
                DisclosureGroup("Warnings (\(package.warnings.count))") {
                    ForEach(package.warnings, id: \.self) { warning in
                        Text(warning)
                            .foregroundStyle(.orange)
                    }
                }
            }

            HStack {
                Button {
                    store.previewPackageUpdate(package)
                } label: {
                    Label("Update", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(package.isPinned)
                .help(package.isPinned ? "Unpin this package before checking for updates." : "Preview package updates before applying them.")

                Button {
                    store.setPackagePinned(package.id, isPinned: !package.isPinned)
                } label: {
                    Label(package.isPinned ? "Unpin" : "Pin Version", systemImage: package.isPinned ? "pin.slash" : "pin")
                }

                Button {
                    store.rollbackPackage(package.id)
                } label: {
                    Label("Restore Snapshot", systemImage: "clock.arrow.circlepath")
                }
                .disabled(store.packageRollbackSnapshot(for: package.id) == nil)

                Button {
                    store.trustPackage(package.id)
                } label: {
                    Label("Trust Package", systemImage: "checkmark.shield")
                }
                .disabled(package.trust == .trusted)

                Button(role: .destructive) {
                    store.uninstallPackage(package.id)
                } label: {
                    Label("Uninstall", systemImage: "trash")
                }
            }
        }
    }

    private var snippetCount: Int {
        store.library.snippets.filter { $0.packageProvenance?.packageID == package.id }.count
    }

    private var packageChannel: LibraryChannel? {
        guard let channelID = package.channelID else { return nil }
        return store.library.manifest.channels.first { $0.id == channelID }
    }

    private var sourceLabel: String {
        switch package.source {
        case let .espansoHub(name):
            return "Espanso Hub: \(name)"
        case let .git(url):
            return "Git: \(url)"
        case let .local(path):
            return "Local: \(path)"
        }
    }
}

private struct PackageRollbackSnapshotRow: View {
    @EnvironmentObject private var store: JanusStore
    var snapshot: PackageRollbackSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(snapshot.package.title, systemImage: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(snapshot.capturedAt, style: .date)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                if let version = snapshot.package.version {
                    Text("Version \(version)")
                }
                Text("\(snapshot.snippets.count) snippets")
                Text(snapshot.package.trust.rawValue)
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            Button {
                store.rollbackPackage(snapshotID: snapshot.id)
            } label: {
                Label("Restore Package", systemImage: "arrow.uturn.backward")
            }
        }
        .padding(.vertical, 4)
    }
}

private struct PermissionsPane: View {
    @ObservedObject var expansionService: ExpansionService
    var activeTriggerSummary: String
    var refresh: () -> Void
    var runManualExpansionTest: () -> Void

    var body: some View {
        Form {
            LabeledContent("Accessibility", value: expansionService.isAccessibilityTrusted ? "Granted" : "Required")
            LabeledContent("Input Monitoring", value: expansionService.isInputMonitoringTrusted ? "Granted" : "Required")
            LabeledContent("Post Events", value: expansionService.isPostEventTrusted ? "Granted" : "Required")
            LabeledContent("Expansion Monitor", value: expansionService.isMonitoring ? "Running" : "Stopped")
            LabeledContent("Monitor Source", value: expansionService.monitorSource)
            LabeledContent("Observed Keys", value: "\(expansionService.observedKeyCount)")
            LabeledContent("Last Key", value: expansionService.lastObservedInput)
            LabeledContent("Active Triggers", value: activeTriggerSummary)
            LabeledContent("Last Status", value: expansionService.lastExpansionStatus)

            Button("Refresh Permissions") {
                refresh()
            }

            Button("Test :gm Expansion") {
                runManualExpansionTest()
            }

            Text("Janus needs Input Monitoring to see typed shortcuts, Accessibility/Post Events to delete the trigger and paste the expansion.")
                .foregroundStyle(.secondary)
        }
        .padding()
    }
}
