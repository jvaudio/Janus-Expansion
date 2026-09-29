import AppKit
import JanusCore
import SwiftUI

@main
struct JanusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = JanusStore()
    @StateObject private var onboarding = OnboardingCoordinator()
    @StateObject private var updater = JanusUpdateController()
    @AppStorage("janus.onboarding.state") private var onboardingStateData = ""

    var body: some Scene {
        WindowGroup("Janus") {
            let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: .light)

            ContentView()
                .environmentObject(store)
                .environmentObject(onboarding)
                .environmentObject(updater)
                .frame(minWidth: 1040, minHeight: 680)
                .font(theme.uiSwiftUIFont)
                .controlSize(theme.uiControlSize)
                .preferredColorScheme(JanusTheme.preferredColorScheme(for: store.library.manifest.settings.appearanceMode))
                .onAppear {
                    TextScaleKeyMonitor.shared.install(store: store)
                    onboarding.loadIfNeeded(from: onboardingStateData)
                    onboarding.startIfNeeded()
                    onboardingStateData = onboarding.serializedState
                }
                .onChange(of: onboarding.serializedState) { _, newValue in
                    onboardingStateData = newValue
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    store.flushLibraryPersistence()
                }
                .onOpenURL { url in
                    store.handleDeepLink(url)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1_600, height: 760)
        .commands {
            SidebarCommands()
            ToolbarCommands()
            CommandGroup(before: .toolbar) {
                Button("Larger Text") {
                    store.increaseTextScale()
                }
                .keyboardShortcut("+", modifiers: [.command])
                .disabled(store.library.manifest.settings.uiTextScale >= UITextScale.huge)

                Button("Smaller Text") {
                    store.decreaseTextScale()
                }
                .keyboardShortcut("-", modifiers: [.command])
                .disabled(store.library.manifest.settings.uiTextScale <= UITextScale.standard)

                Button("Reset Text Size") {
                    store.resetTextScale()
                }
                .keyboardShortcut("0", modifiers: [.command])

                Divider()
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates...") {
                    updater.checkForUpdates()
                }
                .disabled(!updater.canCheckForUpdates)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings...") {
                    SettingsOpener.open(store: store, updater: updater)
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
            CommandGroup(after: .help) {
                Button("Onboarding Tour") {
                    onboarding.startManualTour()
                    NSApp.activate(ignoringOtherApps: true)
                }
                Button("Reset Onboarding") {
                    onboarding.resetOnboarding()
                    onboardingStateData = onboarding.serializedState
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }

        MenuBarExtra("Janus", systemImage: store.library.manifest.settings.expansionEnabled ? "text.cursor" : "pause.circle") {
            Button("Open Janus") {
                NSApp.activate(ignoringOtherApps: true)
            }

            Button("Settings...") {
                SettingsOpener.open(store: store, updater: updater)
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
