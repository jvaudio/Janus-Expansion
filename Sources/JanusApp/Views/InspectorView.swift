import JanusCore
import SwiftUI

struct InspectorView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    var snippet: Snippet

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)

        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                InspectorSection("Triggers", theme: theme) {
                    ForEach(snippet.triggers) { trigger in
                        TriggerEditorRow(snippet: snippet, trigger: trigger, theme: theme)
                    }

                    Button {
                        store.updateSelectedSnippet {
                            $0.triggers.append(SnippetTrigger(kind: .prefix, value: "shortcut", usesDefaultPrefix: true))
                        }
                    } label: {
                        Label("Add Trigger", systemImage: "plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(InspectorButtonStyle(theme: theme))
                }
                .onboardingAnchor(.triggers)

                InspectorSection("Tags", theme: theme) {
                    ForEach(store.library.manifest.tags) { tag in
                        TagToggleRow(tag: tag, snippet: snippet, theme: theme)
                    }
                }
                .onboardingAnchor(.tags)

                InspectorSection("Preview", theme: theme) {
                    Button {
                        store.showSnippetTestHarness()
                    } label: {
                        Label("Test Snippet", systemImage: "play.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(InspectorButtonStyle(theme: theme))
                    .onboardingAnchor(.snippetTest)
                    .accessibilityLabel("Test Snippet")
                }

                InspectorSection("App Scope", theme: theme) {
                    if snippet.appScopes.isEmpty {
                        HStack {
                            Image(systemName: "globe")
                                .foregroundStyle(theme.accent)
                            Text("Available in all apps")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundStyle(theme.subtleText)
                        }
                        .padding(10)
                        .background(theme.elevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(theme.border, lineWidth: 1)
                        }
                    } else {
                        ForEach(snippet.appScopes, id: \.self) { scope in
                            AppScopeEditorRow(scope: scope, theme: theme)
                        }
                    }

                    HStack {
                        Button {
                            store.captureCurrentAppScope()
                        } label: {
                            Label("Current App", systemImage: "scope")
                        }
                        .buttonStyle(InspectorButtonStyle(theme: theme))

                        Button {
                            store.addBlankAppScope()
                        } label: {
                            Label("Add Rule", systemImage: "plus")
                        }
                        .buttonStyle(InspectorButtonStyle(theme: theme))
                    }
                }
                .onboardingAnchor(.appScope)

                InspectorSection("Package Trust", theme: theme) {
                    if let channel = channel(for: snippet) {
                        TrustInfoRow(label: "Channel", value: "\(channel.name) · \(channel.trustPolicy.label)", theme: theme)
                    }
                    TrustInfoRow(label: "Package", value: snippet.packageProvenance?.packageName ?? "Local", theme: theme)
                    HStack {
                        Text("Trust")
                            .foregroundStyle(theme.mutedText)
                        Spacer()
                        TrustPill(trust: snippet.trust)
                    }

                    if snippet.trust == .packageReviewRequired {
                        Button {
                            store.trustSelectedAction()
                        } label: {
                            Label("Trust Action", systemImage: "checkmark.shield")
                        }
                    }
                }
                .onboardingAnchor(.packageTrust)

                InspectorSection("Review", theme: theme) {
                    let records = store.reviewRecords(for: snippet.id)
                    HStack {
                        Button {
                            store.flagSelectedSnippetOutdated()
                        } label: {
                            Label("Flag Outdated", systemImage: "flag")
                        }
                        .buttonStyle(InspectorButtonStyle(theme: theme))

                        Button {
                            store.requestSelectedSnippetPromotion()
                        } label: {
                            Label("Promote", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(InspectorButtonStyle(theme: theme))
                    }

                    Button {
                        store.createReviewForSelectedSnippet()
                    } label: {
                        Label("Request Review", systemImage: "checkmark.shield")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(InspectorButtonStyle(theme: theme))

                    if records.isEmpty {
                        Text("No review records.")
                            .font(.caption)
                            .foregroundStyle(theme.mutedText)
                    } else {
                        ForEach(records.prefix(3)) { record in
                            HStack {
                                Label(record.kind.label, systemImage: record.kind.systemImage)
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                Text(record.status.label)
                                    .font(.caption)
                                    .foregroundStyle(theme.mutedText)
                            }
                            Text(record.title)
                                .font(.caption)
                                .foregroundStyle(theme.mutedText)
                        }
                    }
                }

                if let action = snippet.action {
                    InspectorSection("Action Source", theme: theme) {
                        ActionReviewCard(snippet: snippet, action: action, theme: theme)
                        Text(action.source)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
        }
        .background(theme.pane)
        .accessibilityLabel("Snippet inspector")
    }

    private func channel(for snippet: Snippet) -> LibraryChannel? {
        let channelID = LibraryChannelService.channelID(for: snippet)
        return store.library.manifest.channels.first { $0.id == channelID }
    }
}

private struct ActionReviewCard: View {
    @EnvironmentObject private var store: JanusStore
    var snippet: Snippet
    var action: ActionDefinition
    var theme: JanusTheme

    var body: some View {
        let grant = store.actionPermissionGrant(for: snippet)
        let policy = store.actionExecutionPolicy(for: snippet)
        let summary = ActionExecutionService.reviewSummary(for: snippet, policy: policy)
        let recentLogs = store.recentActionLogs(for: snippet.id)

        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(action.kind.rawValue, systemImage: "bolt.shield")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(summary.validation.status.rawValue)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(statusColor(summary.validation.status))
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                reviewRow("Timeout", "\(formattedTimeout(action.timeoutSeconds))")
                reviewRow("Executor", executorStatus(for: action.kind))
                reviewRow("Provenance", provenanceText)
                reviewRow("Trust", snippet.trust.rawValue)
            }
            .font(.caption)

            if summary.requestedCapabilities.isEmpty {
                Text("No elevated capabilities requested.")
                    .font(.caption)
                    .foregroundStyle(theme.mutedText)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(summary.requestedCapabilities, id: \.self) { capability in
                        Text(capability.rawValue)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.16), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }
            }

            Text(summary.validation.message)
                .font(.caption)
                .foregroundStyle(theme.mutedText)

            if !summary.requestedCapabilities.isEmpty {
                HStack {
                    if let grant {
                        Label("Granted \(grant.capabilities.count) capabilities", systemImage: "checkmark.shield")
                            .font(.caption)
                            .foregroundStyle(.green)
                        Spacer()
                        Button(role: .destructive) {
                            store.revokeActionCapabilities(for: snippet.id)
                        } label: {
                            Label("Revoke", systemImage: "xmark.shield")
                        }
                    } else {
                        Button {
                            store.grantActionCapabilities(for: snippet)
                        } label: {
                            Label(grantButtonTitle(for: summary), systemImage: "checkmark.shield")
                        }
                        Spacer()
                    }
                }
                .buttonStyle(.bordered)
            }

            if summary.validation.status == .succeeded {
                Text(executionReadinessText(for: action.kind))
                    .font(.caption)
                    .foregroundStyle(theme.mutedText)
            }

            if !recentLogs.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Label("Recent runs", systemImage: "clock.arrow.circlepath")
                        .font(.caption.weight(.semibold))
                    ForEach(recentLogs) { log in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(statusColor(log.status))
                                .frame(width: 6, height: 6)
                            Text(log.executedAt, style: .time)
                                .font(.caption2)
                                .foregroundStyle(theme.mutedText)
                            Text(log.status.rawValue)
                                .font(.caption2.weight(.semibold))
                            Text(log.message)
                                .font(.caption2)
                                .lineLimit(1)
                                .foregroundStyle(theme.mutedText)
                        }
                    }
                }
            }

            if let keyMacro = summary.keyMacroAnalysis {
                KeyMacroReviewBlock(analysis: keyMacro, theme: theme)
            }

            if let javaScript = summary.javaScriptReview {
                JavaScriptReviewBlock(review: javaScript, theme: theme)
            }

            if summary.isImported {
                Text("Imported actions stay review-required until explicitly trusted.")
                    .font(.caption)
                    .foregroundStyle(theme.mutedText)
            }
        }
        .padding(10)
        .background(theme.elevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(theme.border, lineWidth: 1)
        }
    }

    private func statusColor(_ status: ActionExecutionStatus) -> Color {
        switch status {
        case .succeeded:
            return .green
        case .denied:
            return .orange
        case .failed, .timedOut:
            return .red
        }
    }

    private func grantButtonTitle(for summary: ActionReviewSummary) -> String {
        if summary.keyMacroAnalysis?.risk == .reviewRequired {
            return "Grant Reviewed Macro"
        }
        return "Grant Capabilities"
    }

    private var provenanceText: String {
        guard let provenance = snippet.packageProvenance else {
            return "Personal library"
        }
        return [provenance.packageName, provenance.sourcePath]
            .compactMap { value in
                guard let value, !value.isEmpty else { return nil }
                return value
            }
            .joined(separator: " - ")
    }

    private func reviewRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(theme.mutedText)
            Text(value)
                .textSelection(.enabled)
        }
    }

    private func executionReadinessText(for kind: ActionKind) -> String {
        switch kind {
        case .shell, .script, .javaScript:
            return "Grant is recorded. This action can run through the constrained executor."
        case .keyMacro:
            return "Grant is recorded. Key macro emission remains disabled until the app executor is enabled."
        case .form, .variable:
            return "Grant is recorded. This action type remains disabled until its executor is enabled."
        }
    }

    private func executorStatus(for kind: ActionKind) -> String {
        switch kind {
        case .shell:
            return "Shell enabled"
        case .script:
            return "AppleScript enabled"
        case .javaScript:
            return "Sandboxed JavaScript enabled"
        case .keyMacro:
            return "Key events disabled"
        case .form, .variable:
            return "Disabled"
        }
    }

    private func formattedTimeout(_ timeoutSeconds: TimeInterval) -> String {
        timeoutSeconds == floor(timeoutSeconds)
            ? "\(Int(timeoutSeconds))s"
            : "\(timeoutSeconds)s"
    }
}

