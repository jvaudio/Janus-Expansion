import JanusCore
import SwiftUI

/// Simulate app context and mock data to see exactly what a snippet inserts.
struct SnippetTestHarnessView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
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
    @State private var isDatePickerPresented = false

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)

        VStack(spacing: 0) {
            SheetHeader(
                systemImage: "play.fill",
                title: "Snippet Test Harness",
                subtitle: "Simulate app context and mock data to see exactly what will be inserted.",
                theme: theme
            )

            HuggingScrollView {
                Group {
                    if let snippet = store.selectedSnippet {
                        HStack(alignment: .top, spacing: 16) {
                            VStack(spacing: 12) {
                                HarnessGroup(title: "Context", theme: theme) {
                                    HarnessField(label: "App name", text: $appName, theme: theme)
                                    HarnessField(label: "Bundle ID", text: $bundleID, theme: theme, mono: true)
                                    HarnessField(label: "Window title", text: $windowTitle, theme: theme)
                                    HarnessRow(label: "Date", theme: theme) {
                                        Button {
                                            isDatePickerPresented.toggle()
                                        } label: {
                                            Text(date.formatted(date: .abbreviated, time: .omitted))
                                                .janusFont(theme, .s)
                                                .foregroundStyle(theme.text)
                                        }
                                        .buttonStyle(.plain)
                                        .popover(isPresented: $isDatePickerPresented, arrowEdge: .trailing) {
                                            DatePicker("Date", selection: $date, displayedComponents: [.date])
                                                .datePickerStyle(.graphical)
                                                .labelsHidden()
                                                .padding(12)
                                        }
                                        .accessibilityLabel("Date, \(date.formatted(date: .abbreviated, time: .omitted))")
                                    }
                                }
                                HarnessGroup(title: "Expansion", theme: theme) {
                                    HarnessField(label: "Typed buffer", text: $triggerInput, theme: theme, mono: true)
                                    HarnessRow(label: "Paste mode", theme: theme) {
                                        HarnessMenu(selection: $pasteMode, values: PasteMode.allCases, label: \.displayName, theme: theme)
                                    }
                                    HarnessRow(label: "Trust", theme: theme) {
                                        HarnessMenu(selection: $previewTrust, values: TrustState.allCases, label: \.harnessLabel, theme: theme)
                                    }
                                }
                                HarnessGroup(title: "Mock Data", theme: theme) {
                                    HarnessField(label: "Clipboard", text: $clipboardText, theme: theme)
                                    HarnessField(label: "Selection", text: $selectedText, theme: theme)
                                    HarnessField(label: "Fields", text: $mockedFieldsText, theme: theme, mono: true, axis: .vertical)
                                }
                            }
                            .frame(width: theme.s(290))

                            HarnessReport(
                                snippet: snippet,
                                context: context,
                                library: store.library,
                                triggerInput: triggerInput,
                                theme: theme,
                                onShowCase: { values in
                                    mockedFieldsText = values
                                        .sorted { $0.key < $1.key }
                                        .map { "\($0.key)=\($0.value.replacingOccurrences(of: "\n", with: " "))" }
                                        .joined(separator: "\n")
                                }
                            )
                            .frame(minWidth: 280, maxWidth: .infinity)
                        }
                    } else {
                        Text("Select a snippet to test it.")
                            .janusFont(theme, .m)
                            .foregroundStyle(theme.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 20)
            }
        }
        .onboardingAnchor(.snippetTest)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Snippet Test Harness")
        .onAppear {
            if let snippet = store.selectedSnippet {
                previewTrust = snippet.trust
                pasteMode = snippet.insertionMode == .richText ? .richText : .plainText
                // Regex triggers start from an input that matches, like `:ticket(4821)`.
                if let trigger = snippet.triggers.first, trigger.kind == .regex,
                   let example = RegexTriggerSyntax.example(for: trigger.value, captures: trigger.captures) {
                    triggerInput = example
                } else {
                    triggerInput = SnippetDisplay.primaryTrigger(snippet, defaultPrefix: store.library.manifest.settings.defaultPrefix)
                }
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
}

// MARK: - Left column

private struct HarnessGroup<Content: View>: View {
    var title: String
    var theme: JanusTheme
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(text: title, theme: theme, weight: .emphasized)
                .padding(.bottom, 6)
            content
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Label column: 40% of the group's inner width (290 − 28 padding, scaled).
private func harnessLabelWidth(_ theme: JanusTheme) -> CGFloat {
    0.4 * theme.s(262)
}

private struct HarnessRow<Value: View>: View {
    var label: String
    var theme: JanusTheme
    @ViewBuilder var value: Value

    var body: some View {
        HStack(spacing: 10) {
            Text(label)
                .janusFont(theme, .s)
                .foregroundStyle(theme.muted)
                .lineLimit(1)
                .frame(width: harnessLabelWidth(theme), alignment: .leading)
            Spacer(minLength: 0)
            value
        }
        .padding(.vertical, 7)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }
}

private struct HarnessField: View {
    var label: String
    @Binding var text: String
    var theme: JanusTheme
    var mono = false
    var axis: Axis = .horizontal

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label)
                .janusFont(theme, .s)
                .foregroundStyle(theme.muted)
                .lineLimit(1)
                .frame(width: harnessLabelWidth(theme), alignment: .leading)
            Group {
                if axis == .vertical {
                    TextField("", text: $text, prompt: Text("—").foregroundStyle(theme.faint), axis: .vertical)
                        .lineLimit(1...4)
                } else {
                    TextField("", text: $text, prompt: Text("—").foregroundStyle(theme.faint))
                }
            }
            .textFieldStyle(.plain)
            .janusFont(theme, .s, mono: mono)
            .multilineTextAlignment(.trailing)
            .accessibilityLabel(label)
        }
        .padding(.vertical, 7)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }
}

private struct HarnessMenu<Value: Hashable>: View {
    @Binding var selection: Value
    var values: [Value]
    var label: KeyPath<Value, String>
    var theme: JanusTheme

    var body: some View {
        Menu {
            ForEach(values, id: \.self) { value in
                Button(value[keyPath: label]) {
                    selection = value
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(selection[keyPath: label])
                    .janusFont(theme, .s)
                    .foregroundStyle(theme.text)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(theme.faint)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

// MARK: - Right column

private struct HarnessReport: View {
    var snippet: Snippet
    var context: ExpansionContext
    var library: JanusLibrary
    var triggerInput: String
    var theme: JanusTheme
    var onShowCase: ([String: String]) -> Void = { _ in }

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
        let statusMessages = report.messages.filter { $0 != "Preview is ready for insertion." }

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(snippet.title)
                        .janusFont(theme, .l, .bold)
                        .lineLimit(1)
                    Text("\(parsed.tokens.count) \(parsed.tokens.count == 1 ? "token" : "tokens")")
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.faint)
                }
                Spacer(minLength: 8)
                StatusCapsule(
                    label: statusLabel(report.status),
                    color: statusColor(report.status),
                    theme: theme,
                    fillOpacity: 0.14,
                    textStyle: .s,
                    weight: .bold,
                    horizontalPadding: 12,
                    verticalPadding: 4
                )
            }

            FlowLayout(spacing: 8, rowSpacing: 8) {
                StatusCapsule(label: "Trust: \(report.effectiveTrust.harnessLabel)", color: theme.trustColor(report.effectiveTrust), theme: theme, fillOpacity: 0.15, weight: .semibold, horizontalPadding: 11, verticalPadding: 5)
                StatusCapsule(
                    label: report.appScopeEvaluation.message,
                    color: report.appScopeEvaluation.isAllowed ? theme.info : theme.warn,
                    theme: theme,
                    fillOpacity: 0.13,
                    weight: .semibold,
                    horizontalPadding: 11,
                    verticalPadding: 5
                )
            }

            HarnessBlock(title: "Trigger", theme: theme) {
                FlowLayout(spacing: 10, rowSpacing: 8) {
                    ForEach(report.effectiveTriggers, id: \.self) { trigger in
                        Keycap(text: trigger, size: .m, theme: theme, lip: 2)
                    }
                    if !triggerInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if let matched = report.matchedTrigger {
                            Text("✓ Matched \(matched)")
                                .janusFont(theme, .s, .semibold)
                                .foregroundStyle(theme.ok)
                        } else {
                            Text("No trigger match")
                                .janusFont(theme, .s, .semibold)
                                .foregroundStyle(theme.warn)
                        }
                    }
                }
            }

            HarnessBlock(title: "Rendered Output", theme: theme, fill: theme.tint, border: theme.tintLine) {
                Text(rendered.text.isEmpty ? " " : rendered.text)
                    .janusFont(theme, .l, lineHeight: 1.55)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let html = rendered.html, !html.isEmpty {
                HarnessBlock(title: "HTML", theme: theme) {
                    Text(html)
                        .janusFont(theme, .xs, mono: true)
                        .foregroundStyle(theme.muted)
                        .textSelection(.enabled)
                        .lineLimit(6)
                }
            }

            if let cursorOffset = rendered.cursorOffset {
                Text("Cursor offset: \(cursorOffset)")
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.muted)
            }

            if !rendered.requiredFormIDs.isEmpty {
                IssueBlock(title: "Required Fields", values: rendered.requiredFormIDs, color: theme.warn, theme: theme)
            }
            if let actionReview = report.actionReview {
                IssueBlock(title: "Action Review", values: actionReviewLabels(actionReview), color: theme.warn, theme: theme)
            }
            if !statusMessages.isEmpty {
                IssueBlock(title: "Preview Status", values: statusMessages, color: theme.warn, theme: theme)
            }
            if !rendered.warnings.isEmpty {
                IssueBlock(title: "Warnings", values: rendered.warnings, color: theme.warn, theme: theme)
            }
            if !rendered.validationErrors.isEmpty {
                IssueBlock(title: "Validation", values: rendered.validationErrors, color: theme.bad, theme: theme)
            }

            HarnessBlock(title: "Tokens", theme: theme, titleSpacing: 8) {
                FlowLayout(spacing: 6, rowSpacing: 6) {
                    ForEach(Array(parsed.tokens.enumerated()), id: \.offset) { _, token in
                        Text(tokenLabel(token))
                            .janusFont(theme, .xs, mono: true)
                            .foregroundStyle(theme.muted)
                            .lineLimit(2)
                            .padding(.vertical, 4)
                            .padding(.horizontal, 10)
                            .janusSurface(theme.field, cornerRadius: 7, border: theme.line)
                    }
                }
            }

            SuggestedCasesGroup(snippet: snippet, context: context, library: library, theme: theme, onShowCase: onShowCase)
        }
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
        case .ready: "Ready"
        case .triggerMismatch: "Trigger Miss"
        case .trustDenied: "Trust Required"
        case .appScopeDenied: "Scope Blocked"
        case .actionDenied: "Action Review"
        case .requiresFormValues: "Fields Required"
        case .validationFailed: "Validation Failed"
        }
    }

    private func statusColor(_ status: SnippetPreviewStatus) -> Color {
        switch status {
        case .ready: theme.ok
        case .triggerMismatch, .requiresFormValues: theme.warn
        case .trustDenied, .appScopeDenied, .actionDenied, .validationFailed: theme.bad
        }
    }

    private func tokenLabel(_ token: SnippetToken) -> String {
        switch token {
        case let .text(value): "text(\(value.prefix(24)))"
        case .cursor: "cursor"
        case let .variable(name): "variable(\(name))"
        case let .formField(field): "field(\(field.id))"
        case let .optionalSection(section): "optional(\(section.id))"
        case let .date(definition): "date(\(definition.format))"
        case .clipboard: "clipboard"
        case .selection: "selection"
        case let .nestedSnippet(reference): "snippet(\(reference.trigger ?? reference.snippetID?.uuidString ?? "unknown"))"
        case let .randomChoice(choices): "random(\(choices.joined(separator: "|")))"
        case let .counter(name): "counter(\(name))"
        case let .image(id): "image(\(id.uuidString))"
        case let .formula(expression): "formula(\(expression))"
        case let .conditional(expression, _, _): "if(\(expression))"
        case let .repeatSection(expression, variable, _): "repeat(\(expression) as \(variable))"
        case let .validation(expression, _): "validate(\(expression))"
        }
    }
}

