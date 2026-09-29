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
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: theme.s(170)), spacing: 10)], spacing: 10) {
                        ForEach(tiles(snapshot: snapshot, theme: theme), id: \.label) { tile in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(tile.label)
                                    .font(theme.font(.xs, .emphasized))
                                    .foregroundStyle(theme.faint)
                                    .lineLimit(1)
                                HStack(spacing: 7) {
                                    Circle()
                                        .fill(tile.dot)
                                        .frame(width: 8, height: 8)
                                    Text(tile.value)
                                        .font(theme.font(.l, .emphasized))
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
            .font(theme.font(.m))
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
                        .font(theme.font(.s, .emphasized))
                    if let trigger {
                        Text(trigger)
                            .font(theme.font(.xs, mono: true))
                            .foregroundStyle(theme.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text(time, style: .time)
                        .font(theme.font(.xs))
                        .foregroundStyle(theme.faint)
                }

                Text(message)
                    .font(theme.font(.m))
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
                        .font(theme.font(.xs))
                        .foregroundStyle(theme.muted)
                        .padding(.top, 4)
                }

                if let app {
                    Text([app.processName, app.bundleIdentifier].compactMap { $0 }.joined(separator: " — "))
                        .font(theme.font(.xs))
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