private struct JavaScriptReviewBlock: View {
    var review: JavaScriptSandboxReview
    var theme: JanusTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label("Sandboxed JavaScript", systemImage: "curlybraces")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(review.isAllowed ? "Allowed" : "Denied")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(review.isAllowed ? .green : .red)
            }

            Text(review.message)
                .font(.caption)
                .foregroundStyle(theme.mutedText)

            if !review.deniedPatterns.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(review.deniedPatterns, id: \.self) { pattern in
                        Text(pattern)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.red.opacity(0.14), in: Capsule())
                            .foregroundStyle(.red)
                    }
                }
            }
        }
        .padding(9)
        .background(theme.pane, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(theme.border, lineWidth: 1)
        }
    }
}

private struct KeyMacroReviewBlock: View {
    var analysis: KeyMacroAnalysis
    var theme: JanusTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label("Key Macro", systemImage: "keyboard")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(analysis.risk == .low ? "Low Risk" : "Review")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(analysis.risk == .low ? .green : .orange)
            }

            Text(analysis.displaySequence.isEmpty ? "No steps" : analysis.displaySequence)
                .font(.caption.monospaced())
                .foregroundStyle(.primary)
                .textSelection(.enabled)

            ForEach(analysis.issues) { issue in
                Label(issue.message, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(9)
        .background(theme.pane, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(theme.border, lineWidth: 1)
        }
    }
}