private struct HarnessBlock<Content: View>: View {
    var title: String
    var theme: JanusTheme
    var fill: Color?
    var border: Color?
    var titleSpacing: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: titleSpacing) {
            SectionLabel(text: title, theme: theme, weight: .emphasized)
            content
        }
        .padding(.vertical, border == nil ? 14 : 15)
        .padding(.horizontal, border == nil ? 16 : 17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .janusSurface(fill ?? theme.surface, cornerRadius: 16, border: border)
    }
}

private struct IssueBlock: View {
    var title: String
    var values: [String]
    var color: Color
    var theme: JanusTheme

    var body: some View {
        HarnessBlock(title: title, theme: theme) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(values, id: \.self) { value in
                    Label(value, systemImage: "exclamationmark.triangle")
                        .janusFont(theme, .xs)
                        .foregroundStyle(color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

extension PasteMode {
    var displayName: String {
        switch self {
        case .plainText: "Plain Text"
        case .markdown: "Markdown"
        case .richText: "Rich Text"
        case .html: "HTML"
        case .rtf: "RTF"
        }
    }
}

extension TrustState {
    var harnessLabel: String {
        switch self {
        case .trusted: "Trusted"
        case .untrusted: "Untrusted"
        case .packageReviewRequired: "Review Required"
        case .disabled: "Disabled"
        }
    }
}

// MARK: - Suggested test cases

/// "✦ Suggested test cases": inputs derived from the snippet's fields (and, when allowed, the
/// on-device model), run through the deterministic renderer. A case passes or fails only
/// against an expectation you approved.
private struct SuggestedCasesGroup: View {
    @ObservedObject private var expectations = TestExpectationStore.shared
    var snippet: Snippet
    var context: ExpansionContext
    var library: JanusLibrary
    var theme: JanusTheme
    var onShowCase: ([String: String]) -> Void
    @State private var runStamp = Date()

    var body: some View {
        let defaultPrefix = library.manifest.settings.defaultPrefix
        let cases = expectations.cases(for: snippet, library: library, referenceDate: context.currentDate)
        let results = cases.map { testCase in
            SuggestedTestCaseService.run(
                testCase,
                snippet: snippet,
                library: library,
                context: context,
                approved: expectations.expectation(for: snippet.id, caseID: testCase.id),
                defaultPrefix: defaultPrefix
            )
        }

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                SectionLabel(text: "✦ Suggested test cases", theme: theme, weight: .emphasized)
                Spacer(minLength: 0)
                if expectations.suggestingSnippetIDs.contains(snippet.id) {
                    ProgressView()
                        .controlSize(.mini)
                        .help("Apple Intelligence is suggesting more inputs")
                }
                Button("Run All") {
                    runStamp = Date()
                    expectations.requestAICases(for: snippet, library: library)
                }
                .buttonStyle(TintPillButtonStyle(theme: theme, textStyle: .xs, weight: .emphasized, horizontalPadding: 12, verticalPadding: 5))
                .help("Run every case through the renderer")
            }
            .padding(.bottom, 8)

            if results.isEmpty {
                Text("No suggested cases — this snippet has no fields or clipboard to vary.")
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.muted)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
            } else {
                ForEach(Array(results.enumerated()), id: \.element.testCase.id) { index, result in
                    SuggestedCaseRow(
                        result: result,
                        theme: theme,
                        onApprove: { expectations.approve(result, snippetID: snippet.id) },
                        onClear: { expectations.clearExpectation(snippetID: snippet.id, caseID: result.testCase.id) },
                        onShow: { onShowCase(result.values) }
                    )
                    .janusEntrance(.row, index: index, stamp: runStamp)
                }
            }

            Text("AI suggests the inputs. Your approved expectations decide pass or fail.")
                .janusFont(theme, .xs)
                .foregroundStyle(theme.faint)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggested test cases")
    }
}

private struct SuggestedCaseRow: View {
    var result: SuggestedTestResult
    var theme: JanusTheme
    var onApprove: () -> Void
    var onClear: () -> Void
    var onShow: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            StatusCapsule(label: result.status.label, color: statusColor, theme: theme, fillOpacity: 0.15, weight: .bold)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.testCase.name)
                    .janusFont(theme, .s, .semibold)
                    .lineLimit(1)
                Text(result.testCase.input)
                    .janusFont(theme, .xs, mono: true)
                    .foregroundStyle(theme.muted)
                    .lineLimit(2)
                    .truncationMode(.tail)
                Text(result.note)
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onShow)
            .help("Show this case’s inputs in the harness")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onShow() }

            if result.status == .needsExpectation || (result.status == .fail && result.testCase.expectation == .output) {
                Button(result.status == .fail ? "Approve New Output" : "Approve", action: onApprove)
                    .buttonStyle(.plain)
                    .janusFont(theme, .xs, .emphasized)
                    .foregroundStyle(theme.accent)
                    .lineLimit(1)
                    .fixedSize()
                    .help(result.testCase.expectation == .rejection
                        ? "Lock in: validation must reject this input"
                        : "Lock in the current output as the expected result")
            }
        }
        .padding(.vertical, 9)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
        .contextMenu {
            Button("Show Inputs in Harness", action: onShow)
            if result.status != .needsExpectation {
                Button("Clear Expectation", action: onClear)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(result.status.label): \(result.testCase.name), \(result.testCase.input). \(result.note)")
    }

    private var statusColor: Color {
        switch result.status {
        case .pass: theme.ok
        case .needsExpectation: theme.warn
        case .fail: theme.bad
        }
    }
}
