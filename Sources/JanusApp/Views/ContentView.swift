import AppKit
import JanusCore
import SwiftUI

enum SnippetViewMode: String, CaseIterable {
    case list
    case cards
}

enum CardsGrouping: String, CaseIterable {
    case tag
    case folder
    case trust
    case channel

    var label: String {
        switch self {
        case .tag: "Tag"
        case .folder: "Folder"
        case .trust: "Trust"
        case .channel: "Channel"
        }
    }
}

/// A user's explicit pane choice. `auto` lets the available room decide.
enum PaneOverride: String {
    case auto
    case shown
    case hidden

    func resolve(automatic: Bool) -> Bool {
        switch self {
        case .auto: automatic
        case .shown: true
        case .hidden: false
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var store: JanusStore
    @EnvironmentObject private var onboarding: OnboardingCoordinator
    @EnvironmentObject private var updater: JanusUpdateController
    @Environment(\.colorScheme) private var colorScheme
    @SceneStorage("janus27.viewMode") private var viewModeRaw = SnippetViewMode.list.rawValue
    @SceneStorage("janus27.cardsGroupBy") private var groupByRaw = CardsGrouping.tag.rawValue
    @SceneStorage("janus27.sidebarOverride") private var sidebarOverrideRaw = PaneOverride.auto.rawValue
    @SceneStorage("janus27.inspectorOverride") private var inspectorOverrideRaw = PaneOverride.auto.rawValue
    @State private var isTextSizeOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Pane and view choices from before the tour, which shows panes as it goes and puts them back after.
    @State private var layoutBeforeTour: LayoutChoices?
    @ObservedObject private var importRouter = ImportSheetRouter.shared
    /// Per window, so the "You type" keycap opens the trigger editor in its own window.
    @StateObject private var triggerEditorRouter = TriggerEditorRouter()
    @State private var isInspectorVisible = false

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)

        if let error = store.libraryLoadError {
            VStack(spacing: 16) {
                Text("Your library could not be opened").font(.title2)
                Text("The original file has been preserved. Restore a working library.json from a backup, then retry.")
                Text(error).foregroundStyle(.secondary)
                HStack {
                    Button("Show Library File") { LibraryPersistence.revealLibrary() }
                    Button("Retry") { store.retryLibraryLoad() }
                }
            }
            .padding(32)
        } else {
        GeometryReader { proxy in
            let layout = WorkspaceLayout(
                width: proxy.size.width,
                scale: theme.scale,
                sidebarOverride: sidebarOverride,
                inspectorOverride: inspectorOverride
            )

            HStack(spacing: 10) {
                if layout.showsSidebar {
                    SidebarView {
                        sidebarOverrideRaw = PaneOverride.hidden.rawValue
                    }
                    .frame(width: theme.s(252))
                    .onboardingAnchor(.sidebar)
                }

                VStack(spacing: 0) {
                    MainToolbar(
                        theme: theme,
                        layout: layout,
                        viewMode: viewModeBinding,
                        isTextSizeOpen: $isTextSizeOpen,
                        showSidebar: {
                            sidebarOverrideRaw = PaneOverride.shown.rawValue
                        },
                        toggleInspector: {
                            inspectorOverrideRaw = (layout.showsInspector ? PaneOverride.hidden : PaneOverride.shown).rawValue
                        }
                    )
                    .zIndex(2)
                    .onboardingAnchor(.toolbar)

                    HStack(spacing: 10) {
                        switch viewMode {
                        case .list:
                            SnippetListView()
                                .frame(width: layout.listWidth(theme: theme, available: contentWidth(proxy: proxy, layout: layout, theme: theme)))
                                .onboardingAnchor(.snippetList)

                            SnippetEditorView()
                                .frame(minWidth: theme.s(380), maxWidth: .infinity, maxHeight: .infinity)
                                .onboardingAnchor(.editor)
                        case .cards:
                            SnippetGalleryView(groupBy: groupByBinding) {
                                viewModeRaw = SnippetViewMode.list.rawValue
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .onboardingAnchor(.snippetList)
                        }

                        if layout.showsInspector {
                            InspectorPane()
                                .frame(width: theme.s(318))
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            // The design's 10pt window padding sits inside a 1pt window border.
            .padding(11)
            .onChange(of: layout.showsInspector, initial: true) { _, isShown in
                isInspectorVisible = isShown
            }
            .accessibilityHidden(activeSheet != nil)
            .overlay {
                WindowChromeConfigurator(
                    // Window inset + panel border + row padding + half the 26pt row / 12pt light.
                    trafficLightCenter: layout.showsSidebar
                        ? CGPoint(x: 11 + 1 + 16 + 6, y: 11 + 1 + 15 + 13)
                        : CGPoint(x: 11 + 4 + 6 + 6, y: 11 + 4 + toolbarRowHeight(layout: layout, theme: theme) / 2)
                )
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
            }
        }
        .foregroundStyle(theme.text)
        .janusFont(theme, .m)
        .background {
            ZStack {
                VisualEffectBackground(material: .underWindowBackground, blendingMode: .behindWindow)
                theme.win
            }
            .ignoresSafeArea()
        }
        .ignoresSafeArea(.container, edges: .top)
        .overlayPreferenceValue(TextSizeAnchorKey.self) { anchor in
            GeometryReader { proxy in
                if isTextSizeOpen, let anchor {
                    let rect = proxy[anchor]
                    ZStack(alignment: .topLeading) {
                        Color.black.opacity(0.001)
                            .onTapGesture { isTextSizeOpen = false }
                        TextSizePopover(theme: theme) { value in
                            store.updateTextScale(value)
                        }
                        .frame(width: theme.s(300))
                        .offset(x: rect.maxX - theme.s(300), y: rect.maxY + 10)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .opacity.combined(with: .offset(y: 8)).combined(with: .scale(scale: 0.97, anchor: .topTrailing))
                        )
                    }
                }
            }
            .ignoresSafeArea()
            .animation(.janus(0.22), value: isTextSizeOpen)
        }
        .onEscapeKey(isActive: isTextSizeOpen) {
            isTextSizeOpen = false
        }
        .onAppear {
            store.startExpansionMonitoring()
            if onboarding.isActive {
                layoutBeforeTour = currentLayoutChoices
            }
            prepareOnboardingTarget()
        }
        .onChange(of: onboarding.isActive) { _, isActive in
            if isActive {
                layoutBeforeTour = currentLayoutChoices
            } else if let choices = layoutBeforeTour {
                sidebarOverrideRaw = choices.sidebarOverride
                inspectorOverrideRaw = choices.inspectorOverride
                viewModeRaw = choices.viewMode
                layoutBeforeTour = nil
            }
        }
        .onChange(of: triggerEditorRouter.request) { _, request in
            // Show a hidden inspector so the requested trigger editor can open in it.
            if request != nil, !isInspectorVisible {
                inspectorOverrideRaw = PaneOverride.shown.rawValue
            }
        }
        .onChange(of: onboarding.currentStepID) { _, _ in
            prepareOnboardingTarget()
        }
        .overlay {
            JanusSheetPresenter(theme: theme, sheet: activeSheet, close: closeSheet) { sheet in
                sheetCard(sheet)
            }
        }
        .onChange(of: activeSheet) { _, sheet in
            guard sheet != nil else { return }
            isTextSizeOpen = false
            // Keep keystrokes from reaching the editor behind the sheet.
            NSApp.keyWindow?.makeFirstResponder(nil)
        }
        .onboardingTourOverlay(theme: theme, allowedTargets: OnboardingTarget.mainWindowTourTargets)
        .environmentObject(triggerEditorRouter)
        }
    }

    /// One in-window sheet at a time; the fill-in form takes priority because an expansion is waiting on it.
    private var activeSheet: JanusSheetID? {
        if store.isExpansionFormPresented { return .fillIn }
        if store.isQuickInsertPresented { return .quickInsert }
        if store.isCapturePresented { return .capture }
        if store.isRewritePresented { return .rewrite }
        if store.isTemplateBuilderPresented { return .templateBuilder }
        if store.isHistoryPresented { return .history }
        if store.isSelectionTransformPresented { return .transform }
        if store.isAIDraftingPresented { return .aiDrafting }
        if store.isImportSheetPresented, !importRouter.isHostedInSettings { return .importEspanso }
        if store.isSnippetTestPresented { return .testHarness }
        if store.isLibraryHealthPresented { return .libraryHealth }
        if store.isDiagnosticsPresented { return .diagnostics }
        return nil
    }

    private func closeSheet(_ sheet: JanusSheetID) {
        switch sheet {
        case .fillIn: store.cancelExpansionForm()
        case .quickInsert: store.isQuickInsertPresented = false
        case .transform: store.isSelectionTransformPresented = false
        case .aiDrafting: store.isAIDraftingPresented = false
        case .importEspanso: store.isImportSheetPresented = false
        case .testHarness: store.isSnippetTestPresented = false
        case .libraryHealth: store.isLibraryHealthPresented = false
        case .diagnostics: store.isDiagnosticsPresented = false
        case .capture: store.isCapturePresented = false
        case .templateBuilder: store.isTemplateBuilderPresented = false
        case .rewrite: store.isRewritePresented = false
        case .history: store.isHistoryPresented = false
        }
    }

    @ViewBuilder
    private func sheetCard(_ sheet: JanusSheetID) -> some View {
        switch sheet {
        case .fillIn: ExpansionFormView()
        case .quickInsert: QuickInsertView()
        case .transform: SelectionTransformView()
        case .aiDrafting: AIDraftingView()
        case .importEspanso: EspansoImportSheet()
        case .testHarness: SnippetTestHarnessView()
        case .libraryHealth: LibraryHealthView()
        case .diagnostics: ExpansionDiagnosticsView()
        case .capture: CaptureSheet()
        case .templateBuilder: TemplateBuilderSheet()
        case .rewrite: RewriteSheet()
        case .history: HistorySheet()
        }
    }

    private var viewMode: SnippetViewMode {
        SnippetViewMode(rawValue: viewModeRaw) ?? .list
    }

    private struct LayoutChoices {
        var sidebarOverride: String
        var inspectorOverride: String
        var viewMode: String
    }

    private var currentLayoutChoices: LayoutChoices {
        LayoutChoices(sidebarOverride: sidebarOverrideRaw, inspectorOverride: inspectorOverrideRaw, viewMode: viewModeRaw)
    }

    private var viewModeBinding: Binding<SnippetViewMode> {
        Binding(
            get: { viewMode },
            set: { viewModeRaw = $0.rawValue }
        )
    }

    private var groupByBinding: Binding<CardsGrouping> {
        Binding(
            get: { CardsGrouping(rawValue: groupByRaw) ?? .tag },
            set: { groupByRaw = $0.rawValue }
        )
    }

    private var sidebarOverride: PaneOverride {
        PaneOverride(rawValue: sidebarOverrideRaw) ?? .auto
    }

    private var inspectorOverride: PaneOverride {
        PaneOverride(rawValue: inspectorOverrideRaw) ?? .auto
    }

    /// The toolbar row is as tall as its tallest control: the tool group when shown, else 38×scale.
    private func toolbarRowHeight(layout: WorkspaceLayout, theme: JanusTheme) -> CGFloat {
        layout.showsTools ? theme.s(32) + 8 : theme.s(38)
    }

    private func contentWidth(proxy: GeometryProxy, layout: WorkspaceLayout, theme: JanusTheme) -> CGFloat {
        var width = proxy.size.width - 22
        if layout.showsSidebar {
            width -= theme.s(252) + 10
        }
        if layout.showsInspector {
            width -= theme.s(318) + 10
        }
        return width
    }

    private func prepareOnboardingTarget(force: Bool = false) {
        guard let target = onboarding.currentStep?.target else { return }

        switch target {
        case .sidebar, .settings, .libraryHealth, .menuBar:
            sidebarOverrideRaw = PaneOverride.shown.rawValue
        case .triggers, .tags, .appScope, .packageTrust:
            inspectorOverrideRaw = PaneOverride.shown.rawValue
        case .editor, .insertionMode, .wysiwygEditor, .snippetTest:
            viewModeRaw = SnippetViewMode.list.rawValue
        default:
            break
        }

        if force, target == .settings {
            dismissOnboardingSheets()
            SettingsOpener.open(store: store, onboarding: onboarding, updater: updater)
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
            importRouter.isHostedInSettings = false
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
        store.isCapturePresented = false
        store.isRewritePresented = false
        store.isTemplateBuilderPresented = false
        store.isHistoryPresented = false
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

/// Adaptive layout driven by `room`, the window width divided by the text scale.
struct WorkspaceLayout {
    var room: CGFloat
    var showsSidebar: Bool
    var showsInspector: Bool

    init(width: CGFloat, scale: CGFloat, sidebarOverride: PaneOverride, inspectorOverride: PaneOverride) {
        room = width / max(scale, 0.01)
        showsSidebar = sidebarOverride.resolve(automatic: room >= 1180)
        showsInspector = inspectorOverride.resolve(automatic: room >= (showsSidebar ? 1500 : 1240))
    }

    var showsTools: Bool {
        room >= (showsSidebar ? 1280 : 1020)
    }

    var showsCount: Bool {
        room >= 1000
    }

    /// The snippet list is `flex: 0 1 340×scale` with a 250×scale minimum; the editor keeps 380×scale.
    func listWidth(theme: JanusTheme, available: CGFloat) -> CGFloat {
        let preferred = theme.s(340)
        let minimum = theme.s(250)
        let editorMinimum = theme.s(380)
        return max(minimum, min(preferred, available - editorMinimum - 10))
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
        .snippetTest,
        .importEspanso,
        .libraryHealth,
        .quickInsert,
        .selectionTransform,
        .aiDrafting,
        .expansionControls,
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

private struct InspectorPane: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)

        Group {
            if let snippet = store.selectedSnippet {
                InspectorView(snippet: snippet)
                    .padding(1)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 26 * theme.scale, weight: .medium))
                        .foregroundStyle(theme.faint)
                    Text("No snippet selected")
                        .janusFont(theme, .m, .semibold)
                    Text("Select a snippet to edit triggers, tags, and trust.")
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.muted)
                        .multilineTextAlignment(.center)
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .janusGlass(theme, cornerRadius: 18)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

// MARK: - Toolbar

private struct MainToolbar: View {
    @EnvironmentObject private var store: JanusStore
    var theme: JanusTheme
    var layout: WorkspaceLayout
    @Binding var viewMode: SnippetViewMode
    @Binding var isTextSizeOpen: Bool
    var showSidebar: () -> Void
    var toggleInspector: () -> Void
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            if !layout.showsSidebar {
                Color.clear
                    .frame(width: 12 * 3 + 8 * 2 + 12, height: 12)
                    .accessibilityHidden(true)

                Button(action: showSidebar) {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(theme.text)
                        .frame(width: 36, height: 36)
                        .background {
                            ZStack {
                                Circle().fill(theme.glass)
                                Circle().strokeBorder(theme.glassBorder, lineWidth: 1)
                            }
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Show sidebar")
                .accessibilityLabel("Show sidebar")
            }

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(scopeTitle)
                    .janusFont(theme, .xl, .bold)
                    .janusTracking(-0.015, size: theme.size(.xl))
                    .lineLimit(1)
                    .fixedSize()
                if layout.showsCount {
                    Text(countLabel)
                        .janusFont(theme, .s)
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 8)
            .layoutPriority(3)

            Spacer(minLength: 0)

            CapsuleSegmented(
                options: [
                    SegmentOption(value: SnippetViewMode.list, label: "List"),
                    SegmentOption(value: SnippetViewMode.cards, label: "Cards")
                ],
                selection: $viewMode,
                theme: theme,
                glassTrack: true,
                accessibilityLabel: "View mode"
            )
            .layoutPriority(2)

            searchField
                .onboardingAnchor(.search)

            if layout.showsTools {
                GlassCapsuleGroup(theme: theme) {
                    GlassGlyphButton(glyph: .capture, help: "Save Selection as Snippet  ⌥⇧C", theme: theme) {
                        store.showCapture()
                    }
                    GlassGlyphButton(glyph: .rewrite, help: "Rewrite Selection  ⌥⇧R", theme: theme) {
                        store.showRewrite()
                    }
                    GlassIconButton(systemImage: "text.magnifyingglass", help: "Quick Insert  ⌥Space", theme: theme) {
                        store.showQuickInsert()
                    }
                    .onboardingAnchor(.quickInsert)
                    GlassIconButton(systemImage: "wand.and.stars", help: "Transform Selection  ⌥T", theme: theme) {
                        store.showSelectionTransform()
                    }
                    .onboardingAnchor(.selectionTransform)
                    GlassIconButton(systemImage: "sparkles", help: "AI Drafting  ⌥A", theme: theme) {
                        store.showAIDrafting()
                    }
                    .onboardingAnchor(.aiDrafting)
                    GlassIconButton(systemImage: "waveform.path.ecg", help: "Expansion Diagnostics", theme: theme) {
                        store.showDiagnostics()
                    }
                    .onboardingAnchor(.expansionControls)
                    GlassIconButton(systemImage: "square.and.arrow.down", help: "Import Espanso", theme: theme) {
                        ImportSheetRouter.shared.isHostedInSettings = false
                        store.showImportSheet()
                    }
                    .onboardingAnchor(.importEspanso)
                }
                .layoutPriority(2)
            }

            Button {
                isTextSizeOpen.toggle()
            } label: {
                HStack(alignment: .lastTextBaseline, spacing: 3) {
                    Text("A").font(.system(size: 13, weight: .bold))
                    Text("A").font(.system(size: 18, weight: .bold))
                }
                .foregroundStyle(theme.text)
                .padding(.horizontal, 15)
                .frame(height: theme.s(38))
                .background {
                    ZStack {
                        Capsule(style: .continuous).fill(isTextSizeOpen ? theme.tint : theme.glass)
                        InnerTopHighlight(cornerRadius: 999, color: theme.hi)
                        Capsule(style: .continuous).strokeBorder(theme.glassBorder, lineWidth: 1)
                    }
                }
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .anchorPreference(key: TextSizeAnchorKey.self, value: .bounds) { $0 }
            .help("Text size  ⌘+ / ⌘−")
            .accessibilityLabel("Text size")
            .layoutPriority(2)

            Button {
                store.createSnippet()
                viewMode = .list
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .bold))
                    Text("New")
                }
                .frame(height: theme.s(38))
            }
            .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .m, weight: .emphasized, horizontalPadding: 18, verticalPadding: 0, glow: true))
            .onboardingAnchor(.newSnippet)
            .accessibilityLabel("Create new snippet")
            .layoutPriority(2)

            Button(action: toggleInspector) {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(layout.showsInspector ? theme.accent : theme.text)
                    .frame(width: theme.s(38), height: theme.s(38))
                    .background {
                        ZStack {
                            Circle().fill(layout.showsInspector ? theme.tint : theme.glass)
                            Circle().strokeBorder(theme.glassBorder, lineWidth: 1)
                        }
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Toggle inspector")
            .accessibilityLabel("Toggle inspector")
            .layoutPriority(2)
        }
        .padding(.top, 4)
        .padding(.horizontal, 4)
        .padding(.bottom, 12)
        .background {
            // ⌘F focuses search. Kept out of the row so it adds no spacing.
            Button("") {
                isSearchFocused = true
            }
            .keyboardShortcut("f", modifiers: [.command])
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(theme.muted)
            TextField(
                "",
                text: $store.searchText,
                prompt: Text("Search snippets, triggers, tags").foregroundStyle(theme.faint)
            )
            .textFieldStyle(.plain)
            .janusFont(theme, .m)
            .focused($isSearchFocused)
            .accessibilityLabel("Search snippets, triggers, tags, folders, channels, and packages")
            Text("⌘F")
                .janusFont(theme, .xs)
                .foregroundStyle(theme.faint)
                .fixedSize()
        }
        .padding(.horizontal, 15)
        .frame(minWidth: theme.s(140), idealWidth: theme.s(290), maxWidth: theme.s(290))
        .frame(height: theme.s(38))
        .background {
            ZStack {
                Capsule(style: .continuous).fill(theme.glass)
                InnerTopHighlight(cornerRadius: 999, color: theme.hi)
                Capsule(style: .continuous).strokeBorder(theme.glassBorder, lineWidth: 1)
            }
        }
        .layoutPriority(1)
    }

    private var scopeTitle: String {
        if let collection = store.selectedSmartCollection {
            return collection.name
        }
        if let packageID = store.selectedPackageID,
           let package = store.library.manifest.packages.first(where: { $0.id == packageID }) {
            return package.title
        }
        if let tag = store.selectedTag {
            return tag.name
        }
        if let channel = store.selectedChannel {
            return channel.name
        }
        if let folderID = store.selectedFolderID,
           let folder = store.library.manifest.folders.first(where: { $0.id == folderID }) {
            return folder.name
        }
        return "All Snippets"
    }

    private var countLabel: String {
        let count = store.visibleSnippets.count
        let base = count == 1 ? "1 snippet" : "\(count) snippets"
        guard store.selectedSnippetCount > 1 else { return base }
        return "\(base) · \(store.selectedSnippetCount) selected"
    }
}

struct TextSizeAnchorKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// The toolbar Aa popover: four text size tiles and the keyboard hints.
private struct TextSizePopover: View {
    @EnvironmentObject private var store: JanusStore
    var theme: JanusTheme
    var select: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Text size")
                .janusFont(theme, .m, .bold)
            Text("Scales every label, list, and editor in Janus. Great on large or high-resolution displays.")
                .janusFont(theme, .xs, lineHeight: 1.45)
                .foregroundStyle(theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)

            HStack(alignment: .bottom, spacing: 6) {
                ForEach(UITextScale.allowedValues, id: \.self) { value in
                    let isOn = abs(value - Double(theme.scale)) < 0.01
                    Button {
                        select(value)
                    } label: {
                        VStack(spacing: 6) {
                            Text("Aa")
                                .font(.system(size: (14 * value * 1.15).rounded(), weight: .bold))
                            Text(UITextScale.label(for: value))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(isOn ? theme.accent : theme.muted)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .padding(.top, 10)
                        .padding(.bottom, 8)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity)
                        .janusSurface(isOn ? theme.tint : .clear, cornerRadius: 12, border: isOn ? theme.tintLine : theme.line)
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(HoverFillButtonStyle(theme: theme, cornerRadius: 12))
                    .accessibilityLabel(UITextScale.label(for: value))
                    .accessibilityAddTraits(isOn ? [.isSelected] : [])
                }
            }
            .padding(.top, 14)

            HStack {
                Text("⌘−  smaller")
                Spacer(minLength: 4)
                Text("⌘0  reset")
                Spacer(minLength: 4)
                Text("⌘+  larger")
            }
            .font(.system(size: 12))
            .foregroundStyle(theme.faint)
            .lineLimit(1)
            .padding(.top, 12)
        }
        .foregroundStyle(theme.text)
        .padding(16)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(theme.sheet)
                RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(theme.glassBorder, lineWidth: 1)
            }
            .janusShadow(theme.shadow, y: 24, blur: 60)
        }
    }
}

/// Adds the design's `hover` fill to plain buttons without changing their layout.
struct HoverFillButtonStyle: ButtonStyle {
    var theme: JanusTheme
    var cornerRadius: CGFloat
    var isEnabledHover = true

    func makeBody(configuration: Configuration) -> some View {
        HoverFillBody(configuration: configuration, theme: theme, cornerRadius: cornerRadius, isEnabledHover: isEnabledHover)
    }
}

private struct HoverFillBody: View {
    var configuration: ButtonStyleConfiguration
    var theme: JanusTheme
    var cornerRadius: CGFloat
    var isEnabledHover: Bool
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .background {
                if isHovered && isEnabledHover {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(theme.hover)
                }
            }
            .opacity(configuration.isPressed ? 0.85 : 1)
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}
