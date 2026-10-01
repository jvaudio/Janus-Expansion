import Foundation
import JanusCore

extension JanusStore {
    /// Opens the Template Builder for `snippetID`, or for the selected snippet.
    func showTemplateBuilder(for snippetID: UUID? = nil) {
        templateBuilderSnippetID = snippetID ?? selectedSnippetID
        isTemplateBuilderPresented = true
    }

    /// The snippet the Template Builder edits, if it still exists.
    var templateBuilderSnippet: Snippet? {
        guard let templateBuilderSnippetID else { return nil }
        return library.snippets.first { $0.id == templateBuilderSnippetID }
    }

    /// Names a snippet's regex triggers capture, which bare `{{name}}` tokens may use.
    func captureReferences(for snippet: Snippet?) -> Set<String> {
        Set(snippet?.triggers.flatMap { $0.captures.map(\.name) } ?? [])
    }

    /// Profile variable keys, for "From profile" defaults.
    var profileVariableKeys: [String] {
        var keys: [String] = []
        for key in profiles.profiles.flatMap(\.variables).map(\.key) where !key.isEmpty && !keys.contains(key) {
            keys.append(key)
        }
        return keys
    }

    /// Why the Template Builder can't save over `snippet`, if it can't.
    func templateBuilderSaveBlocker(for snippet: Snippet?) -> String? {
        guard let snippet else { return nil }
        if snippet.action != nil || snippet.insertionMode == .action {
            return "Action snippets can’t be edited in the Template Builder."
        }
        return nil
    }

    /// Writes the builder's template. Only the snippet's text changes: never its trust,
    /// actions, scope, or insertion mode. Without a snippet, a new one is created.
    @discardableResult
    func saveTemplate(markdown: String, snippetID: UUID?) -> UUID? {
        if let snippetID, let index = library.snippets.firstIndex(where: { $0.id == snippetID }) {
            guard templateBuilderSaveBlocker(for: library.snippets[index]) == nil else { return nil }
            if library.snippets[index].markdown != markdown {
                library.snippets[index].markdown = markdown
                library.snippets[index].updatedAt = Date()
                expansionService.reconfigure()
            }
            return snippetID
        }

        let title = "Untitled Template"
        let trigger = CaptureDetectionService.suggestedTrigger(
            forTitle: title,
            prefix: library.manifest.settings.defaultPrefix,
            existingTriggers: effectiveTriggers
        )
        let snippet = Snippet(
            title: title,
            folderID: selectedFolderID,
            triggers: snippetTriggers(from: trigger),
            markdown: markdown
        )
        library.snippets.insert(snippet, at: 0)
        revealSnippet(snippet.id)
        expansionService.reconfigure()
        return snippet.id
    }
}
