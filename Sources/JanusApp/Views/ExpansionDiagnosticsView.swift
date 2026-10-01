import JanusCore
import SwiftUI

/// Live status of the expansion monitor, recent events, and action logs.
struct ExpansionDiagnosticsView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var tab: DiagnosticsTab = .events

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
        let snapshot = store.expansionHealthSnapshot

        VStack(spacing: 0) {
            SheetHeader(
                systemImage: "waveform.path.ecg",
                title: "Expansion Diagnostics",
                subtitle: "Live status of the expansion monitor and recent activity.",
                theme: theme
            )

            HuggingScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    InsertionDiagnosticsBanners(
                        service: store.expansionService,
                        telemetry: store.expansionService.telemetry,
                        theme: theme
                    )

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: theme.s(170)), spacing: 10)], spacing: 10) {
                        ForEach(tiles(snapshot: snapshot, theme: theme), id: \.label) { tile in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(tile.label)
                                    .janusFont(theme, .xs, .emphasized)
                                    .foregroundStyle(theme.faint)
                                    .lineLimit(1)
                                HStack(spacing: 7) {
                                    Circle()
                                        .fill(tile.dot)
                                        .frame(width: 8, height: 8)
                                    Text(tile.value)
                                        .janusFont(theme, .l, .emphasized)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                            }
                            .padding(.vertical, 13)
                            .padding(.horizontal, 14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .help(tile.value)
                            .accessibilityElement(children: .combine)
                        }
                    }

                    HStack(spacing: 10) {
                        CapsuleSegmented(
                            options: DiagnosticsTab.allCases.map { SegmentOption(value: $0, label: $0.label) },
                            selection: $tab,
                            theme: theme,
                            segmentHorizontalPadding: 15,
                            accessibilityLabel: "Diagnostics view"
                        )
                        Spacer(minLength: 8)
                        Button("Clear") {
                            store.clearDiagnostics()
                        }
                        .buttonStyle(PillButtonStyle(theme: theme, kind: .surface, textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 6))
                    }
                    .padding(.top, 20)
                    .padding(.bottom, 12)

                    VStack(spacing: 6) {
                        switch tab {
                        case .events:
                            if snapshot.recentEvents.isEmpty {
                                emptyRow("No events yet. Expansion activity and failures will appear here.", theme: theme)
                            } else {
                                ForEach(snapshot.recentEvents.reversed()) { event in
                                    DiagnosticRow(
                                        dot: color(for: event.severity, kind: event.kind, theme: theme),
                                        kind: event.kind.displayName,
                                        trigger: event.trigger,
                                        time: event.occurredAt,
                                        message: event.message,
                                        app: event.focusedApplication,
                                        capabilities: [],
                                        detail: nil,
                                        theme: theme
                                    )
                                }
                            }
                        case .actions:
                            if snapshot.recentActionLogs.isEmpty {
                                emptyRow("No action logs yet. Action validations and denials will appear here.", theme: theme)
                            } else {
                                ForEach(snapshot.recentActionLogs.reversed()) { log in
                                    DiagnosticRow(
                                        dot: color(for: log.status, theme: theme),
                                        kind: log.status.rawValue,
                                        trigger: log.actionKind?.rawValue,
                                        time: log.executedAt,
                                        message: [log.snippetTitle, log.message].compactMap { $0 }.joined(separator: " · "),
                                        app: log.focusedApplication,
                                        capabilities: log.requestedCapabilities.map(\.rawValue),
                                        detail: log.redactedError,
                                        theme: theme
                                    )
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 20)
            }
        }
        .onboardingAnchor(.expansionControls)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Expansion Diagnostics")
    }

    private func emptyRow(_ text: String, theme: JanusTheme) -> some View {
        Text(text)
            .janusFont(theme, .m)
            .foregroundStyle(theme.muted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func tiles(snapshot: ExpansionHealthSnapshot, theme: JanusTheme) -> [DiagnosticTile] {
        [
            DiagnosticTile(label: "Monitor", value: snapshot.isMonitoring ? "Running" : "Stopped", dot: snapshot.isMonitoring ? theme.ok : theme.faint),
            DiagnosticTile(label: "Source", value: snapshot.monitorSource, dot: theme.info),
            DiagnosticTile(label: "Accessibility", value: snapshot.accessibilityTrusted ? "Granted" : "Required", dot: snapshot.accessibilityTrusted ? theme.ok : theme.warn),
            DiagnosticTile(label: "Input Monitoring", value: snapshot.inputMonitoringTrusted ? "Granted" : "Required", dot: snapshot.inputMonitoringTrusted ? theme.ok : theme.warn),
            DiagnosticTile(label: "Post Events", value: snapshot.postEventTrusted ? "Granted" : "Required", dot: snapshot.postEventTrusted ? theme.ok : theme.warn),
            DiagnosticTile(label: "Active Triggers", value: "\(snapshot.activeTriggerCount)", dot: theme.accent),
            DiagnosticTile(label: "Health Issues", value: "\(snapshot.conflictCount)", dot: snapshot.conflictCount > 0 ? theme.warn : theme.ok),
            DiagnosticTile(label: "Awaiting Review", value: "\(snapshot.reviewRequiredCount)", dot: snapshot.reviewRequiredCount > 0 ? theme.warn : theme.ok),
            DiagnosticTile(label: "Last Status", value: snapshot.lastStatus, dot: snapshot.isMonitoring ? theme.ok : theme.faint)
        ]
    }

    private func color(for severity: ExpansionDiagnosticSeverity, kind: ExpansionDiagnosticKind, theme: JanusTheme) -> Color {
        switch severity {
        case .error:
            return theme.bad
        case .warning:
            return theme.warn
        case .info:
            switch kind {
            case .pasteCompleted, .matcherHit, .actionCompleted, .monitorStarted:
                return theme.ok
            default:
                return theme.info
            }
        }
    }

    private func color(for status: ActionExecutionStatus, theme: JanusTheme) -> Color {
        switch status {
        case .succeeded: theme.ok
        case .denied: theme.warn
        case .failed, .timedOut: theme.bad
        }
    }
}

// MARK: - Last expansion and suggested fixes (C7)

/// The Last expansion banner (undo or Copy Original) and a Suggested fix banner for each app
/// whose recorded paste failures have a cause typing characters works around.
private struct InsertionDiagnosticsBanners: View {
    @EnvironmentObject private var store: JanusStore
    @ObservedObject var service: ExpansionService
    @ObservedObject var telemetry: InsertionTelemetryStore
    var theme: JanusTheme
    /// Fixes applied from this sheet stay visible as "Profile Applied ✓".
    @State private var applied: [InsertionFixSuggestion] = []

    var body: some View {
        let settings = store.library.manifest.settings
        let suggestions = telemetry.suggestions(settings: settings)
        let appliedOnly = applied.filter { fix in !suggestions.contains { $0.id == fix.id } }

        VStack(alignment: .leading, spacing: 0) {
            if let record = service.lastExpansion {
                LastExpansionBanner(
                    service: service,
                    record: record,
                    undoEnabled: settings.insertion.undoLastExpansionEnabled,
                    theme: theme
                )
                .padding(.bottom, 10)
            }

            ForEach(suggestions + appliedOnly) { suggestion in
                SuggestedFixBanner(
                    suggestion: suggestion,
                    isApplied: appliedOnly.contains { $0.id == suggestion.id },
                    testPhase: service.compatibilityTests[suggestion.id],
                    theme: theme
                ) {
                    store.applyInsertionFix(bundleIdentifier: suggestion.bundleIdentifier, appName: suggestion.appName)
                    applied.append(suggestion)
                }
                .padding(.bottom, 14)
            }
        }
    }
}

private struct LastExpansionBanner: View {
    @EnvironmentObject private var store: JanusStore
    @ObservedObject var service: ExpansionService
    var record: LastExpansionRecord
    var undoEnabled: Bool
    var theme: JanusTheme
    @State private var copiedRecordID: UUID?

    var body: some View {
        HStack(spacing: 12) {
            JanusGlyphView(glyph: .undo, size: 20)
                .foregroundStyle(theme.accent)

            VStack(alignment: .leading, spacing: 2) {
                (
                    Text("Last expansion · ")
                        + Text(verbatim: record.trigger).font(theme.font(.s, .emphasized, mono: true))
                        + Text(" in \(record.appName) · \(record.date.formatted(date: .omitted, time: .shortened))")
                )
                .janusFont(theme, .s, .emphasized)
                .lineLimit(1)
                .truncationMode(.middle)
                Text(note)
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            actionButton
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
        .task(id: record.id) {
            // Undo is offered only while the inserted text can be verified in the app.
            while !Task.isCancelled {
                service.refreshLastExpansionVerification()
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    private var isUndone: Bool {
        record.state == .undone
    }

    private var canUndo: Bool {
        undoEnabled && !isUndone && service.lastExpansionVerified
    }

    private var note: String {
        if isUndone {
            return record.undoneNote
        }
        if canUndo {
            return "Inserted range verified — safe to undo."
        }
        if !undoEnabled {
            return "Undo last expansion is off in Settings → Insertion."
        }
        return service.undoRefusal
            ?? "Janus can’t verify the inserted text right now, so it won’t delete anything."
    }

    @ViewBuilder
    private var actionButton: some View {
        let style = PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 7)
        if isUndone {
            Button("Undone ✓") {}
                .buttonStyle(style)
                .allowsHitTesting(false)
        } else if canUndo {
            Button("Undo Expansion  ⌥⌘Z") {
                store.undoLastExpansion()
            }
            .buttonStyle(style)
            .help("Remove the inserted text and restore \(record.trigger)")
        } else {
            Button(copiedRecordID == record.id ? "Copied ✓" : "Copy Original") {
                store.copyOriginalOfLastExpansion()
                copiedRecordID = record.id
            }
            .buttonStyle(style)
            .help("Copy \(record.trigger) to the clipboard. Nothing is deleted.")
        }
    }
}

private struct SuggestedFixBanner: View {
    @EnvironmentObject private var store: JanusStore
    var suggestion: InsertionFixSuggestion
    var isApplied: Bool
    var testPhase: CompatibilityTestPhase?
    var theme: JanusTheme
    var apply: () -> Void

    var body: some View {
        TintedBanner(color: theme.warn, theme: theme) {
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.title)
                    .janusFont(theme, .s, .emphasized)
                    .foregroundStyle(theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
                Text(suggestion.detail)
                    .janusFont(theme, .xs, lineHeight: 1.45)
                    .foregroundStyle(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let message = testPhase?.message {
                    Text(message)
                        .janusFont(theme, .xs, lineHeight: 1.45)
                        .foregroundStyle(testColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(testPhase == .running ? "Testing…" : "Test in \(suggestion.appName)") {
                store.runInsertionCompatibilityTest(
                    bundleIdentifier: suggestion.bundleIdentifier,
                    appName: suggestion.appName,
                    method: suggestion.suggestedMethod
                )
            }
            .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 7))
            .disabled(testPhase == .running)
            .help("Type a test line into \(suggestion.appName)’s focused text field, verify it, and remove it")

            Button(isApplied ? "Profile Applied ✓" : "Use Type Characters") {
                apply()
            }
            .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .s, weight: .emphasized, horizontalPadding: 14, verticalPadding: 7))
            .allowsHitTesting(!isApplied)
            .help("Save an insertion profile that types characters in \(suggestion.appName)")
        }
        .accessibilityElement(children: .contain)
    }

    private var testColor: Color {
        switch testPhase {
        case .passed?: theme.ok
        case .failed?: theme.warn
        default: theme.muted
        }
    }
}

private enum DiagnosticsTab: String, CaseIterable {
    case events
    case actions

    var label: String {
        switch self {
        case .events: "Events"
        case .actions: "Actions"
        }
    }
}

private struct DiagnosticTile {
    var label: String
    var value: String
    var dot: Color
}

private struct DiagnosticRow: View {
    var dot: Color
    var kind: String
    var trigger: String?
    var time: Date
    var message: String
    var app: FocusedApplication?
    var capabilities: [String]
    var detail: String?
    var theme: JanusTheme

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(dot)
                .frame(width: 9, height: 9)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(kind)
                        .janusFont(theme, .s, .emphasized)
                    if let trigger {
                        Text(trigger)
                            .janusFont(theme, .xs, mono: true)
                            .foregroundStyle(theme.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text(time, style: .time)
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.faint)
                }

                Text(message)
                    .janusFont(theme, .m)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)

                if !capabilities.isEmpty {
                    FlowLayout(spacing: 5, rowSpacing: 5) {
                        ForEach(capabilities, id: \.self) { capability in
                            StatusCapsule(label: capability, color: theme.warn, theme: theme, fillOpacity: 0.14)
                        }
                    }
                    .padding(.top, 6)
                }

                if let detail {
                    Text(detail)
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.muted)
                        .padding(.top, 4)
                }

                if let app {
                    Text([app.processName, app.bundleIdentifier].compactMap { $0 }.joined(separator: " — "))
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.faint)
                        .padding(.top, 3)
                }
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

extension ExpansionDiagnosticKind {
    var displayName: String {
        switch self {
        case .permissionChanged: "permission"
        case .monitorStarted: "monitor"
        case .monitorFailed: "monitor failed"
        case .inputObserved: "input"
        case .matcherMiss: "miss"
        case .matcherHit: "matched"
        case .appScopeMiss: "scope"
        case .trustDenied: "blocked"
        case .actionDenied: "denied"
        case .pasteStarted: "pasting"
        case .pasteCompleted: "expanded"
        case .pasteboardRestored: "restored"
        case .actionCompleted: "action"
        }
    }
}
