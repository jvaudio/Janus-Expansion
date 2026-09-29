import JanusCore
import SwiftUI

/// Fill-in form: required values on the left and a live preview of the expansion on the right.
struct ExpansionFormView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var values: [String: String] = [:]

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)

        VStack(spacing: 0) {
            if let request = store.expansionService.pendingFormRequest {
                let errors = validationErrors(for: request)

                SheetHeader(
                    systemImage: "pencil",
                    title: request.match.snippet.title,
                    subtitle: "Fill in the required values before Janus expands this snippet.",
                    theme: theme
                )

                HuggingScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .top, spacing: 16) {
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(request.fields) { field in
                                    fieldEditor(field, theme: theme)
                                }
                            }
                            .frame(minWidth: 260, maxWidth: .infinity, alignment: .topLeading)

                            VStack(alignment: .leading, spacing: 10) {
                                SectionLabel(text: "Live preview", theme: theme, weight: .emphasized)
                                Text(livePreview(for: request))
                                    .font(theme.font(.m))
                                    .janusLineHeight(1.6, size: theme.size(.m))
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.vertical, 17)
                            .padding(.horizontal, 19)
                            .frame(minWidth: 260, maxWidth: .infinity, alignment: .topLeading)
                            .janusSurface(theme.tint, cornerRadius: 18, border: theme.tintLine)
                            .accessibilityElement(children: .combine)
                        }

                        ForEach(errors, id: \.self) { message in
                            Label(message, systemImage: "exclamationmark.triangle.fill")
                                .font(theme.font(.xs, .semibold))
                                .foregroundStyle(theme.bad)
                                .padding(.vertical, 8)
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(theme.bad.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 16)
                }

                SheetFooter(theme: theme) {
                    Text(triggeredBy(request))
                        .font(theme.font(.xs))
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    CancelButton(theme: theme) {
                        store.cancelExpansionForm()
                    }
                    Button("Insert") {
                        store.submitExpansionForm(values: submittedValues(for: request.fields))
                    }
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .m, weight: .emphasized, horizontalPadding: 22, verticalPadding: 9))
                    .disabled(!isComplete(request.fields) || !errors.isEmpty)
                }
            } else {
                SheetHeader(systemImage: "pencil", title: "No Fill-In", subtitle: "There is no pending fill-in snippet.", theme: theme)
                    .padding(.bottom, 8)
            }
        }
        .onboardingAnchor(.editor)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Fill-in form")
    }

    @ViewBuilder
    private func fieldEditor(_ field: FormFieldDefinition, theme: JanusTheme) -> some View {
        switch field.kind {
        case .optionalSection:
            HStack(spacing: 10) {
                JanusToggle(
                    isOn: Binding(
                        get: { values[field.id] == "true" },
                        set: { values[field.id] = $0 ? "true" : "false" }
                    ),
                    theme: theme,
                    size: .small,
                    accessibilityLabel: field.label
                )
                Text(field.label)
                    .font(theme.font(.m))
            }
            .padding(.vertical, 10)
        default:
            VStack(alignment: .leading, spacing: 5) {
                (Text(field.label)
                    .foregroundStyle(theme.muted)
                    + Text(field.isRequired ? " *" : "")
                    .foregroundStyle(theme.bad))
                    .font(theme.font(.xs, .emphasized))
                input(for: field, theme: theme)
            }
        }
    }

    @ViewBuilder
    private func input(for field: FormFieldDefinition, theme: JanusTheme) -> some View {
        switch field.kind {
        case .dropdown:
            Menu {
                ForEach(field.options, id: \.self) { option in
                    Button(option) {
                        values[field.id] = option
                    }
                }
            } label: {
                HStack {
                    Text(values[field.id].flatMap { $0.isEmpty ? nil : $0 } ?? "Choose…")
                        .foregroundStyle(values[field.id]?.isEmpty == false ? theme.text : theme.faint)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(theme.faint)
                }
                .font(theme.font(.m))
                .padding(.vertical, 12)
                .padding(.horizontal, 15)
                .janusSurface(theme.field, cornerRadius: 12, border: theme.line)
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .accessibilityLabel(field.label)
        case .multiLine:
            fieldTextInput(field, placeholder: field.label, axis: .vertical, theme: theme)
        case .multiSelect:
            fieldTextInput(field, placeholder: "\(field.label) (comma separated)", axis: .vertical, theme: theme)
        case .date:
            fieldTextInput(field, placeholder: "Date", axis: .horizontal, theme: theme)
        case .singleLine, .optionalSection:
            fieldTextInput(field, placeholder: field.label, axis: .horizontal, theme: theme)
        }
    }

    private func fieldTextInput(_ field: FormFieldDefinition, placeholder: String, axis: Axis, theme: JanusTheme) -> some View {
        TextField("", text: binding(for: field.id), prompt: Text(placeholder).foregroundStyle(theme.faint), axis: axis)
            .textFieldStyle(.plain)
            .font(theme.font(.m))
            .lineLimit(axis == .vertical ? 3...6 : 1...1)
            .padding(.vertical, 12)
            .padding(.horizontal, 15)
            .janusSurface(theme.field, cornerRadius: 12, border: theme.line)
            .accessibilityLabel(field.label)
    }

    private func binding(for id: String) -> Binding<String> {
        Binding(
            get: { values[id] ?? "" },
            set: { values[id] = $0 }
        )
    }

    private func isComplete(_ fields: [FormFieldDefinition]) -> Bool {
        fields.allSatisfy { field in
            if field.kind == .optionalSection {
                return true
            }
            return !field.isRequired || values[field.id]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        }
    }

    private func submittedValues(for fields: [FormFieldDefinition]) -> [String: String] {
        fields.reduce(into: values) { submitted, field in
            if field.kind == .optionalSection, submitted[field.id] == nil {
                submitted[field.id] = "false"
            }
        }
    }

    private func renderContext(for request: PendingExpansionForm) -> ExpansionContext {
        ExpansionContext(focusedApplication: request.focusedApplication, mockedValues: submittedValues(for: request.fields))
    }

    private func livePreview(for request: PendingExpansionForm) -> String {
        let text = SnippetDisplay.rendered(request.match.snippet, library: store.library, context: renderContext(for: request))
        return text.isEmpty ? " " : text
    }

    private func validationErrors(for request: PendingExpansionForm) -> [String] {
        ExpansionRenderer.render(
            snippet: request.match.snippet,
            context: renderContext(for: request),
            library: store.library,
            defaultPrefix: store.library.manifest.settings.defaultPrefix
        ).validationErrors
    }

    private func triggeredBy(_ request: PendingExpansionForm) -> String {
        let trigger = CompiledSnippetMatcher.effectiveTrigger(request.match.trigger, defaultPrefix: store.library.manifest.settings.defaultPrefix)
        if let app = request.focusedApplication?.processName, !app.isEmpty {
            return "Triggered by \(trigger) in \(app)"
        }
        return "Triggered by \(trigger)"
    }
}
