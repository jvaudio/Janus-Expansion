import AppKit
import JanusCore
import SwiftUI

/// Lets other views open the inspector at a trigger's editor, like the editor's "You type" keycap.
/// Each main window owns one, so a request opens the editor in the window it came from.
@MainActor
final class TriggerEditorRouter: ObservableObject {
    struct Request: Equatable {
        /// The trigger to expand, or nil to just show the Triggers group.
        var triggerID: UUID?
        var token = UUID()
    }

    @Published var request: Request?

    /// Asks this window's inspector to show the Triggers group and expand `triggerID`'s editor.
    func openEditor(for triggerID: UUID?) {
        request = Request(triggerID: triggerID)
    }
}

/// The floating glass inspector: triggers, tags, app scope, package trust, review,
/// and (for actions) the capability review.
struct InspectorView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var snippet: Snippet
    @State private var expandedTriggerID: UUID?
    @State private var expandedScopeIndex: Int?
    @EnvironmentObject private var triggerEditorRouter: TriggerEditorRouter

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)

        ScrollViewReader { scroller in
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Triggers → Trigger Behavior → Choice Group → Tags → App Scope → Package Trust → History → Review
                triggersGroup(theme: theme)
                    .id(Self.triggersGroupID)
                    .onboardingAnchor(.triggers)
                TriggerBehaviorInspectorGroup(snippet: snippet, theme: theme)
                ChoiceGroupInspectorGroup(snippet: snippet, theme: theme)
                tagsGroup(theme: theme)
                    .onboardingAnchor(.tags)
                appScopeGroup(theme: theme)
                    .onboardingAnchor(.appScope)
                packageTrustGroup(theme: theme)
                    .onboardingAnchor(.packageTrust)
                HistoryInspectorGroup(snippet: snippet, theme: theme)
                reviewGroup(theme: theme)
                if let action = snippet.action {
                    InsetGroup(title: "Action Review", theme: theme) {
                        ActionReviewDetails(snippet: snippet, action: action, theme: theme)
                    }
                }
            }
            .padding(.vertical, 18)
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.automatic)
        // The inspector may appear because of the request, so handle one already waiting.
        .onAppear {
            openRequestedTrigger(scroller: scroller)
        }
        .onChange(of: triggerEditorRouter.request) { _, _ in
            openRequestedTrigger(scroller: scroller)
        }
        }
        .foregroundStyle(theme.text)
        .onChange(of: snippet.id) { _, _ in
            expandedTriggerID = nil
            expandedScopeIndex = nil
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Snippet inspector")
    }

    // MARK: Triggers

    private static let triggersGroupID = "inspector.triggers"

    /// Handles a waiting request once: expands its trigger if it belongs to this snippet and scrolls to Triggers.
    private func openRequestedTrigger(scroller: ScrollViewProxy) {
        guard let request = triggerEditorRouter.request else { return }
        triggerEditorRouter.request = nil
        withAnimation(reduceMotion ? nil : .janus(0.2)) {
            if let triggerID = request.triggerID, snippet.triggers.contains(where: { $0.id == triggerID }) {
                expandedTriggerID = triggerID
            }
            scroller.scrollTo(Self.triggersGroupID, anchor: .top)
        }
    }

    private func triggersGroup(theme: JanusTheme) -> some View {
        InsetGroup(title: "Triggers", theme: theme) {
            Button {
                let trigger = SnippetTrigger(kind: .prefix, value: "shortcut", usesDefaultPrefix: true)
                store.updateSelectedSnippet { $0.triggers.append(trigger) }
                expandedTriggerID = trigger.id
            } label: {
                Text("+ Add")
                    .janusFont(theme, .xs, .emphasized)
                    .foregroundStyle(theme.accent)
            }
            .buttonStyle(.plain)
            .help("Add trigger")
            .accessibilityLabel("Add trigger")
        } content: {
            VStack(spacing: 0) {
                ForEach(snippet.triggers) { trigger in
                    TriggerRow(
                        trigger: trigger,
                        canDelete: snippet.triggers.count > 1,
                        isExpanded: expandedTriggerID == trigger.id,
                        theme: theme
                    ) {
                        withAnimation(reduceMotion ? nil : .janus(0.2)) {
                            expandedTriggerID = expandedTriggerID == trigger.id ? nil : trigger.id
                        }
                    }
                }
            }
        }
    }

    // MARK: Tags

    private func tagsGroup(theme: JanusTheme) -> some View {
        InsetGroup(title: "Tags", theme: theme) {
            FlowLayout(spacing: 6, rowSpacing: 6) {
                ForEach(store.library.manifest.tags) { tag in
                    let isOn = snippet.tagIDs.contains(tag.id)
                    Button {
                        if isOn {
                            store.removeTag(tag.id, from: [snippet.id])
                        } else {
                            store.addTag(tag.id, to: [snippet.id])
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color(hex: tag.colorHex))
                                .frame(width: 9, height: 9)
                            Text(tag.name)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .janusFont(theme, .s, .semibold)
                        .foregroundStyle(isOn ? theme.text : theme.muted)
                        .padding(.leading, 10)
                        .padding(.trailing, 12)
                        .padding(.vertical, 6)
                        .background(isOn ? theme.tint : .clear, in: Capsule(style: .continuous))
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(isOn ? theme.tintLine : theme.line, lineWidth: 1)
                        }
                        .contentShape(Capsule(style: .continuous))
                        .animation(.easeOut(duration: 0.15), value: isOn)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Tag \(tag.name)")
                    .accessibilityValue(isOn ? "On" : "Off")
                    .accessibilityAddTraits(.isToggle)
                }
            }
        }
    }

    // MARK: App scope

    private func appScopeGroup(theme: JanusTheme) -> some View {
        InsetGroup(title: "App Scope", theme: theme, titleSpacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                if snippet.appScopes.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "globe")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(theme.accent)
                            .frame(width: 18, height: 18)
                        Text("Available in all apps")
                            .janusFont(theme, .s)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 10)
                    .padding(.horizontal, 12)
                    .janusSurface(theme.field, cornerRadius: 11, border: theme.line)
                } else {
                    ForEach(Array(snippet.appScopes.enumerated()), id: \.offset) { index, scope in
                        AppScopeRuleCard(
                            scope: scope,
                            isExpanded: expandedScopeIndex == index,
                            theme: theme
                        ) {
                            withAnimation(reduceMotion ? nil : .janus(0.2)) {
                                expandedScopeIndex = expandedScopeIndex == index ? nil : index
                            }
                        }
                    }
                }

                HStack(spacing: 8) {
                    Button("Choose App") {
                        store.captureCurrentAppScope()
                    }
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .outline, textStyle: .xs, weight: .emphasized, horizontalPadding: 7, verticalPadding: 7, fillsWidth: true))
                    .help("Choose an allowed app for this snippet")

                    Button("Add Rule") {
                        store.addBlankAppScope()
                        expandedScopeIndex = snippet.appScopes.count
                    }
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .outline, textStyle: .xs, weight: .emphasized, horizontalPadding: 7, verticalPadding: 7, fillsWidth: true))
                }
                .padding(.top, 2)
            }
        }
    }

    // MARK: Package trust

    private func packageTrustGroup(theme: JanusTheme) -> some View {
        let needsTrust = snippet.trust == .packageReviewRequired || snippet.trust == .untrusted

        return InsetGroup(
            title: "Snippet Trust",
            theme: theme,
            fill: needsTrust ? theme.warn.opacity(0.09) : nil,
            border: needsTrust ? theme.warn.opacity(0.35) : .clear,
            titleSpacing: 10
        ) {
            TrustBadge(trust: snippet.trust, theme: theme)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Package")
                        .foregroundStyle(theme.muted)
                    Spacer(minLength: 8)
                    Text(snippet.packageProvenance?.packageName ?? "Local")
                        .janusFont(theme, .s, mono: true)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.vertical, 4)

                HStack {
                    Text("Channel")
                        .foregroundStyle(theme.muted)
                    Spacer(minLength: 8)
                    Text(channelName)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.vertical, 4)

                if needsTrust || snippet.trust == .disabled {
                    Text(snippet.trust == .disabled
                         ? "This snippet is disabled and will not expand."
                         : "Review this snippet before enabling typed expansion.")
                        .foregroundStyle(theme.muted)
                        .padding(.top, 10)
                    Button(snippet.trust == .disabled ? "Enable Snippet" : "Trust Snippet") {
                        store.trustSelectedAction()
                    }
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .s, weight: .emphasized, horizontalPadding: 8, verticalPadding: 8, fillsWidth: true))
                    .padding(.top, 10)
                }
            }
            .janusFont(theme, .s)
        }
    }

    private var channelName: String {
        let channelID = LibraryChannelService.channelID(for: snippet)
        return store.library.manifest.channels.first { $0.id == channelID }?.name ?? "Personal"
    }

    // MARK: Review

    private func reviewGroup(theme: JanusTheme) -> some View {
        InsetGroup(title: "Review", theme: theme, titleSpacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                FlowLayout(spacing: 6, rowSpacing: 6) {
                    Button("Flag Outdated") {
                        store.flagSelectedSnippetOutdated()
                    }
                    Button("Promote") {
                        store.requestSelectedSnippetPromotion()
                    }
                    Button("Request Review") {
                        store.createReviewForSelectedSnippet()
                    }
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .outline, textStyle: .xs, weight: .emphasized, horizontalPadding: 12, verticalPadding: 6))

                let records = store.reviewRecords(for: snippet.id)
                if !records.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(records.prefix(3)) { record in
                            HStack(spacing: 6) {
                                Image(systemName: record.kind.systemImage)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(theme.accent)
                                Text(record.kind.label)
                                    .janusFont(theme, .xs, .emphasized)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                Text(record.status.label)
                                    .janusFont(theme, .xs)
                                    .foregroundStyle(record.status == .pending ? theme.warn : theme.muted)
                            }
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
    }
}

