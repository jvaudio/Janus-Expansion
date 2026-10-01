import Foundation
import JanusCore

extension JanusStore {
    /// Quick Insert ⌥↩: inserts `snippet`, proposing its field values from the current selection.
    /// The snippet goes through the normal Quick Insert path; when its fill-in form opens, Fill
    /// from Selection runs on the selection captured here. Snippets without fields just insert.
    func insertWithValuesFromSelection(_ snippet: Snippet) {
        profiles.attach(to: self)
        var selection = quickInsertContext.selectedText
        if selection?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true,
           case let .text(text) = FormSelectionReader.selectedText(in: quickInsertContext.focusedApplication) {
            selection = text
        }
        profiles.pendingSelectionFill = PendingSelectionFill(snippetID: snippet.id, selection: selection, requestedAt: Date())
        insertQuickSnippet(snippet)
    }

    /// The Fill from Selection request for `snippetID`'s form, if one was made in the last 15 s.
    /// Consumed on read.
    func takePendingSelectionFill(for snippetID: UUID, now: Date = Date()) -> PendingSelectionFill? {
        guard let pending = profiles.pendingSelectionFill else { return nil }
        profiles.pendingSelectionFill = nil
        guard pending.snippetID == snippetID, now.timeIntervalSince(pending.requestedAt) < 15 else { return nil }
        return pending
    }
}
