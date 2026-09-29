import JanusCore
import ServiceManagement
import SwiftUI

/// General: the expansion switch, triggers and pasting, built-in snippets, and app-wide options.
struct GeneralSettingsPage: View {
    @EnvironmentObject private var store: JanusStore
    @EnvironmentObject private var updater: JanusUpdateController
    var theme: JanusTheme
    @StateObject private var launchAtLogin = LaunchAtLoginController()
    @State private var prefixDraft: String?
    @FocusState private var isPrefixFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsToggleCard(
                title: "Enable expansion",
                subtitle: "Watch for triggers as you type and expand them anywhere on your Mac.",
                isOn: Binding(
                    get: { settings.expansionEnabled },
                    set: { store.setExpansionEnabled($0) }
                ),
                theme: theme
            )

            SettingsGroup(title: "Triggers & pasting", theme: theme) {
                SettingsRow(title: "Default prefix", subtitle: prefixHint, theme: theme) {
                    prefixField
                }
                GroupedDivider(theme: theme)
                SettingsToggleRow(
                    title: "Prefer rich paste when available",
                    subtitle: "Keeps bold, links, and lists in apps that support it; falls back to plain text.",
                    isOn: Binding(
                        get: { settings.richPasteEnabled },
                        set: { store.library.manifest.settings.richPasteEnabled = $0 }
                    ),
                    theme: theme
                )
                GroupedDivider(theme: theme)
                SettingsToggleRow(
                    title: "Launch Janus at login",
                    subtitle: launchAtLogin.note,
                    isOn: Binding(
                        get: { launchAtLogin.isEnabled },
                        set: { launchAtLogin.setEnabled($0) }
                    ),
                    theme: theme
                )
            }

            BuiltInSnippetsSettingsView(theme: theme)

            SettingsGroup(title: "Quick Insert", theme: theme) {
                SettingsToggleRow(
                    title: "Contextual recommendations",
                    subtitle: "Rank trusted snippets using the active app, explicit search, recent use, and invocation-only context.",
                    isOn: settingBinding(\.contextualRecommendationsEnabled),
                    theme: theme
                )
                GroupedDivider(theme: theme)
                SettingsToggleRow(
                    title: "Use clipboard context",
                    subtitle: "Read the current clipboard when Quick Insert opens. Clipboard content is never saved.",
                    isOn: settingBinding(\.clipboardRecommendationsEnabled),
                    theme: theme
                )
                GroupedDivider(theme: theme)
                SettingsToggleRow(
                    title: "Show snippets in Spotlight",
                    subtitle: "Index titles of trusted text snippets. Janus never indexes snippet bodies, triggers, or actions.",
                    isOn: settingBinding(\.spotlightIndexingEnabled),
                    theme: theme
                )
            }

            SettingsGroup(title: "Diagnostics", theme: theme) {
                SettingsToggleRow(
                    title: "Store local system diagnostics",
                    subtitle: "On macOS 27, keep a bounded local archive of Apple's aggregated performance and crash reports. Reports are never uploaded, contain no snippet or typed text, and are deleted when this is turned off.",
                    isOn: settingBinding(\.systemDiagnosticsEnabled),
                    theme: theme
                )
            }

            SettingsGroup(title: "Software updates", theme: theme) {
                SettingsRow(title: "Installed version", subtitle: nil as String?, theme: theme) {
                    Text(updater.installedVersionDescription)
                        .janusFont(theme, .s)
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                        .textSelection(.enabled)
                }
                GroupedDivider(theme: theme)
                SettingsToggleRow(
                    title: "Automatically check for updates",
                    subtitle: "Check Janus's signed release feed each day and notify you when a new version is available.",
                    isOn: Binding(
                        get: { updater.automaticallyChecksForUpdates },
                        set: { updater.setAutomaticallyChecksForUpdates($0) }
                    ),
                    theme: theme
                )
                GroupedDivider(theme: theme)
                SettingsToggleRow(
                    title: "Automatically download updates",
                    subtitle: "Download verified updates in the background so they're ready to install when you choose.",
                    isOn: Binding(
                        get: { updater.automaticallyDownloadsUpdates },
                        set: { updater.setAutomaticallyDownloadsUpdates($0) }
                    ),
                    theme: theme
                )
                .disabled(!updater.automaticallyChecksForUpdates)
                .opacity(updater.automaticallyChecksForUpdates ? 1 : 0.45)
                GroupedDivider(theme: theme)
                HStack(spacing: 14) {
                    Button("Check for Updates…") {
                        updater.checkForUpdates()
                    }
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 15, verticalPadding: 7))
                    .disabled(!updater.canCheckForUpdates)
                    Text(updater.availabilityDescription)
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.faint)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 13)
                .padding(.horizontal, 18)
            }
        }
        .onAppear {
            launchAtLogin.refresh()
        }
    }

    private var settings: JanusSettings {
        store.library.manifest.settings
    }

    private func settingBinding(_ keyPath: WritableKeyPath<JanusSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { store.library.manifest.settings[keyPath: keyPath] },
            set: { store.library.manifest.settings[keyPath: keyPath] = $0 }
        )
    }

    /// "Type :gm to expand “gm”", with the example in accent SF Mono.
    private var prefixHint: Text {
        Text("Type ")
            + Text(verbatim: "\(settings.defaultPrefix)gm")
            .font(theme.font(.xs, mono: true))
            .foregroundStyle(theme.accent)
            + Text(" to expand “gm”")
    }

    /// The prefix input is styled as a keycap: 70pt wide, centered SF Mono `l` 700.
    private var prefixField: some View {
        TextField("", text: Binding(
            get: { prefixDraft ?? settings.defaultPrefix },
            set: { value in
                prefixDraft = value
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    store.library.manifest.settings.defaultPrefix = trimmed
                }
            }
        ))
        .textFieldStyle(.plain)
        .font(theme.font(.l, .bold, mono: true))
        .multilineTextAlignment(.center)
        .lineLimit(1)
        .focused($isPrefixFocused)
        .onSubmit { prefixDraft = nil }
        .onChange(of: isPrefixFocused) { _, isFocused in
            if !isFocused { prefixDraft = nil }
        }
        .frame(height: JanusFonts.normalLineHeight(size: theme.size(.l), weight: .bold, mono: true))
        .padding(.vertical, 8)
        .padding(.horizontal, 11)
        .frame(width: theme.s(70))
        .background {
            KeycapBackground(theme: theme, cornerRadius: 10, lip: 2)
        }
        .accessibilityLabel("Default prefix")
    }
}

/// Registers Janus as a login item through `SMAppService`.
@MainActor
final class LaunchAtLoginController: ObservableObject {
    @Published private(set) var isEnabled = false
    @Published private(set) var note: String?

    func refresh() {
        let status = SMAppService.mainApp.status
        isEnabled = status == .enabled || status == .requiresApproval
        note = status == .requiresApproval
            ? "Approve Janus in System Settings › General › Login Items."
            : nil
    }

    func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refresh()
        } catch {
            refresh()
            note = error.localizedDescription
        }
    }
}