// MARK: - Trigger row

/// One trigger: the effective trigger as a keycap with its kind. Expanding the row reveals
/// the value, kind, default-prefix, and delete controls.
private struct TriggerRow: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var trigger: SnippetTrigger
    var canDelete: Bool
    var isExpanded: Bool
    var theme: JanusTheme
    var toggle: () -> Void

    var body: some View {
        let prefix = store.library.manifest.settings.defaultPrefix

        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Keycap(text: CompiledSnippetMatcher.displayTrigger(trigger, defaultPrefix: prefix), size: .m, theme: theme)
                        Spacer(minLength: 8)
                        Text(kindLabel)
                            .janusFont(theme, .xs, .emphasized)
                            .foregroundStyle(theme.muted)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(theme.seg, in: Capsule(style: .continuous))
                            .fixedSize()
                    }
                    Text(note(prefix: prefix))
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 7)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "Hide trigger settings" : "Edit trigger")
            .accessibilityLabel("Trigger \(CompiledSnippetMatcher.displayTrigger(trigger, defaultPrefix: prefix)), \(kindLabel)")

            if isExpanded {
                editor(prefix: prefix)
                    .padding(.top, 12)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .top) {
            Rectangle().fill(theme.line).frame(height: 1)
        }
    }

    private func editor(prefix: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            CapsuleSegmented(
                options: [
                    SegmentOption(value: TriggerKind.prefix, label: "Prefix"),
                    SegmentOption(value: TriggerKind.exact, label: "Exact"),
                    SegmentOption(value: TriggerKind.regex, label: "Regex")
                ],
                selection: Binding(
                    get: { trigger.kind },
                    set: { value in
                        store.updateTrigger(trigger.id) {
                            $0.kind = value
                            $0.usesDefaultPrefix = value == .prefix
                        }
                    }
                ),
                theme: theme,
                small: true,
                accessibilityLabel: "Trigger type"
            )

            HStack(spacing: 8) {
                TextField("Shortcut", text: Binding(
                    get: { trigger.value },
                    set: { value in
                        store.updateTrigger(trigger.id) {
                            $0.value = normalizedShortcut(value, prefix: prefix)
                        }
                    }
                ))
                .textFieldStyle(.plain)
                .janusFont(theme, .s, mono: true)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .janusSurface(theme.field, cornerRadius: 10, border: theme.line)
                .accessibilityLabel("Trigger value")

                Button(role: .destructive) {
                    store.deleteTrigger(trigger.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(canDelete ? theme.bad : theme.faint)
                        .frame(width: 30, height: 30)
                        .background(theme.surface, in: Circle())
                }
                .buttonStyle(.plain)
                .help("Delete trigger")
                .accessibilityLabel("Delete trigger")
            }

            if trigger.kind == .prefix {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Use default prefix (\(prefix))")
                            .janusFont(theme, .xs, .semibold)
                        Text("Typed shortcut: \(CompiledSnippetMatcher.effectiveTrigger(trigger, defaultPrefix: prefix))")
                            .janusFont(theme, .xs)
                            .foregroundStyle(theme.faint)
                    }
                    Spacer(minLength: 8)
                    JanusToggle(
                        isOn: Binding(
                            get: { trigger.usesDefaultPrefix },
                            set: { value in store.updateTrigger(trigger.id) { $0.usesDefaultPrefix = value } }
                        ),
                        theme: theme,
                        size: .small,
                        accessibilityLabel: "Use default prefix"
                    )
                }
            }
        }
    }

    private var kindLabel: String {
        switch trigger.kind {
        case .prefix: "Prefix"
        case .exact: "Exact"
        case .regex: "Regex"
        }
    }

    private func note(prefix: String) -> String {
        switch trigger.kind {
        case .prefix where trigger.usesDefaultPrefix:
            return "Default prefix “\(prefix)” + “\(trigger.value)”"
        case .prefix:
            return "Matches “\(trigger.value)” without the default prefix"
        case .exact:
            return "Matches exactly as typed"
        case .regex:
            // "Captures (?<id>\d+) → {{id}} · type :ticket(4821)"
            return RegexTriggerSyntax.note(for: trigger)
        }
    }

    private func normalizedShortcut(_ value: String, prefix: String) -> String {
        guard trigger.kind == .prefix, trigger.usesDefaultPrefix, value.hasPrefix(prefix) else {
            return value
        }
        return String(value.dropFirst(prefix.count))
    }
}

