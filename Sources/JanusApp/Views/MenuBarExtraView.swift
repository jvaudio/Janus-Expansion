import AppKit
import JanusCore
import SwiftUI

/// The menu bar extra: expansion status and toggle, app commands, and recent snippets.
struct MenuBarExtraView: View {
    @EnvironmentObject private var store: JanusStore
    @EnvironmentObject private var updater: JanusUpdateController
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
        let isActive = store.library.manifest.settings.expansionEnabled

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Circle()
                    .fill(isActive ? theme.ok : theme.faint)
                    .frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isActive ? "Expansion active" : "Expansion paused")
                        .janusFont(theme, .m, .semibold)
                        .lineLimit(1)
                    Text("\(triggerCount) triggers · \(syncSummary)")
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                JanusToggle(
                    isOn: Binding(
                        get: { store.library.manifest.settings.expansionEnabled },
                        set: { store.setExpansionEnabled($0) }
                    ),
                    theme: theme,
                    onColor: theme.ok,
                    accessibilityLabel: "Expansion"
                )
            }
            .padding(.top, 10)
            .padding(.horizontal, 10)
            .padding(.bottom, 12)

            MenuDivider(theme: theme)
                .padding(.top, 2)
                .padding(.bottom, 6)

            MenuItem(label: "Open Janus", shortcut: "", theme: theme) {
                openMainWindow()
            }
            MenuItem(label: "Settings…", shortcut: "⌘,", theme: theme) {
                SettingsOpener.open(store: store, updater: updater)
            }
            MenuItem(label: "Quick Insert", shortcut: "⌥Space", theme: theme) {
                store.showQuickInsert()
                openMainWindow()
            }
            MenuItem(label: "Transform Selection", shortcut: "⌥T", theme: theme) {
                store.showSelectionTransform()
                openMainWindow()
            }
            MenuItem(label: "AI Drafting", shortcut: "⌥A", theme: theme) {
                store.showAIDrafting()
                openMainWindow()
            }
            MenuItem(label: "Save Selection as Snippet", shortcut: "⌥⇧C", theme: theme) {
                store.showCapture()
                openMainWindow()
            }
            MenuItem(label: "Rewrite Selection…", shortcut: "⌥⇧R", theme: theme) {
                store.showRewrite()
                openMainWindow()
            }
            MenuItem(label: "Undo Last Expansion", shortcut: "⌥⌘Z", theme: theme) {
                store.undoLastExpansion()
            }

            MenuDivider(theme: theme)
                .padding(.vertical, 6)

            MenuItem(label: isActive ? "Pause Expansion" : "Resume Expansion", shortcut: "⇧⌘E", theme: theme) {
                store.toggleExpansion()
            }
            MenuItem(label: "Sync Now", shortcut: "", theme: theme) {
                store.startGitHubSync()
            }

            let recent = Array(store.recentSnippets.prefix(5))
            if !recent.isEmpty {
                SectionLabel(text: "Recent", theme: theme)
                    .padding(.top, 6)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 4)
                ForEach(recent) { snippet in
                    RecentRow(snippet: snippet, theme: theme) {
                        store.selectedSnippetID = snippet.id
                        openMainWindow()
                    }
                }
            }
        }
        .foregroundStyle(theme.text)
        .padding(8)
        .frame(width: theme.s(300))
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                theme.sheet
            }
            .ignoresSafeArea()
        }
        .preferredColorScheme(JanusTheme.preferredColorScheme(for: store.library.manifest.settings.appearanceMode))
    }

    private var triggerCount: Int {
        store.expansionHealthSnapshot.activeTriggerCount
    }

    private var syncSummary: String {
        switch store.syncState {
        case .synced: "Synced just now"
        case .unsynced: "Unsynced changes"
        case .checking: "Checking sync"
        case .syncing: "Syncing"
        case .error: "Sync needs attention"
        case .notConfigured: "Sync not configured"
        }
    }

    private func openMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows
            .first { $0.canBecomeMain && $0.title == "Janus" }?
            .makeKeyAndOrderFront(nil)
    }
}

private struct MenuDivider: View {
    var theme: JanusTheme

    var body: some View {
        Rectangle()
            .fill(theme.line)
            .frame(height: 1)
            .padding(.horizontal, 8)
    }
}

/// A command row that fills with the accent on hover, like a native menu highlight.
private struct MenuItem: View {
    var label: String
    var shortcut: String
    var theme: JanusTheme
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(label)
                    .janusFont(theme, .s)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(shortcut)
                    .janusFont(theme, .xs)
                    .janusTracking(0.04, size: theme.size(.xs))
                    .opacity(0.6)
                    .fixedSize()
            }
            .foregroundStyle(isHovered ? theme.onAccent : theme.text)
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .background(isHovered ? theme.accent : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(label)
    }
}

private struct RecentRow: View {
    @EnvironmentObject private var store: JanusStore
    var snippet: Snippet
    var theme: JanusTheme
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Keycap(
                    text: SnippetDisplay.primaryTrigger(snippet, defaultPrefix: store.library.manifest.settings.defaultPrefix),
                    size: .xs,
                    theme: theme,
                    weight: .regular,
                    lip: 1
                )
                Text(snippet.title)
                    .janusFont(theme, .s)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .background(isHovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel("Open \(snippet.title)")
    }
}
