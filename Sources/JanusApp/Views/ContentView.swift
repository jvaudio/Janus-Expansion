import AppKit
import JanusCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @SceneStorage("janus.libraryPaneCollapsed") private var isLibraryCollapsed = false
    @SceneStorage("janus.inspectorPaneCollapsed") private var isInspectorCollapsed = false

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)

        VStack(spacing: 0) {
            JanusTopToolbar(
                theme: theme,
                isLibraryCollapsed: $isLibraryCollapsed,
                isInspectorCollapsed: $isInspectorCollapsed
            )
            .frame(height: 64)

            HStack(spacing: 0) {
                if !isLibraryCollapsed {
                    SidebarView()
                        .frame(width: 240)
                    PaneDivider(theme: theme)
                }

                SnippetListView()
                    .frame(width: 300)

                PaneDivider(theme: theme)

                SnippetEditorView()
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)

                if !isInspectorCollapsed {
                    PaneDivider(theme: theme)
                    InspectorPane()
                        .frame(width: 320)
                }
            }
        }
        .background(theme.background)
        .ignoresSafeArea(.container, edges: .top)
        .overlay {
            WindowChromeConfigurator()
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        }
        .onAppear {
            store.startExpansionMonitoring()
        }
        .sheet(isPresented: $store.isImportSheetPresented) {
            EspansoImportSheet()
                .environmentObject(store)
        }
        .sheet(isPresented: $store.isDiagnosticsPresented) {
            ExpansionDiagnosticsView()
                .environmentObject(store)
        }
        .sheet(isPresented: $store.isLibraryHealthPresented) {
            LibraryHealthView()
                .environmentObject(store)
        }
        .sheet(isPresented: $store.isQuickInsertPresented) {
            QuickInsertView()
                .environmentObject(store)
        }
        .sheet(isPresented: $store.isSnippetTestPresented) {
            SnippetTestHarnessView()
                .environmentObject(store)
        }
        .sheet(isPresented: $store.isSelectionTransformPresented) {
            SelectionTransformView()
                .environmentObject(store)
        }
        .sheet(isPresented: $store.isAIDraftingPresented) {
            AIDraftingView()
                .environmentObject(store)
        }
        .sheet(isPresented: Binding(
            get: { store.isExpansionFormPresented },
            set: { isPresented in
                if !isPresented {
                    store.cancelExpansionForm()
                }
            }
        )) {
            ExpansionFormView()
                .environmentObject(store)
        }
    }
}

private struct JanusTopToolbar: View {
    @EnvironmentObject private var store: JanusStore
    var theme: JanusTheme
    @Binding var isLibraryCollapsed: Bool
    @Binding var isInspectorCollapsed: Bool

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                Text("Janus")
                    .font(.headline.weight(.semibold))

                IconButton(systemImage: "sidebar.left", help: "Toggle Library") {
                    isLibraryCollapsed.toggle()
                }
            }
            .frame(width: 140, alignment: .leading)

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(theme.mutedText)
                TextField("Search snippets, triggers, tags...", text: $store.searchText)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 12)
            .frame(minWidth: 260, idealWidth: 460, maxWidth: 460, minHeight: 32, idealHeight: 32, maxHeight: 32)
            .background(theme.elevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(theme.border, lineWidth: 1)
            }

            Spacer(minLength: 12)

            Button {
                store.createSnippet()
            } label: {
                Label("New", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(PrimaryToolbarButtonStyle(theme: theme))

            Button {
                store.showImportSheet()
            } label: {
                Label("Import", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(JanusToolbarButtonStyle(theme: theme))

            Button {
                store.showQuickInsert()
            } label: {
                Image(systemName: "text.magnifyingglass")
                    .frame(width: 18)
            }
            .buttonStyle(JanusToolbarButtonStyle(theme: theme))
            .help("Quick Insert")

            Button {
                store.showSelectionTransform()
            } label: {
                Image(systemName: "wand.and.stars")
                    .frame(width: 18)
            }
            .buttonStyle(JanusToolbarButtonStyle(theme: theme))
            .help("Transform Selection")

            Button {
                store.showAIDrafting()
            } label: {
                Image(systemName: "sparkles")
                    .frame(width: 18)
            }
            .buttonStyle(JanusToolbarButtonStyle(theme: theme))
            .help("AI Drafting")

            Button {
                store.showDiagnostics()
            } label: {
                Image(systemName: "stethoscope")
                    .frame(width: 18)
            }
            .buttonStyle(JanusToolbarButtonStyle(theme: theme))
            .help("Expansion Diagnostics")

            Button {
                store.toggleExpansion()
            } label: {
                Image(systemName: store.library.manifest.settings.expansionEnabled ? "bolt.fill" : "pause.circle")
                    .foregroundStyle(store.library.manifest.settings.expansionEnabled ? theme.accent : theme.mutedText)
                    .frame(width: 18)
            }
            .buttonStyle(JanusToolbarButtonStyle(theme: theme))
            .help(store.library.manifest.settings.expansionEnabled ? "Expansion Active" : "Expansion Paused")

            IconButton(systemImage: "sidebar.right", help: "Toggle Inspector") {
                isInspectorCollapsed.toggle()
            }
        }
        .padding(.leading, 96)
        .padding(.trailing, 16)
        .padding(.bottom, 6)
        .background(theme.pane)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.border).frame(height: 1)
        }
    }
}

private struct InspectorPane: View {
    @EnvironmentObject private var store: JanusStore

    var body: some View {
        if let snippet = store.selectedSnippet {
            InspectorView(snippet: snippet)
        } else {
            ContentUnavailableView("No Inspector", systemImage: "sidebar.right", description: Text("Select a snippet to edit triggers, tags, and trust."))
        }
    }
}

private struct PaneDivider: View {
    var theme: JanusTheme

    var body: some View {
        Rectangle()
            .fill(theme.border)
            .frame(width: 1)
    }
}

private struct IconButton: View {
    var systemImage: String
    var help: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}

private struct JanusToolbarButtonStyle: ButtonStyle {
    var theme: JanusTheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 10)
            .frame(minWidth: 78, minHeight: 32)
            .background(configuration.isPressed ? theme.selected : theme.elevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(theme.border, lineWidth: 1)
            }
    }
}

private struct PrimaryToolbarButtonStyle: ButtonStyle {
    var theme: JanusTheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(minWidth: 78, minHeight: 32)
            .background(configuration.isPressed ? theme.accent.opacity(0.78) : theme.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}
