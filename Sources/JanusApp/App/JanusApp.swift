import AppKit
import JanusCore
import SwiftUI

@main
struct JanusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = JanusStore()

    var body: some Scene {
        WindowGroup("Janus") {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 1040, minHeight: 680)
                .preferredColorScheme(JanusTheme.preferredColorScheme(for: store.library.manifest.settings.appearanceMode))
        }
        .commands {
            SidebarCommands()
            ToolbarCommands()
            CommandGroup(replacing: .appSettings) {
                Button("Settings...") {
                    SettingsOpener.open(store: store)
                }
                .keyboardShortcut(",", modifiers: [.command])
            }
            CommandMenu("Snippets") {
                Button("New Snippet") {
                    store.createSnippet()
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button("Quick Insert") {
                    store.showQuickInsert()
                }
                .keyboardShortcut(" ", modifiers: [.option])

                Button("Transform Selection") {
                    store.showSelectionTransform()
                }
                .keyboardShortcut("t", modifiers: [.option])

                Button("AI Drafting") {
                    store.showAIDrafting()
                }
                .keyboardShortcut("a", modifiers: [.option])

                Button("Rewrite Selection with AI") {
                    store.showAIDraftingFromSelection(kind: .rewriteSelection)
                }
                .keyboardShortcut("r", modifiers: [.option, .shift])

                Button("Summarize Selection with AI") {
                    store.showAIDraftingFromSelection(kind: .summarizeSelection)
                }
                .keyboardShortcut("s", modifiers: [.option, .shift])

                Button(store.library.manifest.settings.expansionEnabled ? "Pause Expansion" : "Resume Expansion") {
                    store.toggleExpansion()
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra("Janus", systemImage: store.library.manifest.settings.expansionEnabled ? "text.cursor" : "pause.circle") {
            Button("Open Janus") {
                NSApp.activate(ignoringOtherApps: true)
            }

            Button("Settings...") {
                SettingsOpener.open(store: store)
            }

            Button("Quick Insert") {
                store.showQuickInsert()
                NSApp.activate(ignoringOtherApps: true)
            }

            Button("Transform Selection") {
                store.showSelectionTransform()
                NSApp.activate(ignoringOtherApps: true)
            }

            Button("AI Drafting") {
                store.showAIDrafting()
                NSApp.activate(ignoringOtherApps: true)
            }

            Button("Rewrite Selection with AI") {
                store.showAIDraftingFromSelection(kind: .rewriteSelection)
                NSApp.activate(ignoringOtherApps: true)
            }

            Button("Summarize Selection with AI") {
                store.showAIDraftingFromSelection(kind: .summarizeSelection)
                NSApp.activate(ignoringOtherApps: true)
            }

            Divider()

            Button(store.library.manifest.settings.expansionEnabled ? "Pause Expansion" : "Resume Expansion") {
                store.toggleExpansion()
            }

            Button("Sync Now") {
                store.startGitHubSync()
            }

            Divider()

            ForEach(store.recentSnippets.prefix(5)) { snippet in
                Button(snippet.title) {
                    store.selectedSnippetID = snippet.id
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
}
