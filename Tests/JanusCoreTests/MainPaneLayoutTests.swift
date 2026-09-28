import Testing
@testable import JanusCore

@Suite("Main pane layout")
struct MainPaneLayoutTests {
    @Test("Preferred pane widths are preserved when space permits")
    func preservesPreferredWidths() {
        let widths = MainPaneLayout.resolve(
            totalWidth: 1_400,
            preferredLibraryWidth: 240,
            preferredSnippetListWidth: 300,
            preferredInspectorWidth: 320,
            libraryVisible: true,
            inspectorVisible: true
        )

        #expect(widths.library == 240)
        #expect(widths.snippetList == 300)
        #expect(widths.inspector == 320)
        #expect(widths.editor == 516)
    }

    @Test("Auxiliary panes yield space before the editor")
    func protectsEditorAtMinimumWindowWidth() {
        let widths = MainPaneLayout.resolve(
            totalWidth: 1_040,
            preferredLibraryWidth: 240,
            preferredSnippetListWidth: 300,
            preferredInspectorWidth: 320,
            libraryVisible: true,
            inspectorVisible: true
        )

        #expect(widths.library == MainPaneLayout.minimumLibraryWidth)
        #expect(widths.inspector == MainPaneLayout.minimumInspectorWidth)
        #expect(widths.snippetList == 296)
        #expect(widths.editor == MainPaneLayout.minimumEditorWidth)
    }

    @Test("Collapsed panes return their space to the editor")
    func collapsedPanesReturnSpace() {
        let widths = MainPaneLayout.resolve(
            totalWidth: 1_040,
            preferredLibraryWidth: 240,
            preferredSnippetListWidth: 300,
            preferredInspectorWidth: 320,
            libraryVisible: false,
            inspectorVisible: false
        )

        #expect(widths.library == 0)
        #expect(widths.inspector == 0)
        #expect(widths.snippetList == 300)
        #expect(widths.editor == 732)
    }

    @Test("Restored pane widths are clamped to supported bounds")
    func clampsRestoredWidths() {
        #expect(MainPaneLayout.clampLibraryWidth(20) == MainPaneLayout.minimumLibraryWidth)
        #expect(MainPaneLayout.clampLibraryWidth(900) == MainPaneLayout.maximumLibraryWidth)
        #expect(MainPaneLayout.clampSnippetListWidth(20) == MainPaneLayout.minimumSnippetListWidth)
        #expect(MainPaneLayout.clampSnippetListWidth(900) == MainPaneLayout.maximumSnippetListWidth)
        #expect(MainPaneLayout.clampInspectorWidth(20) == MainPaneLayout.minimumInspectorWidth)
        #expect(MainPaneLayout.clampInspectorWidth(900) == MainPaneLayout.maximumInspectorWidth)
    }
}