private struct AppScopeEditorRow: View {
    @EnvironmentObject private var store: JanusStore
    var scope: AppScopeRule
    var theme: JanusTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(scope.isEnabled ? "Allowed App Rule" : "Blocked App Rule")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.subtleText)
                Spacer()
                MiniToggle(isOn: Binding(
                    get: { scope.isEnabled },
                    set: { value in
                        store.updateAppScope(scope) {
                            $0.isEnabled = value
                        }
                    }
                ), accent: theme.accent)
                Button(role: .destructive) {
                    store.deleteAppScope(scope)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Delete App Scope")
            }

            TextField("Bundle identifier", text: Binding(
                get: { scope.bundleIdentifier ?? "" },
                set: { value in
                    store.updateAppScope(scope) {
                        $0.bundleIdentifier = emptyToNil(value)
                    }
                }
            ))
            .textFieldStyle(.roundedBorder)

            TextField("Process name regex", text: Binding(
                get: { scope.processNameRegex ?? "" },
                set: { value in
                    store.updateAppScope(scope) {
                        $0.processNameRegex = emptyToNil(value)
                    }
                }
            ))
            .textFieldStyle(.roundedBorder)

            TextField("Window title regex", text: Binding(
                get: { scope.windowTitleRegex ?? "" },
                set: { value in
                    store.updateAppScope(scope) {
                        $0.windowTitleRegex = emptyToNil(value)
                    }
                }
            ))
            .textFieldStyle(.roundedBorder)
        }
        .padding(10)
        .background(theme.elevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(theme.border, lineWidth: 1)
        }
    }

    private func emptyToNil(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

private struct InspectorSection<Content: View>: View {
    var title: String
    var theme: JanusTheme
    @ViewBuilder var content: Content

    init(_ title: String, theme: JanusTheme, @ViewBuilder content: () -> Content) {
        self.title = title
        self.theme = theme
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.callout.weight(.semibold))
            VStack(alignment: .leading, spacing: 10) {
                content
            }
            .font(.callout)
            Rectangle().fill(theme.border).frame(height: 1).padding(.top, 12)
        }
    }
}

private struct TagToggleRow: View {
    @EnvironmentObject private var store: JanusStore
    var tag: SnippetTag
    var snippet: Snippet
    var theme: JanusTheme

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color(hex: tag.colorHex))
                .frame(width: 9, height: 9)
            Text(tag.name)
                .font(.callout)
            Spacer()
            MiniToggle(isOn: Binding(
                get: { snippet.tagIDs.contains(tag.id) },
                set: { isOn in
                    store.updateSelectedSnippet { editable in
                        if isOn {
                            if !editable.tagIDs.contains(tag.id) {
                                editable.tagIDs.append(tag.id)
                            }
                        } else {
                            editable.tagIDs.removeAll { $0 == tag.id }
                        }
                    }
                }
            ), accent: theme.accent)
        }
    }
}

