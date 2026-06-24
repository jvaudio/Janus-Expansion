import AppKit
import JanusCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: JanusStore
    @EnvironmentObject private var onboarding: OnboardingCoordinator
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
            .onboardingAnchor(.toolbar)

            HStack(spacing: 0) {
                if !isLibraryCollapsed {
                    SidebarView()
                        .frame(width: 240)
                        .onboardingAnchor(.sidebar)
                    PaneDivider(theme: theme)
                }

                SnippetListView()
                    .frame(width: 300)
                    .onboardingAnchor(.snippetList)

                PaneDivider(theme: theme)

                SnippetEditorView()
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                    .onboardingAnchor(.editor)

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
            prepareOnboardingTarget()
        }
        .onChange(of: onboarding.currentStepID) { _, _ in
            prepareOnboardingTarget()
        }
        .onboardingTourOverlay(theme: theme, allowedTargets: OnboardingTarget.mainWindowTourTargets) {
            prepareOnboardingTarget(force: true)
        }
        .sheet(isPresented: $store.isImportSheetPresented) {
            EspansoImportSheet()
                .environmentObject(store)
                .environmentObject(onboarding)
                .onboardingTourOverlay(theme: theme, allowedTargets: [.importEspanso]) {
                    prepareOnboardingTarget(force: true)
                }
        }
        .sheet(isPresented: $store.isDiagnosticsPresented) {
            ExpansionDiagnosticsView()
                .environmentObject(store)
                .environmentObject(onboarding)
                .onboardingTourOverlay(theme: theme, allowedTargets: [.expansionControls]) {
                    prepareOnboardingTarget(force: true)
                }
        }
        .sheet(isPresented: $store.isLibraryHealthPresented) {
            LibraryHealthView()
                .environmentObject(store)
                .environmentObject(onboarding)
                .onboardingTourOverlay(theme: theme, allowedTargets: [.libraryHealth]) {
                    prepareOnboardingTarget(force: true)
                }
        }
        .sheet(isPresented: $store.isQuickInsertPresented) {
            QuickInsertView()
                .environmentObject(store)
                .environmentObject(onboarding)
                .onboardingTourOverlay(theme: theme, allowedTargets: [.quickInsert]) {
                    prepareOnboardingTarget(force: true)
                }
        }
        .sheet(isPresented: $store.isSnippetTestPresented) {
            SnippetTestHarnessView()
                .environmentObject(store)
                .environmentObject(onboarding)
                .onboardingTourOverlay(theme: theme, allowedTargets: [.snippetTest]) {
                    prepareOnboardingTarget(force: true)
                }
        }
        .sheet(isPresented: $store.isSelectionTransformPresented) {
            SelectionTransformView()
                .environmentObject(store)
                .environmentObject(onboarding)
                .onboardingTourOverlay(theme: theme, allowedTargets: [.selectionTransform]) {
                    prepareOnboardingTarget(force: true)
                }
        }
        .sheet(isPresented: $store.isAIDraftingPresented) {
            AIDraftingView()
                .environmentObject(store)
                .environmentObject(onboarding)
                .onboardingTourOverlay(theme: theme, allowedTargets: [.aiDrafting]) {
                    prepareOnboardingTarget(force: true)
                }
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
                .environmentObject(onboarding)
                .onboardingTourOverlay(theme: theme, allowedTargets: [.editor]) {
                    prepareOnboardingTarget(force: true)
                }
        }
    }

    private func prepareOnboardingTarget(force: Bool = false) {
        guard let target = onboarding.currentStep?.target else { return }

        switch target {
        case .sidebar, .settings, .libraryHealth:
            isLibraryCollapsed = false
        case .triggers, .tags, .appScope, .packageTrust, .snippetTest:
            isInspectorCollapsed = false
        default:
            break
        }

        if force, target == .settings {
            dismissOnboardingSheets()
            SettingsOpener.open(store: store, onboarding: onboarding)
            return
        }

        if !target.opensSheetDuringTour, activeOnboardingSheetTarget != nil {
            dismissOnboardingSheets()
        }

        guard force || target.opensSheetDuringTour else { return }

        if let activeOnboardingSheetTarget, activeOnboardingSheetTarget != target {
            guard force else { return }
            dismissOnboardingSheets()
            if target.opensSheetDuringTour {
                DispatchQueue.main.async {
                    prepareOnboardingTarget(force: true)
                }
            }
            return
        }

        switch target {
        case .snippetTest:
            store.showSnippetTestHarness()
        case .importEspanso:
            store.showImportSheet()
        case .libraryHealth:
            store.showLibraryHealth()
        case .quickInsert:
            store.showQuickInsert()
        case .selectionTransform:
            store.selectionTransformStatus = "No selection captured for the onboarding preview."
            store.selectionTransformSourceText = ""
            store.isSelectionTransformPresented = true
        case .aiDrafting:
            store.showAIDrafting()
        case .expansionControls:
            store.showDiagnostics()
        default:
            break
        }
    }

    private func dismissOnboardingSheets() {
        store.isImportSheetPresented = false
        store.isDiagnosticsPresented = false
        store.isLibraryHealthPresented = false
        store.isQuickInsertPresented = false
        store.isSnippetTestPresented = false
        store.isSelectionTransformPresented = false
        store.isAIDraftingPresented = false
    }

    private var activeOnboardingSheetTarget: OnboardingTarget? {
        if store.isImportSheetPresented { return .importEspanso }
        if store.isDiagnosticsPresented { return .expansionControls }
        if store.isLibraryHealthPresented { return .libraryHealth }
        if store.isQuickInsertPresented { return .quickInsert }
        if store.isSnippetTestPresented { return .snippetTest }
        if store.isSelectionTransformPresented { return .selectionTransform }
        if store.isAIDraftingPresented { return .aiDrafting }
        return nil
    }
}

