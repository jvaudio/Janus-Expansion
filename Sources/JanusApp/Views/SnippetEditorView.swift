import JanusCore
import SwiftUI

struct SnippetEditorView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)

        if let snippet = store.selectedSnippet {
            editor(for: snippet, theme: theme)
                .background(theme.background)
        } else {
            ContentUnavailableView("No Snippet Selected", systemImage: "text.cursor", description: Text("Create or select a snippet to edit its Markdown, triggers, tags, and trust settings."))
                .background(theme.background)
        }
    }

    private func editor(for snippet: Snippet, theme: JanusTheme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Snippet title", text: Binding(
                    get: { snippet.title },
                    set: { value in store.updateSelectedSnippet { $0.title = value } }
                ))
                .font(.title2.weight(.semibold))
                .textFieldStyle(.plain)

                HStack(spacing: 14) {
                    Text("MODE")
                        .font(.caption2.weight(.semibold))
                        .tracking(1.2)
                        .foregroundStyle(theme.mutedText)
                    Picker("Mode", selection: Binding(
                        get: { snippet.insertionMode },
                        set: { value in store.updateSelectedSnippet { $0.insertionMode = value } }
                    )) {
                        ForEach(InsertionMode.allCases, id: \.self) { mode in
                            Text(label(for: mode)).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .tint(theme.accent)
                    .frame(maxWidth: 420)
                    .accessibilityLabel("Snippet insertion mode")
                }
                .onboardingAnchor(.insertionMode)
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 22)
            .background(theme.background)

            Rectangle().fill(theme.border).frame(height: 1)

            Group {
                if snippet.insertionMode == .markdown || snippet.insertionMode == .richText {
                    WYSIWYGMarkdownEditor(
                        markdown: Binding(
                            get: { snippet.markdown },
                            set: { value in store.updateSelectedSnippet { $0.markdown = value } }
                        ),
                        mode: snippet.insertionMode
                    )
                    .accessibilityLabel("WYSIWYG snippet editor")
                } else {
                    TextEditor(text: Binding(
                    get: { snippet.markdown },
                    set: { value in store.updateSelectedSnippet { $0.markdown = value } }
                    ))
                    .font(.system(.body, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(24)
                    .accessibilityLabel("Snippet text editor")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onboardingAnchor(.wysiwygEditor)
        }
        .accessibilityLabel("Snippet editor")
    }

    private func label(for mode: InsertionMode) -> String {
        switch mode {
        case .plainText: "Plain"
        case .markdown: "Markdown"
        case .richText: "Rich"
        case .action: "Action"
        }
    }
}
