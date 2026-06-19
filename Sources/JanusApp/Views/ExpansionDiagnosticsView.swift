import JanusCore
import SwiftUI

struct ExpansionDiagnosticsView: View {
    @EnvironmentObject private var store: JanusStore

    var body: some View {
        let snapshot = store.expansionHealthSnapshot

        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label("Expansion Diagnostics", systemImage: "stethoscope")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button {
                    store.clearDiagnostics()
                } label: {
                    Label("Clear", systemImage: "trash")
                }
            }

            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                diagnosticRow("Monitor", snapshot.isMonitoring ? "Running" : "Stopped")
                diagnosticRow("Source", snapshot.monitorSource)
                diagnosticRow("Accessibility", snapshot.accessibilityTrusted ? "Granted" : "Required")
                diagnosticRow("Input Monitoring", snapshot.inputMonitoringTrusted ? "Granted" : "Required")
                diagnosticRow("Post Events", snapshot.postEventTrusted ? "Granted" : "Required")
                diagnosticRow("Active Triggers", "\(snapshot.activeTriggerCount)")
                diagnosticRow("Health Issues", "\(snapshot.conflictCount)")
                diagnosticRow("Awaiting Review", "\(snapshot.reviewRequiredCount)")
                diagnosticRow("Last Status", snapshot.lastStatus)
            }
            .font(.callout)

            Divider()

            TabView {
                Group {
                    if snapshot.recentEvents.isEmpty {
                        ContentUnavailableView("No Events", systemImage: "waveform.path.ecg", description: Text("Expansion activity and failures will appear here."))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List(snapshot.recentEvents.reversed()) { event in
                            DiagnosticEventRow(event: event)
                        }
                        .listStyle(.inset)
                    }
                }
                .tabItem {
                    Label("Events", systemImage: "waveform.path.ecg")
                }

                Group {
                    if snapshot.recentActionLogs.isEmpty {
                        ContentUnavailableView("No Action Logs", systemImage: "bolt.shield", description: Text("Action validations and denials will appear here."))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List(snapshot.recentActionLogs.reversed()) { log in
                            ActionLogRow(log: log)
                        }
                        .listStyle(.inset)
                    }
                }
                .tabItem {
                    Label("Actions", systemImage: "bolt.shield")
                }
            }
        }
        .padding(20)
        .frame(width: 720, height: 560)
        .onboardingAnchor(.expansionControls)
        .accessibilityLabel("Expansion Diagnostics sheet")
    }

    private func diagnosticRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
            Text(value)
                .textSelection(.enabled)
        }
    }
}

private struct ActionLogRow: View {
    var log: ActionExecutionLog

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(log.status.rawValue)
                        .font(.caption.weight(.semibold))
                    if let actionKind = log.actionKind {
                        Text(actionKind.rawValue)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(log.executedAt, style: .time)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text(log.snippetTitle ?? "Unknown action")
                    .font(.callout.weight(.semibold))
                Text(log.message)
                    .font(.callout)

                if !log.requestedCapabilities.isEmpty {
                    HStack(spacing: 5) {
                        ForEach(log.requestedCapabilities, id: \.self) { capability in
                            Text(capability.rawValue)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.14), in: Capsule())
                                .foregroundStyle(.orange)
                        }
                    }
                }

                if let redactedError = log.redactedError {
                    Text(redactedError)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let app = log.focusedApplication {
                    Text([app.processName, app.bundleIdentifier].compactMap { $0 }.joined(separator: " - "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var color: Color {
        switch log.status {
        case .succeeded:
            return .green
        case .denied:
            return .orange
        case .failed, .timedOut:
            return .red
        }
    }
}

private struct DiagnosticEventRow: View {
    var event: ExpansionDiagnosticEvent

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(event.kind.rawValue)
                        .font(.caption.weight(.semibold))
                    if let trigger = event.trigger {
                        Text(trigger)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(event.occurredAt, style: .time)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text(event.message)
                    .font(.callout)

                if let app = event.focusedApplication {
                    Text([app.processName, app.bundleIdentifier].compactMap { $0 }.joined(separator: " - "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var color: Color {
        switch event.severity {
        case .info:
            return .blue
        case .warning:
            return .orange
        case .error:
            return .red
        }
    }
}