// MARK: - App scope rule

/// A scope rule: app icon, name, bundle ID, and Allowed/Blocked. Expanding it reveals the editors.
private struct AppScopeRuleCard: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var scope: AppScopeRule
    var isExpanded: Bool
    var theme: JanusTheme
    var toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    AppIcon(bundleIdentifier: scope.bundleIdentifier, fallbackName: displayName, theme: theme)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(displayName)
                            .janusFont(theme, .s, .emphasized)
                            .lineLimit(1)
                        Text(scope.bundleIdentifier ?? scope.processNameRegex ?? "Any app")
                            .janusFont(theme, .xs, mono: true)
                            .foregroundStyle(theme.faint)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 6)
                    Text(scope.isEnabled ? "Allowed" : "Blocked")
                        .janusFont(theme, .xs, .emphasized)
                        .foregroundStyle(scope.isEnabled ? theme.ok : theme.bad)
                        .fixedSize()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "Hide rule settings" : "Edit rule")

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    scopeField("Bundle identifier", value: scope.bundleIdentifier) { $0.bundleIdentifier = $1 }
                    scopeField("Process name regex", value: scope.processNameRegex) { $0.processNameRegex = $1 }
                    scopeField("Window title regex", value: scope.windowTitleRegex) { $0.windowTitleRegex = $1 }
                    HStack(spacing: 8) {
                        Text("Allow in matching apps")
                            .janusFont(theme, .xs, .semibold)
                        Spacer(minLength: 6)
                        JanusToggle(
                            isOn: Binding(
                                get: { scope.isEnabled },
                                set: { value in store.updateAppScope(scope) { $0.isEnabled = value } }
                            ),
                            theme: theme,
                            size: .small,
                            accessibilityLabel: "Allow in matching apps"
                        )
                        Button(role: .destructive) {
                            store.deleteAppScope(scope)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(theme.bad)
                                .frame(width: 28, height: 28)
                                .background(theme.surface, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Delete app scope")
                        .accessibilityLabel("Delete app scope")
                    }
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .janusSurface(theme.field, cornerRadius: 11, border: theme.line)
    }

    private var displayName: String {
        if let bundleIdentifier = scope.bundleIdentifier,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        if let process = scope.processNameRegex, !process.isEmpty, process != ".*" {
            return process
        }
        if let bundleIdentifier = scope.bundleIdentifier, let last = bundleIdentifier.split(separator: ".").last {
            return String(last).capitalized
        }
        return "Custom rule"
    }

    private func scopeField(_ placeholder: String, value: String?, update: @escaping (inout AppScopeRule, String?) -> Void) -> some View {
        TextField(placeholder, text: Binding(
            get: { value ?? "" },
            set: { newValue in
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                store.updateAppScope(scope) { update(&$0, trimmed.isEmpty ? nil : trimmed) }
            }
        ))
        .textFieldStyle(.plain)
        .janusFont(theme, .xs, mono: true)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .janusSurface(theme.surface, cornerRadius: 8, border: theme.line)
        .accessibilityLabel(placeholder)
    }
}

