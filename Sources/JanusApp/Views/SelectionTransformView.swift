import JanusCore
import SwiftUI

/// Transform Selection: pick a transform, check the live preview, then replace the selection.
struct SelectionTransformView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedKind: TextTransformKind = .wrapDoubleQuotes
    @State private var errorMessage: String?

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
        let preview = previewResult

        VStack(spacing: 0) {
            SheetHeader(
                systemImage: "arrow.clockwise",
                title: "Transform Selection",
                subtitle: "Pick a transform, check the preview, then replace your selection.",
                theme: theme
            )

            HStack(alignment: .top, spacing: 16) {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(TextTransformKind.allCases) { kind in
                            TransformKindRow(label: kind.label, isSelected: kind == selectedKind, theme: theme) {
                                selectedKind = kind
                                errorMessage = nil
                            }
                        }
                    }
                }
                .scrollIndicators(.automatic)
                .frame(width: theme.s(220))
                .frame(maxHeight: theme.s(420))
                .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel(text: "Source", theme: theme, weight: .emphasized)
                    SheetTextArea(
                        text: $store.selectionTransformSourceText,
                        placeholder: "Selected text",
                        theme: theme,
                        mono: true,
                        minHeight: theme.s(130),
                        lineHeight: 1.55,
                        padding: EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14)
                    )

                    SectionLabel(text: "Preview", theme: theme, weight: .emphasized)
                        .padding(.top, 4)
                    Text(preview.error == nil ? preview.text : " ")
                        .font(theme.font(.m, mono: true))
                        .janusLineHeight(1.55, size: theme.size(.m))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, minHeight: theme.s(130) - 30, alignment: .topLeading)
                        .padding(15)
                        .janusSurface(
                            preview.error == nil ? theme.tint : theme.bad.opacity(0.08),
                            cornerRadius: 14,
                            border: preview.error == nil ? theme.tintLine : theme.bad.opacity(0.6)
                        )
                        .accessibilityLabel("Preview")

                    if let error = preview.error ?? errorMessage {
                        Text(error)
                            .font(theme.font(.xs, .semibold))
                            .foregroundStyle(theme.bad)
                    }
                }
                .frame(minWidth: 260, maxWidth: .infinity)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 8)

            SheetFooter(theme: theme, showsDivider: false) {
                Text(store.selectionTransformStatus)
                    .font(theme.font(.xs))
                    .foregroundStyle(theme.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                CancelButton(theme: theme)
                Button("Replace Selection") {
                    apply(selectedKind)
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .m, weight: .emphasized, horizontalPadding: 20, verticalPadding: 9))
                .disabled(preview.error != nil)
            }
        }
        .onboardingAnchor(.selectionTransform)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Transform Selection")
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
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct TransformKindRow: View {
    var label: String
    var isSelected: Bool
    var theme: JanusTheme
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(theme.font(.m, isSelected ? .emphasized : .regular))
                .foregroundStyle(isSelected ? theme.onAccent : theme.text)
                .lineLimit(1)
                .padding(.vertical, 9)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    isSelected ? theme.accent : (isHovered ? theme.hover : .clear),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// The footer Cancel pill, which closes the containing sheet.
struct CancelButton: View {
    var theme: JanusTheme
    var title = "Cancel"
    var action: (() -> Void)?
    @Environment(\.janusSheetClose) private var close

    var body: some View {
        Button(title) {
            if let action {
                action()
            } else {
                close()
            }
        }
        .buttonStyle(PillButtonStyle(theme: theme, kind: .surface, textStyle: .m, weight: .semibold, horizontalPadding: 18, verticalPadding: 9))
        .keyboardShortcut(.cancelAction)
    }
}
