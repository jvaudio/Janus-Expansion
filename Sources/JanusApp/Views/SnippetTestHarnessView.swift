import JanusCore
import SwiftUI

struct SnippetTestHarnessView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.dismiss) private var dismiss
    @State private var clipboardText = ""
    @State private var selectedText = ""
    @State private var appName = "Preview App"
    @State private var bundleID = "com.example.preview"
    @State private var windowTitle = ""
    @State private var date = Date()
    @State private var mockedFieldsText = ""
    @State private var triggerInput = ""
    @State private var pasteMode: PasteMode = .plainText
    @State private var previewTrust: TrustState = .trusted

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
                            TextField("Window title", text: $windowTitle)
                            DatePicker("Date", selection: $date, displayedComponents: [.date])
                        }

                        Section("Expansion") {
                            TextField("Typed trigger buffer", text: $triggerInput)
                            Picker("Paste mode", selection: $pasteMode) {
                                ForEach(PasteMode.allCases, id: \.self) { mode in
                                    Text(pasteModeLabel(mode)).tag(mode)
                                }
                            }
                            Picker("Trust", selection: $previewTrust) {
                                ForEach(TrustState.allCases, id: \.self) { trust in
                                    Text(trustLabel(trust)).tag(trust)
                                }
                            }
                        }

                        Section("Mock Data") {
                            TextField("Clipboard", text: $clipboardText, axis: .vertical)
                            TextField("Selection", text: $selectedText, axis: .vertical)
                            TextField("Fields", text: $mockedFieldsText, axis: .vertical)
                        }
                    }
                    .formStyle(.grouped)
                    .frame(width: 280)

                    SnippetRenderedPreview(
                        snippet: snippet,
                        context: context,
                        library: store.library,
                        triggerInput: triggerInput
                    )
                }
            } else {
                ContentUnavailableView("No Snippet", systemImage: "doc.text", description: Text("Select a snippet to test it."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(20)
        .frame(width: 900, height: 600)
        .onboardingAnchor(.snippetTest)
        .accessibilityLabel("Snippet Test Harness sheet")
        .onAppear {
            if let snippet = store.selectedSnippet {
                previewTrust = snippet.trust
                pasteMode = snippet.insertionMode == .richText ? .richText : .plainText
            }
        }
    }

    private var context: ExpansionContext {
        ExpansionContext(
            focusedApplication: FocusedApplication(
                bundleIdentifier: emptyToNil(bundleID),
                processName: appName,
                windowTitle: emptyToNil(windowTitle)
            ),
            clipboardText: emptyToNil(clipboardText),
            selectedText: emptyToNil(selectedText),
            currentDate: date,
            pasteMode: pasteMode,
            mockedValues: mockedValues,
            trustState: previewTrust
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

    private func pasteModeLabel(_ mode: PasteMode) -> String {
        switch mode {
        case .plainText:
            return "Plain Text"
        case .markdown:
            return "Markdown"
        case .richText:
            return "Rich Text"
        case .html:
            return "HTML"
        case .rtf:
            return "RTF"
        }
    }

    private func trustLabel(_ trust: TrustState) -> String {
        switch trust {
        case .trusted:
            return "Trusted"
        case .untrusted:
            return "Untrusted"
        case .packageReviewRequired:
            return "Review Required"
        case .disabled:
            return "Disabled"
        }
    }
}

private struct SnippetRenderedPreview: View {
    var snippet: Snippet
    var context: ExpansionContext
    var library: JanusLibrary
    var triggerInput: String

    var body: some View {
        let parsed = TemplateParser.parse(snippet.markdown)
        let report = SnippetPreviewService.preview(
            snippet: snippet,
            context: context,
            library: library,
            defaultPrefix: library.manifest.settings.defaultPrefix,
            triggerInput: triggerInput
        )
        let rendered = report.rendered
        let appScopeEvaluation = report.appScopeEvaluation
        let statusMessages = report.messages.filter { $0 != "Preview is ready for insertion." }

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
                Text(statusLabel(report.status))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(statusColor(report.status))
            }

            Label("Trust: \(trustLabel(report.effectiveTrust))", systemImage: report.effectiveTrust == .trusted ? "checkmark.shield" : "exclamationmark.shield")
                .font(.caption)
                .foregroundStyle(report.effectiveTrust == .trusted ? .green : .orange)

            Label(appScopeEvaluation.message, systemImage: appScopeEvaluation.isAllowed ? "scope" : "nosign")
                .font(.caption)
                .foregroundStyle(appScopeEvaluation.isAllowed ? .blue : .orange)

            GroupBox("Trigger") {
                VStack(alignment: .leading, spacing: 6) {
                    Text(report.effectiveTriggers.joined(separator: ", "))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    if !triggerInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Label(
                            report.matchedTrigger.map { "Matched \($0)" } ?? "No trigger match",
                            systemImage: report.triggerMatches ? "checkmark.circle" : "xmark.circle"
                        )
                        .font(.caption)
                        .foregroundStyle(report.triggerMatches ? .green : .orange)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
            }

            GroupBox("Rendered Output") {
                ScrollView {
                    Text(rendered.text.isEmpty ? " " : rendered.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(8)
                }
                .frame(minHeight: 160)
            }

            if let html = rendered.html, !html.isEmpty {
                GroupBox("HTML") {
                    ScrollView {
                        Text(html)
                            .font(.caption.monospaced())
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(8)
                    }
                    .frame(maxHeight: 90)
                }
            }

            if let cursorOffset = rendered.cursorOffset {
                Label("Cursor offset: \(cursorOffset)", systemImage: "cursorarrow")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !rendered.requiredFormIDs.isEmpty {
                IssueList(title: "Required Fields", values: rendered.requiredFormIDs)
            }

            if let actionReview = report.actionReview {
                IssueList(
                    title: "Action Review",
                    values: actionReviewLabels(actionReview)
                )
            }

            if !statusMessages.isEmpty {
                IssueList(title: "Preview Status", values: statusMessages)
            }

            if !rendered.warnings.isEmpty {
                IssueList(title: "Warnings", values: rendered.warnings)
            }
            if !rendered.validationErrors.isEmpty {
                IssueList(title: "Validation", values: rendered.validationErrors)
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

    private func actionReviewLabels(_ review: ActionReviewSummary) -> [String] {
        let capabilities = review.requestedCapabilities.map(\.rawValue).sorted().joined(separator: ", ")
        if capabilities.isEmpty {
            return [review.validation.message]
        }
        return ["Capabilities: \(capabilities)", review.validation.message]
    }

    private func statusLabel(_ status: SnippetPreviewStatus) -> String {
        switch status {
        case .ready:
            return "Ready"
        case .triggerMismatch:
            return "Trigger Miss"
        case .trustDenied:
            return "Trust Required"
        case .appScopeDenied:
            return "Scope Blocked"
        case .actionDenied:
            return "Action Review"
        case .requiresFormValues:
            return "Fields Required"
        case .validationFailed:
            return "Validation Failed"
        }
    }

    private func statusColor(_ status: SnippetPreviewStatus) -> Color {
        switch status {
        case .ready:
            return .green
        case .triggerMismatch, .requiresFormValues:
            return .orange
        case .trustDenied, .appScopeDenied, .actionDenied, .validationFailed:
            return .red
        }
    }

    private func trustLabel(_ trust: TrustState) -> String {
        switch trust {
        case .trusted:
            return "Trusted"
        case .untrusted:
            return "Untrusted"
        case .packageReviewRequired:
            return "Review Required"
        case .disabled:
            return "Disabled"
        }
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
        case let .image(id):
            return "image(\(id.uuidString))"
        case let .formula(expression):
            return "formula(\(expression))"
        case let .conditional(expression, _, _):
            return "if(\(expression))"
        case let .repeatSection(expression, variable, _):
            return "repeat(\(expression) as \(variable))"
        case let .validation(expression, _):
            return "validate(\(expression))"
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
