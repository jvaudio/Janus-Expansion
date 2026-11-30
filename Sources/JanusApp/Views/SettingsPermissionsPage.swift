import AppKit
import JanusCore
import SwiftUI

/// Permissions: a health banner, the three macOS permissions, and the expansion monitor.
struct PermissionsSettingsPage: View {
    @EnvironmentObject private var store: JanusStore
    @ObservedObject var expansionService: ExpansionService
    var theme: JanusTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            healthBanner

            GroupedCard(theme: theme) {
                PermissionRow(
                    title: "Input Monitoring",
                    purpose: "Detects the shortcuts you type so Janus can match a trigger.",
                    systemImage: "keyboard.fill",
                    tileColor: Color(hex: "#0A84FF"),
                    isGranted: expansionService.isInputMonitoringTrusted,
                    theme: theme,
                    grant: { store.requestExpansionPermission(.inputMonitoring) }
                )
                SettingsRowRule(theme: theme)
                PermissionRow(
                    title: "Accessibility",
                    purpose: "Deletes the typed trigger and positions the cursor.",
                    systemImage: "accessibility",
                    tileColor: Color(hex: "#5E5CE6"),
                    isGranted: expansionService.isAccessibilityTrusted,
                    theme: theme,
                    grant: { store.requestExpansionPermission(.accessibility) }
                )
                SettingsRowRule(theme: theme)
                PermissionRow(
                    title: "Post Events",
                    purpose: "Pastes the expanded text into the active app.",
                    systemImage: "doc.on.clipboard.fill",
                    tileColor: Color(hex: "#30B0C7"),
                    isGranted: expansionService.isPostEventTrusted,
                    theme: theme,
                    grant: { store.requestExpansionPermission(.postEvent) }
                )
                if grantedCount < 3 {
                    SettingsRowRule(theme: theme)
                    Text("Grant asks macOS first, then opens System Settings if no prompt can appear. If Janus is already listed and switched on but still shows Required here, remove it with − and click Grant again. On macOS 27.3 and later, Accessibility and Post Events are granted in Privacy & Security › System & App Protection Override: click +, add Janus, choose Override System Protections, confirm, then quit and reopen Janus.")
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 12)
                        .padding(.horizontal, 18)
                }
            }

            SettingsGroup(title: "Expansion monitor", theme: theme) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        PulsingDot(color: monitorColor, size: 10, isPulsing: isRunning)
                        Text(monitorTitle)
                            .janusFont(theme, .l, .emphasized)
                            .lineLimit(1)
                            .fixedSize()
                        Text(expansionService.monitorSource)
                            .janusFont(theme, .xs, mono: true)
                            .foregroundStyle(theme.muted)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.vertical, 3)
                            .padding(.horizontal, 10)
                            .janusSurface(theme.settingsField, cornerRadius: 7, border: theme.line)
                        Spacer(minLength: 8)
                        Text(monitorSummary)
                            .janusFont(theme, .s)
                            .foregroundStyle(theme.muted)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }

                    // The ⚡ falls back to the emoji font, whose taller line sets the row height;
                    // the neighboring pills stretch to it with their labels at the top, as in the design.
                    let emoji = JanusFonts.emojiLine(size: theme.size(.s))
                    let extra = emoji.height - JanusFonts.normalLineHeight(size: theme.size(.s), weight: .semibold, mono: false)
                    FlowLayout(spacing: 8, rowSpacing: 8) {
                        Button {
                            store.runManualExpansionTest()
                        } label: {
                            Text("⚡ Test :gm Expansion")
                                .padding(.top, emoji.textOffset)
                                .padding(.bottom, extra - emoji.textOffset)
                        }
                        .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .s, weight: .emphasized, horizontalPadding: 16, verticalPadding: 8))
                        .help("Expand :gm into the frontmost app without typing it")

                        Button {
                            store.refreshExpansionPermission(prompt: false)
                        } label: {
                            Text("Refresh Permissions")
                                // Bordered pills are already 2pt taller than the primary one.
                                .padding(.bottom, extra - 2)
                        }
                        .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 16, verticalPadding: 8))

                        Button {
                            openPrivacyAndSecurity()
                        } label: {
                            Text("Privacy & Security…")
                                // Bordered pills are already 2pt taller than the primary one.
                                .padding(.bottom, extra - 2)
                        }
                        .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 16, verticalPadding: 8))
                    }
                }
                .padding(.vertical, 16)
                .padding(.horizontal, 18)
                .help("Clipboard access: \(expansionService.pasteboardAccessDescription)\nLast status: \(expansionService.lastExpansionStatus)")
            }
        }
    }

    private var grantedCount: Int {
        [
            expansionService.isInputMonitoringTrusted,
            expansionService.isAccessibilityTrusted,
            expansionService.isPostEventTrusted
        ].filter { $0 }.count
    }

    private var isOperational: Bool {
        grantedCount == 3 && expansionService.isMonitoring
    }

    private var healthBanner: some View {
        let color = isOperational ? theme.ok : theme.warn
        return HStack(spacing: 16) {
            Image(systemName: isOperational ? "checkmark" : "exclamationmark")
                .font(.system(size: theme.size(.xl) * 0.8, weight: .heavy))
                .foregroundStyle(color)
                .frame(width: theme.s(48), height: theme.s(48))
                .background(color.opacity(0.18), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(isOperational ? "Janus is fully operational" : "Action needed")
                    .janusFont(theme, .l, .bold)
                Text(healthSubtitle)
                    .janusFont(theme, .s)
                    .foregroundStyle(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            StatusCapsule(
                label: "\(grantedCount) / 3 granted",
                color: color,
                theme: theme,
                fillOpacity: 0.18,
                textStyle: .s,
                weight: .bold,
                horizontalPadding: 13,
                verticalPadding: 5
            )
        }
        .padding(.vertical, 19)
        .padding(.horizontal, 21)
        .janusSurface(
            color.opacity(isOperational ? 0.10 : 0.11),
            cornerRadius: 18,
            border: color.opacity(isOperational ? 0.30 : 0.32)
        )
        .accessibilityElement(children: .combine)
    }

    private var healthSubtitle: String {
        if isOperational {
            return "All permissions granted and the expansion monitor is running."
        }
        if grantedCount == 3 {
            return "All permissions are granted, but the expansion monitor isn't running."
        }
        return "Grant the highlighted permission for text expansion to work."
    }

    private var isRunning: Bool {
        expansionService.isMonitoring && store.library.manifest.settings.expansionEnabled
    }

    private var monitorTitle: String {
        guard expansionService.isMonitoring else { return "Stopped" }
        return store.library.manifest.settings.expansionEnabled ? "Running" : "Paused"
    }

    private var monitorColor: Color {
        guard expansionService.isMonitoring else { return theme.warn }
        return store.library.manifest.settings.expansionEnabled ? theme.ok : theme.faint
    }

    private var monitorSummary: String {
        let keys = expansionService.observedKeyCount == 1
            ? "1 key observed"
            : "\(expansionService.observedKeyCount.formatted()) keys observed"
        let lastKey = expansionService.lastObservedInput == "None" ? "no keys yet" : "last key redacted"
        return "\(keys) · \(lastKey)"
    }

    private func openPrivacyAndSecurity() {
        let missing = MacPermission.allCases.first { !expansionService.isTrusted($0) }
        store.openSystemSettings(for: missing ?? .accessibility)
    }
}

/// A permission row: a 34pt colored tile, name and purpose, then "✓ Granted" or a Grant pill.
private struct PermissionRow: View {
    var title: String
    var purpose: String
    var systemImage: String
    var tileColor: Color
    var isGranted: Bool
    var theme: JanusTheme
    var grant: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            ColorIconTile(
                systemImage: systemImage,
                color: tileColor,
                size: theme.s(34),
                cornerRadius: 9,
                glyphSize: theme.size(.s) * 0.9
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .janusFont(theme, .m, .semibold)
                Text(purpose)
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isGranted {
                StatusCapsule(
                    label: "✓ Granted",
                    color: theme.ok,
                    theme: theme,
                    fillOpacity: 0.14,
                    textStyle: .s,
                    weight: .emphasized,
                    horizontalPadding: 12,
                    verticalPadding: 4
                )
                .accessibilityLabel("\(title) granted")
            } else {
                Button("Grant ↗", action: grant)
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .s, weight: .emphasized, horizontalPadding: 15, verticalPadding: 7))
                    .accessibilityLabel("Grant \(title)")
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 18)
    }
}
