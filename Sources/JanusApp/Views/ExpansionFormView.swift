import JanusCore
import SwiftUI

struct ExpansionFormView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let request = store.expansionService.pendingFormRequest {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(request.match.snippet.title)
                            .font(.title3.weight(.semibold))
                        Text("Fill in the required values before Janus expands this snippet.")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                Form {
                    ForEach(request.fields) { field in
                        fieldEditor(field)
                    }
                }
                .formStyle(.grouped)

                if !validationErrors(for: request).isEmpty {
                    ForEach(validationErrors(for: request), id: \.self) { message in
                        Label(message, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.red)
                    }
                }

                HStack {
                    Button("Cancel") {
                        store.cancelExpansionForm()
                        dismiss()
                    }
                    Spacer()
                    Button {
                        store.submitExpansionForm(values: submittedValues(for: request.fields))
                        dismiss()
                    } label: {
                        Label("Insert", systemImage: "text.cursor")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!isComplete(request.fields) || !validationErrors(for: request).isEmpty)
                }
            } else {
                ContentUnavailableView("No Fill-In", systemImage: "text.badge.checkmark", description: Text("There is no pending fill-in snippet."))
            }
        }
        .padding(20)
        .frame(width: 520, height: 420)
    }

    @ViewBuilder
    private func fieldEditor(_ field: FormFieldDefinition) -> some View {
        switch field.kind {
        case .multiLine:
            TextField(field.label, text: binding(for: field.id), axis: .vertical)
                .lineLimit(4, reservesSpace: true)
        case .dropdown:
            Picker(field.label, selection: binding(for: field.id)) {
                Text("").tag("")
                ForEach(field.options, id: \.self) { option in
                    Text(option).tag(option)
                }
            }
        case .multiSelect:
            TextField("\(field.label) (comma separated)", text: binding(for: field.id), axis: .vertical)
        case .date:
            TextField("\(field.label) date", text: binding(for: field.id))
        case .optionalSection:
            Toggle(field.label, isOn: Binding(
                get: { values[field.id] == "true" },
                set: { values[field.id] = $0 ? "true" : "false" }
            ))
        case .singleLine:
            TextField(field.label, text: binding(for: field.id))
        }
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

    private func validationErrors(for request: PendingExpansionForm) -> [String] {
        ExpansionRenderer.render(
            snippet: request.match.snippet,
            context: ExpansionContext(focusedApplication: request.focusedApplication, mockedValues: submittedValues(for: request.fields)),
            library: store.library,
            defaultPrefix: store.library.manifest.settings.defaultPrefix
        ).validationErrors
    }
}