/// A 28pt app icon from the installed app, or a lettered tile when the app isn't installed.
struct AppIcon: View {
    var bundleIdentifier: String?
    var fallbackName: String
    var theme: JanusTheme
    var size: CGFloat = 28

    var body: some View {
        if let bundleIdentifier,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            Text(String(fallbackName.prefix(1)).uppercased())
                .font(.system(size: 14, weight: .heavy))
                .foregroundStyle(theme.onAccent)
                .frame(width: size, height: size)
                .background(theme.accent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Action review

/// Capability review for action snippets: executor, provenance, requested capabilities,
/// grants, recent runs, and key macro or JavaScript analysis.
private struct ActionReviewDetails: View {
    @EnvironmentObject private var store: JanusStore
    var snippet: Snippet
    var action: ActionDefinition
    var theme: JanusTheme

    var body: some View {
        let grant = store.actionPermissionGrant(for: snippet)
        let policy = store.actionExecutionPolicy(for: snippet)
        let summary = ActionExecutionService.reviewSummary(for: snippet, policy: policy)
        let recentLogs = store.recentActionLogs(for: snippet.id)

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                StatusCapsule(label: action.kind.displayName, color: theme.warn, theme: theme, fillOpacity: 0.16)
                Spacer(minLength: 6)
                Text(summary.validation.status.rawValue.capitalized)
                    .janusFont(theme, .xs, .emphasized)
                    .foregroundStyle(statusColor(summary.validation.status))
            }

            VStack(alignment: .leading, spacing: 4) {
                reviewRow("Timeout", formattedTimeout(action.timeoutSeconds))
                reviewRow("Executor", executorStatus(for: action.kind))
                reviewRow("Provenance", provenanceText)
                reviewRow("Trust", snippet.trust.badgeLabel)
            }

            if summary.requestedCapabilities.isEmpty {
                Text("No elevated capabilities requested.")
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.muted)
            } else {
                FlowLayout(spacing: 6, rowSpacing: 6) {
                    ForEach(summary.requestedCapabilities, id: \.self) { capability in
                        StatusCapsule(label: capability.rawValue, color: theme.warn, theme: theme, fillOpacity: 0.14)
                    }
                }
            }

            Text(summary.validation.message)
                .janusFont(theme, .xs)
                .foregroundStyle(theme.muted)
                .fixedSize(horizontal: false, vertical: true)

            if !summary.requestedCapabilities.isEmpty {
                if let grant {
                    HStack(spacing: 8) {
                        Label("Granted \(grant.capabilities.count) capabilities", systemImage: "checkmark.shield")
                            .janusFont(theme, .xs, .semibold)
                            .foregroundStyle(theme.ok)
                        Spacer(minLength: 6)
                        Button("Revoke") {
                            store.revokeActionCapabilities(for: snippet.id)
                        }
                        .buttonStyle(PillButtonStyle(theme: theme, kind: .destructive, textStyle: .xs, weight: .emphasized, horizontalPadding: 12, verticalPadding: 5))
                    }
                } else {
                    Button(summary.keyMacroAnalysis?.risk == .reviewRequired ? "Grant Reviewed Macro" : "Grant Capabilities") {
                        store.grantActionCapabilities(for: snippet)
                    }
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .xs, weight: .emphasized, horizontalPadding: 12, verticalPadding: 6))
                }
            }

