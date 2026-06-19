import JanusCore
import SwiftUI

struct SelectionTransformView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedKind: TextTransformKind = .wrapDoubleQuotes
    @State private var errorMessage: String?

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
        let preview = previewResult

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Transform Selection", systemImage: "wand.and.stars")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Close") {
                    dismiss()
                }
            }

            Text(store.selectionTransformStatus)
                .font(.caption)
                .foregroundStyle(theme.mutedText)

            HStack(alignment: .top, spacing: 14) {
                List(TextTransformKind.allCases, selection: $selectedKind) { kind in
                    Label(kind.label, systemImage: kind.systemImage)
                        .tag(kind)
                }
                .listStyle(.sidebar)
                .frame(width: 210)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Source")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.subtleText)
                    TextEditor(text: $store.selectionTransformSourceText)
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 128)
                        .scrollContentBackground(.hidden)
                        .background(theme.elevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(theme.border, lineWidth: 1)
                        }

                    Text("Preview")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.subtleText)
                    TextEditor(text: .constant(preview.text))
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 128)
                        .scrollContentBackground(.hidden)
                        .background(theme.elevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(preview.error == nil ? theme.border : Color.red.opacity(0.55), lineWidth: 1)
                        }

                    if let error = preview.error ?? errorMessage {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                Button {
                    apply(selectedKind)
                } label: {
                    Label("Replace", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.borderedProminent)
                .disabled(preview.error != nil)
            }
        }
        .padding(18)
        .frame(width: 760, height: 600)
        .onboardingAnchor(.selectionTransform)
        .accessibilityLabel("Transform Selection sheet")
    }

    private var previewResult: (text: String, error: String?) {
        do {
            let result = try TextTransformService.apply(selectedKind, to: store.selectionTransformSourceText)
            return (result.text, nil)
        } catch {
            return ("", error.localizedDescription)
        }
    }

    private func apply(_ kind: TextTransformKind) {
        do {
            try store.replaceSelectionWithTransform(kind, sourceText: store.selectionTransformSourceText)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
