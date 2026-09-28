import Foundation

public struct MainPaneWidths: Equatable, Sendable {
    public var library: Double
    public var snippetList: Double
    public var editor: Double
    public var inspector: Double

    public init(library: Double, snippetList: Double, editor: Double, inspector: Double) {
        self.library = library
        self.snippetList = snippetList
        self.editor = editor
        self.inspector = inspector
    }
}

public enum MainPaneLayout {
    public static let dividerWidth = 8.0
    public static let minimumLibraryWidth = 160.0
    public static let maximumLibraryWidth = 360.0
    public static let minimumSnippetListWidth = 220.0
    public static let maximumSnippetListWidth = 440.0
    public static let minimumEditorWidth = 320.0
    public static let minimumInspectorWidth = 240.0
    public static let maximumInspectorWidth = 440.0

    public static func clampLibraryWidth(_ width: Double) -> Double {
        width.clamped(to: minimumLibraryWidth ... maximumLibraryWidth)
    }

    public static func clampSnippetListWidth(_ width: Double) -> Double {
        width.clamped(to: minimumSnippetListWidth ... maximumSnippetListWidth)
    }

    public static func clampInspectorWidth(_ width: Double) -> Double {
        width.clamped(to: minimumInspectorWidth ... maximumInspectorWidth)
    }

    public static func resolve(
        totalWidth: Double,
        preferredLibraryWidth: Double,
        preferredSnippetListWidth: Double,
        preferredInspectorWidth: Double,
        libraryVisible: Bool,
        inspectorVisible: Bool
    ) -> MainPaneWidths {
        var library = libraryVisible ? clampLibraryWidth(preferredLibraryWidth) : 0
        var snippetList = clampSnippetListWidth(preferredSnippetListWidth)
        var inspector = inspectorVisible ? clampInspectorWidth(preferredInspectorWidth) : 0
        let dividerCount = 1 + (libraryVisible ? 1 : 0) + (inspectorVisible ? 1 : 0)
        let dividers = Double(dividerCount) * dividerWidth
        let sideWidthBudget = max(0, totalWidth - minimumEditorWidth - dividers)
        var excess = max(0, library + snippetList + inspector - sideWidthBudget)

        // Preserve the primary editing surface as the window narrows. Auxiliary panes
        // give up space first, followed by the list only when its peers reach minimums.
        shrink(&inspector, minimum: inspectorVisible ? minimumInspectorWidth : 0, excess: &excess)
        shrink(&library, minimum: libraryVisible ? minimumLibraryWidth : 0, excess: &excess)
        shrink(&snippetList, minimum: minimumSnippetListWidth, excess: &excess)

        // The app's minimum window size normally prevents this path. Keeping it here
        // makes the calculation safe during live resize and state restoration.
        if excess > 0 {
            shrink(&inspector, minimum: 0, excess: &excess)
            shrink(&library, minimum: 0, excess: &excess)
            shrink(&snippetList, minimum: 0, excess: &excess)
        }

        let editor = max(0, totalWidth - dividers - library - snippetList - inspector)
        return MainPaneWidths(
            library: library,
            snippetList: snippetList,
            editor: editor,
            inspector: inspector
        )
    }

    private static func shrink(_ width: inout Double, minimum: Double, excess: inout Double) {
        guard excess > 0 else { return }
        let reduction = min(excess, max(0, width - minimum))
        width -= reduction
        excess -= reduction
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