            if summary.validation.status == .succeeded {
                Text(executionReadinessText(for: action.kind))
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !recentLogs.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    SectionLabel(text: "Recent runs", theme: theme)
                    ForEach(recentLogs) { log in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(statusColor(log.status))
                                .frame(width: 6, height: 6)
                            Text(log.executedAt, style: .time)
                                .foregroundStyle(theme.faint)
                            Text(log.status.rawValue)
                                .fontWeight(.semibold)
                            Text(log.message)
                                .foregroundStyle(theme.muted)
                                .lineLimit(1)
                        }
                        .janusFont(theme, .xs)
                    }
                }
            }

            if let keyMacro = summary.keyMacroAnalysis {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Key Macro")
                            .janusFont(theme, .xs, .emphasized)
                        Spacer()
                        Text(keyMacro.risk == .low ? "Low Risk" : "Review")
                            .janusFont(theme, .xs, .emphasized)
                            .foregroundStyle(keyMacro.risk == .low ? theme.ok : theme.warn)
                    }
                    Text(keyMacro.displaySequence.isEmpty ? "No steps" : keyMacro.displaySequence)
                        .janusFont(theme, .xs, mono: true)
                        .textSelection(.enabled)
                    ForEach(keyMacro.issues) { issue in
                        Label(issue.message, systemImage: "exclamationmark.triangle")
                            .janusFont(theme, .xs)
                            .foregroundStyle(theme.warn)
                    }
                }
                .padding(10)
                .janusSurface(theme.field, cornerRadius: 10, border: theme.line)
            }

            if let javaScript = summary.javaScriptReview {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Sandboxed JavaScript")
                            .janusFont(theme, .xs, .emphasized)
                        Spacer()
                        Text(javaScript.isAllowed ? "Allowed" : "Denied")
                            .janusFont(theme, .xs, .emphasized)
                            .foregroundStyle(javaScript.isAllowed ? theme.ok : theme.bad)
                    }
                    Text(javaScript.message)
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if !javaScript.deniedPatterns.isEmpty {
                        FlowLayout(spacing: 6, rowSpacing: 6) {
                            ForEach(javaScript.deniedPatterns, id: \.self) { pattern in
                                StatusCapsule(label: pattern, color: theme.bad, theme: theme, fillOpacity: 0.14)
                            }
                        }
                    }
                }
                .padding(10)
                .janusSurface(theme.field, cornerRadius: 10, border: theme.line)
            }

            if summary.isImported {
                Text("Imported actions stay review-required until explicitly trusted.")
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 4) {
                SectionLabel(text: "Source", theme: theme)
                Text(action.source)
                    .janusFont(theme, .xs, mono: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .janusSurface(theme.field, cornerRadius: 10, border: theme.line)
            }
        }
    }

    private func reviewRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .foregroundStyle(theme.muted)
                .frame(width: 78, alignment: .leading)
            Text(value)
                .lineLimit(2)
                .textSelection(.enabled)
        }
        .janusFont(theme, .xs)
    }

    private func statusColor(_ status: ActionExecutionStatus) -> Color {
        switch status {
        case .succeeded: theme.ok
        case .denied: theme.warn
        case .failed, .timedOut: theme.bad
        }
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

    private func executionReadinessText(for kind: ActionKind) -> String {
        switch kind {
        case .shell, .script, .javaScript:
            return "Grant is recorded. This action can run through the constrained executor."
        case .keyMacro:
            return "Grant is recorded. Key macro events can be emitted by the app executor."
        case .form, .variable:
            return "Grant is recorded. This action type remains disabled until its executor is enabled."
        }
    }

    private func executorStatus(for kind: ActionKind) -> String {
        switch kind {
        case .shell: "Shell enabled"
        case .script: "AppleScript enabled"
        case .javaScript: "Sandboxed JavaScript enabled"
        case .keyMacro: "Key events enabled"
        case .form, .variable: "Disabled"
        }
    }

    private func formattedTimeout(_ timeoutSeconds: TimeInterval) -> String {
        timeoutSeconds == floor(timeoutSeconds) ? "\(Int(timeoutSeconds))s" : "\(timeoutSeconds)s"
    }
}
