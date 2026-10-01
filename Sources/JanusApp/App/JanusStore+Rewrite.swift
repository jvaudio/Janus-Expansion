import AppKit
import JanusCore

extension JanusStore {
    /// Rewrite Selection (⌥⇧R): captures the current selection, then opens Rewrite.
    func showRewrite() {
        expansionService.captureSelectedText { [weak self] text, application, _ in
            guard let self else { return }
            var value = text ?? ""
            while value.last?.isNewline == true {
                value.removeLast()
            }
            self.rewriteRequest = RewriteRequest(text: value, application: application)
            self.isRewritePresented = true
            // Rewrite is a sheet in the main window, which may be closed or minimized.
            MainWindow.show()
        }
    }

    /// Replaces the selection Rewrite was opened with by the reviewed result.
    func replaceRewriteSelection(with text: String) {
        let application = rewriteRequest?.application
        isRewritePresented = false
        expansionService.replaceSelection(with: text, focusedApplication: application)
    }

    /// Hands a reviewed result to Capture, which saves nothing until the user chooses Save.
    func saveRewriteResultAsSnippet(_ text: String) {
        let application = rewriteRequest?.application
        isRewritePresented = false
        showCapture(text: text, application: application)
    }

    // MARK: Writing commands

    func addWritingCommand(name: String, kind: WritingCommandKind) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        library.manifest.settings.writingCommands.append(WritingCommand(name: trimmed, kind: kind))
    }

    func deleteWritingCommand(_ commandID: UUID) {
        library.manifest.settings.writingCommands.removeAll { $0.id == commandID }
    }

    // MARK: Style profiles

    /// Adds or replaces a style profile.
    func saveStyleProfile(_ profile: StyleProfile) {
        if let index = library.manifest.settings.styleProfiles.firstIndex(where: { $0.id == profile.id }) {
            library.manifest.settings.styleProfiles[index] = profile
        } else {
            library.manifest.settings.styleProfiles.insert(profile, at: 0)
        }
    }

    func deleteStyleProfile(_ profileID: UUID) {
        library.manifest.settings.styleProfiles.removeAll { $0.id == profileID }
        for index in library.manifest.settings.writingCommands.indices where library.manifest.settings.writingCommands[index].styleProfileID == profileID {
            library.manifest.settings.writingCommands[index].styleProfileID = nil
        }
    }

    func setStyleProfileEnabled(_ profileID: UUID, isEnabled: Bool) {
        guard let index = library.manifest.settings.styleProfiles.firstIndex(where: { $0.id == profileID }) else { return }
        library.manifest.settings.styleProfiles[index].isEnabled = isEnabled
    }
}