private struct TrustInfoRow: View {
    var label: String
    var value: String
    var theme: JanusTheme

    var body: some View {
        HStack {
            Text(label)
                .foregroundStyle(theme.mutedText)
            Spacer()
            Text(value)
        }
    }
}

private struct TrustPill: View {
    var trust: TrustState

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(label)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.2), in: Capsule())
        .foregroundStyle(color)
    }

    private var label: String {
        switch trust {
        case .trusted:
            return "trusted"
        case .untrusted:
            return "blocked"
        case .packageReviewRequired:
            return "review"
        case .disabled:
            return "off"
        }
    }

    private var color: Color {
        switch trust {
        case .trusted:
            return .green
        case .untrusted:
            return .red
        case .packageReviewRequired:
            return .orange
        case .disabled:
            return .secondary
        }
    }
}

private struct TriggerEditorRow: View {
    @EnvironmentObject private var store: JanusStore
    var snippet: Snippet
    var trigger: SnippetTrigger
    var theme: JanusTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                Text("TRIGGER TYPE")
                    .font(.caption.weight(.semibold))
                    .tracking(1.2)
                    .foregroundStyle(theme.subtleText)

                Picker("Trigger Type", selection: Binding(
                    get: { trigger.kind },
                    set: { value in
                        store.updateTrigger(trigger.id) {
                            $0.kind = value
                            $0.usesDefaultPrefix = value == .prefix
                        }
                    }
                )) {
                    Text("Prefix").tag(TriggerKind.prefix)
                    Text("Exact").tag(TriggerKind.exact)
                    Text("Regex").tag(TriggerKind.regex)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .tint(theme.accent)

                Text(triggerHelp)
                    .font(.caption)
                    .foregroundStyle(theme.mutedText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Text("Shortcut")
                    .font(.callout.weight(.medium))

                Spacer()

                TextField("Shortcut", text: Binding(
                    get: { trigger.value },
                    set: { value in
                        store.updateTrigger(trigger.id) {
                            $0.value = normalizedShortcut(value)
                        }
                    }
                ))
                .textFieldStyle(.plain)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 10)
                .frame(width: 124, height: 30)
                .background(theme.elevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(theme.border, lineWidth: 1)
                }

                Button(role: .destructive) {
                    store.deleteTrigger(trigger.id)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Delete Trigger")
            }

            if trigger.kind == .prefix {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Use default prefix (\(store.library.manifest.settings.defaultPrefix))")
                            .font(.caption.weight(.medium))
                        Text("Typed shortcut: \(CompiledSnippetMatcher.effectiveTrigger(trigger, defaultPrefix: store.library.manifest.settings.defaultPrefix))")
                            .font(.caption)
                            .foregroundStyle(theme.subtleText)
                    }

                    Spacer()

                    MiniToggle(isOn: Binding(
                        get: { trigger.usesDefaultPrefix },
                        set: { value in store.updateTrigger(trigger.id) { $0.usesDefaultPrefix = value } }
                    ), accent: theme.accent)
                }
            } else {
                Text("Typed shortcut: \(CompiledSnippetMatcher.effectiveTrigger(trigger, defaultPrefix: store.library.manifest.settings.defaultPrefix))")
                    .font(.caption)
                    .foregroundStyle(theme.subtleText)
            }
        }
        .padding(.vertical, 2)
    }

    private var triggerHelp: String {
        switch trigger.kind {
        case .prefix:
            "Prefix combines the default prefix with this shortcut. Example: ':' + 'gm' becomes ':gm'."
        case .exact:
            "Exact matches the text exactly as typed, without adding the default prefix."
        case .regex:
            "Regex matches a pattern. Use this for advanced dynamic shortcuts."
        }
    }

    private func normalizedShortcut(_ value: String) -> String {
        guard trigger.kind == .prefix, trigger.usesDefaultPrefix else {
            return value
        }

        let prefix = store.library.manifest.settings.defaultPrefix
        if value.hasPrefix(prefix) {
            return String(value.dropFirst(prefix.count))
        }

        return value
    }
}

private struct MiniToggle: View {
    @Binding var isOn: Bool
    var accent: Color

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? accent : Color.secondary.opacity(0.28))
                    .frame(width: 34, height: 18)

                Circle()
                    .fill(.white)
                    .frame(width: 14, height: 14)
                    .shadow(color: .black.opacity(0.18), radius: 1, x: 0, y: 1)
                    .padding(.horizontal, 2)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "On" : "Off")
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

private struct InspectorButtonStyle: ButtonStyle {
    var theme: JanusTheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .background(configuration.isPressed ? theme.selected : theme.elevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(theme.border, lineWidth: 1)
            }
    }
}
