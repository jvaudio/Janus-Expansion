import JanusCore
import SwiftUI

struct SnippetTestHarnessView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.dismiss) private var dismiss
    @State private var clipboardText = ""
    @State private var selectedText = ""
    @State private var appName = "Preview App"
    @State private var bundleID = "com.example.preview"
    @State private var date = Date()
    @State private var mockedFieldsText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Snippet Test Harness", systemImage: "play.circle")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Close") {
                    dismiss()
                }
            }

            if let snippet = store.selectedSnippet {
                HStack(alignment: .top, spacing: 16) {
                    Form {
                        Section("Context") {
                            TextField("App name", text: $appName)
                            TextField("Bundle ID", text: $bundleID)
                            DatePicker("Date", selection: $date, displayedComponents: [.date])
                        }

                        Section("Mock Data") {
                            TextField("Clipboard", text: $clipboardText, axis: .vertical)
                            TextField("Selection", text: $selectedText, axis: .vertical)
                            TextField("Fields", text: $mockedFieldsText, axis: .vertical)
                        }
                    }
                    .formStyle(.grouped)
                    .frame(width: 280)

                    SnippetRenderedPreview(snippet: snippet, context: context, library: store.library)
                }
            } else {
                ContentUnavailableView("No Snippet", systemImage: "doc.text", description: Text("Select a snippet to test it."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(20)
        .frame(width: 820, height: 560)
    }

    private var context: ExpansionContext {
        ExpansionContext(
            focusedApplication: FocusedApplication(bundleIdentifier: emptyToNil(bundleID), processName: appName),
            clipboardText: emptyToNil(clipboardText),
            selectedText: emptyToNil(selectedText),
            currentDate: date,
            mockedValues: mockedValues
        )
    }

    private var mockedValues: [String: String] {
        mockedFieldsText
            .split(separator: "\n")
            .reduce(into: [String: String]()) { values, line in
                let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { return }
                values[parts[0].trimmingCharacters(in: .whitespacesAndNewlines)] = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            }
    }

    private func emptyToNil(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

private struct SnippetRenderedPreview: View {
    var snippet: Snippet
    var context: ExpansionContext
    var library: JanusLibrary

    var body: some View {
        let parsed = TemplateParser.parse(snippet.markdown)
        let rendered = ExpansionRenderer.render(
            snippet: snippet,
            context: context,
            library: library,
            defaultPrefix: library.manifest.settings.defaultPrefix
        )
        let appScopeEvaluation = AppScopeEvaluationService.evaluate(
            snippet: snippet,
            focusedApplication: context.focusedApplication
        )

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(snippet.title)
                        .font(.headline)
                    Text("\(parsed.tokens.count) tokens")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(snippet.insertionMode.rawValue)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Label(appScopeEvaluation.message, systemImage: appScopeEvaluation.isAllowed ? "scope" : "nosign")
                .font(.caption)
                .foregroundStyle(appScopeEvaluation.isAllowed ? .blue : .orange)

            GroupBox("Rendered Output") {
                ScrollView {
                    Text(rendered.text.isEmpty ? " " : rendered.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(8)
                }
                .frame(minHeight: 160)
            }

            if let cursorOffset = rendered.cursorOffset {
                Label("Cursor offset: \(cursorOffset)", systemImage: "cursorarrow")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !rendered.requiredFormIDs.isEmpty {
                IssueList(title: "Required Fields", values: rendered.requiredFormIDs)
            }

            if !rendered.warnings.isEmpty {
                IssueList(title: "Warnings", values: rendered.warnings)
            }

            GroupBox("Tokens") {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(parsed.tokens.enumerated()), id: \.offset) { _, token in
                            Text(tokenLabel(token))
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(8)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func tokenLabel(_ token: SnippetToken) -> String {
        switch token {
        case let .text(value):
            return "text(\(value.prefix(24)))"
        case .cursor:
            return "cursor"
        case let .variable(name):
            return "variable(\(name))"
        case let .formField(field):
            return "field(\(field.id))"
        case let .optionalSection(section):
            return "optional(\(section.id))"
        case let .date(definition):
            return "date(\(definition.format))"
        case .clipboard:
            return "clipboard"
        case .selection:
            return "selection"
        case let .nestedSnippet(reference):
            return "snippet(\(reference.trigger ?? reference.snippetID?.uuidString ?? "unknown"))"
        case let .randomChoice(choices):
            return "random(\(choices.joined(separator: "|")))"
        case let .counter(name):
            return "counter(\(name))"
        }
    }
}

private struct IssueList: View {
    var title: String
    var values: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
            ForEach(values, id: \.self) { value in
                Label(value, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }
}