private extension OnboardingTarget {
    static let mainWindowTourTargets: Set<OnboardingTarget> = [
        .welcome,
        .toolbar,
        .sidebar,
        .search,
        .snippetList,
        .newSnippet,
        .editor,
        .insertionMode,
        .wysiwygEditor,
        .triggers,
        .tags,
        .appScope,
        .packageTrust,
        .settings,
        .menuBar,
        .finish
    ]

    var opensSheetDuringTour: Bool {
        switch self {
        case .snippetTest, .importEspanso, .libraryHealth, .quickInsert, .selectionTransform, .aiDrafting, .expansionControls:
            return true
        default:
            return false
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
            .onboardingAnchor(.menuBar)

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(theme.mutedText)
                TextField("Search snippets, triggers, tags...", text: $store.searchText)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 12)
            .frame(minWidth: 260, idealWidth: 460, maxWidth: 460, minHeight: 32, idealHeight: 32, maxHeight: 32)
            .onboardingAnchor(.search)
            .background(theme.elevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(theme.border, lineWidth: 1)
            }
            .accessibilityLabel("Search snippets, triggers, tags, folders, channels, and packages")

            Spacer(minLength: 12)

            Button {
                store.createSnippet()
            } label: {
                Label("New", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
            }
            .onboardingAnchor(.newSnippet)
            .buttonStyle(PrimaryToolbarButtonStyle(theme: theme))
            .accessibilityLabel("Create new snippet")

            Button {
                store.showImportSheet()
            } label: {
                Label("Import", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(JanusToolbarButtonStyle(theme: theme))
            .onboardingAnchor(.importEspanso)
            .accessibilityLabel("Import Espanso")

            Button {
                store.showQuickInsert()
            } label: {
                Image(systemName: "text.magnifyingglass")
                    .frame(width: 18)
            }
            .buttonStyle(JanusToolbarButtonStyle(theme: theme))
            .help("Quick Insert")
            .onboardingAnchor(.quickInsert)
            .accessibilityLabel("Quick Insert")

            Button {
                store.showSelectionTransform()
            } label: {
                Image(systemName: "wand.and.stars")
                    .frame(width: 18)
            }
            .buttonStyle(JanusToolbarButtonStyle(theme: theme))
            .help("Transform Selection")
            .onboardingAnchor(.selectionTransform)
            .accessibilityLabel("Transform Selection")

            Button {
                store.showAIDrafting()
            } label: {
                Image(systemName: "sparkles")
                    .frame(width: 18)
            }
            .buttonStyle(JanusToolbarButtonStyle(theme: theme))
            .help("AI Drafting")
            .onboardingAnchor(.aiDrafting)
            .accessibilityLabel("AI Drafting")

            Button {
                store.showDiagnostics()
            } label: {
                Image(systemName: "stethoscope")
                    .frame(width: 18)
            }
            .buttonStyle(JanusToolbarButtonStyle(theme: theme))
            .help("Expansion Diagnostics")
            .onboardingAnchor(.expansionControls)
            .accessibilityLabel("Expansion Diagnostics")

            Button {
                store.toggleExpansion()
            } label: {
                Image(systemName: store.library.manifest.settings.expansionEnabled ? "bolt.fill" : "pause.circle")
                    .foregroundStyle(store.library.manifest.settings.expansionEnabled ? theme.accent : theme.mutedText)
                    .frame(width: 18)
            }
            .buttonStyle(JanusToolbarButtonStyle(theme: theme))
            .help(store.library.manifest.settings.expansionEnabled ? "Expansion Active" : "Expansion Paused")
            .accessibilityLabel(store.library.manifest.settings.expansionEnabled ? "Expansion Active" : "Expansion Paused")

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
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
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
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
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
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .background(configuration.isPressed ? theme.accent.opacity(0.78) : theme.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}
