import AppKit
import JanusCore

extension JanusStore {
    /// Save Selection as Snippet (⌥⇧C): captures the current selection, then opens Capture.
    /// When nothing is selected, Capture offers the clipboard explicitly; it is never read here.
    func showCapture() {
        expansionService.captureSelectedText { [weak self] text, application, _ in
            guard let self else { return }
            self.presentCapture(text: text ?? "", application: application, usedClipboard: false)
        }
    }

    /// Opens Capture with text that came from elsewhere, such as a Rewrite result or Shortcuts.
    func showCapture(text: String, application: FocusedApplication?) {
        presentCapture(text: text, application: application, usedClipboard: false)
    }

    /// The explicit **Use Clipboard** fallback when nothing was selected.
    func useClipboardForCapture() {
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        captureRequest = CaptureRequest(
            text: Self.normalizedCaptureText(text),
            application: captureRequest?.application,
            usedClipboard: true
        )
    }

    /// Whether the clipboard holds text, so the fallback can say so before it is used.
    var clipboardHasText: Bool {
        NSPasteboard.general.availableType(from: [.string]) != nil
    }

    /// Every effective trigger in the library, for keeping proposed triggers unique.
    var effectiveTriggers: Set<String> {
        let prefix = library.manifest.settings.defaultPrefix
        return Set(library.snippets.flatMap { snippet in
            snippet.triggers.map { CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: prefix) }
        })
    }

    /// Saves a captured snippet, selects it, and returns its id. Nothing is stored before this.
    @discardableResult
    func saveCapturedSnippet(title: String, trigger: String, folderID: UUID?, markdown: String) -> UUID {
        let snippet = Snippet(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Snippet" : title.trimmingCharacters(in: .whitespacesAndNewlines),
            folderID: library.manifest.folders.contains { $0.id == folderID } ? folderID : nil,
            triggers: snippetTriggers(from: trigger),
            markdown: markdown,
            insertionMode: .plainText
        )
        library.snippets.insert(snippet, at: 0)
        revealSnippet(snippet.id)
        expansionService.reconfigure()
        return snippet.id
    }

    /// A typed trigger as a model trigger: the default prefix becomes `usesDefaultPrefix`.
    func snippetTriggers(from typed: String) -> [SnippetTrigger] {
        let value = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return [] }
        let prefix = library.manifest.settings.defaultPrefix
        if !prefix.isEmpty, value.hasPrefix(prefix), value.count > prefix.count {
            return [SnippetTrigger(kind: .prefix, value: String(value.dropFirst(prefix.count)), usesDefaultPrefix: true)]
        }
        return [SnippetTrigger(kind: .prefix, value: value, usesDefaultPrefix: false)]
    }

    /// Selects `snippetID`, clearing list filters first if they would hide it.
    func revealSnippet(_ snippetID: UUID) {
        if !visibleSnippets.contains(where: { $0.id == snippetID }) {
            searchText = ""
            selectAllSnippets()
        }
        selectedSnippetID = snippetID
    }

    private func presentCapture(text: String, application: FocusedApplication?, usedClipboard: Bool) {
        captureRequest = CaptureRequest(
            text: Self.normalizedCaptureText(text),
            application: application,
            usedClipboard: usedClipboard
        )
        isCapturePresented = true
        // Capture is a sheet in the main window, which may be closed or minimized.
        MainWindow.show()
    }

    private static func normalizedCaptureText(_ text: String) -> String {
        // Selections often carry a trailing line break; keep everything else exactly.
        var value = text
        while value.last?.isNewline == true {
            value.removeLast()
        }
        return value
    }
}
