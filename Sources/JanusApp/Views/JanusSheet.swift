import AppKit
import JanusCore
import SwiftUI

/// Sheets are presented inside the window: a scrim, then a centered glass card that rises in.
enum JanusSheetID: String, CaseIterable, Identifiable {
    case quickInsert
    case transform
    case aiDrafting
    case diagnostics
    case libraryHealth
    case testHarness
    case importEspanso
    case fillIn
    case capture
    case templateBuilder
    case rewrite
    case history

    var id: String { rawValue }

    /// Base width at text scale 1.0; the card is `min(94%, width × scale)`.
    var baseWidth: CGFloat {
        switch self {
        case .quickInsert: 760
        case .transform: 840
        case .aiDrafting: 760
        case .diagnostics: 800
        case .libraryHealth: 820
        case .testHarness: 960
        case .importEspanso: 760
        case .fillIn: 920
        case .capture: 860
        case .templateBuilder: 1120
        case .rewrite: 1000
        case .history: 960
        }
    }

    var alignsTop: Bool {
        self == .quickInsert
    }
}

/// The import sheet is shared by the main window and Settings. It appears only in the window
/// that opened it, so the two windows never show it at the same time.
@MainActor
final class ImportSheetRouter: ObservableObject {
    static let shared = ImportSheetRouter()

    @Published var isHostedInSettings = false

    private init() {}
}

private struct JanusSheetCloseKey: EnvironmentKey {
    static let defaultValue: @MainActor () -> Void = {}
}

extension EnvironmentValues {
    /// Closes the in-window sheet that contains this view.
    var janusSheetClose: @MainActor () -> Void {
        get { self[JanusSheetCloseKey.self] }
        set { self[JanusSheetCloseKey.self] = newValue }
    }
}

/// Presents one in-window sheet with the design's scrim, card chrome, and motion.
struct JanusSheetPresenter<Card: View>: View {
    var theme: JanusTheme
    var sheet: JanusSheetID?
    var close: (JanusSheetID) -> Void
    @ViewBuilder var card: (JanusSheetID) -> Card
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: sheet?.alignsTop == true ? .top : .center) {
                if let sheet {
                    theme.scrim
                        .contentShape(Rectangle())
                        .onTapGesture { close(sheet) }
                        .transition(.opacity.animation(.easeOut(duration: 0.2)))
                        .accessibilityHidden(true)

                    // CSS: padding 20 (Quick Insert: 9% 20 20, where 9% is of the width),
                    // width min(94%, W × scale), max-height 92% of the padded box.
                    let topInset = sheet.alignsTop ? proxy.size.width * 0.09 : 20
                    let available = CGSize(width: proxy.size.width - 40, height: proxy.size.height - topInset - 20)
                    card(sheet)
                        // The card's 1pt border sits outside its content, as in CSS.
                        .padding(1)
                        .environment(\.janusSheetClose, { close(sheet) })
                        .frame(width: min(available.width * 0.94, sheet.baseWidth * theme.scale))
                        // Hug the content, but never exceed 92% of the window.
                        .frame(maxHeight: available.height * 0.92)
                        .fixedSize(horizontal: false, vertical: true)
                        .background {
                            ZStack {
                                RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.ultraThinMaterial)
                                RoundedRectangle(cornerRadius: 26, style: .continuous).fill(theme.sheet)
                                InnerTopHighlight(cornerRadius: 26, color: theme.hi)
                            }
                            .janusShadow(theme.shadow, y: 40, blur: 100)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 26, style: .continuous)
                                .strokeBorder(theme.glassBorder, lineWidth: 1)
                        }
                        .padding(.top, sheet.alignsTop ? topInset : 0)
                        .foregroundStyle(theme.text)
                        .janusFont(theme, .m)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .asymmetric(
                                    insertion: .opacity.combined(with: .offset(y: 18)).combined(with: .scale(scale: 0.97)),
                                    removal: .opacity
                                )
                        )
                        .id(sheet)
                        .onEscapeKey(isActive: true) { close(sheet) }
                        .accessibilityAddTraits(.isModal)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        // Measure the whole window, including the transparent titlebar region.
        .ignoresSafeArea()
        .animation(.janus(0.3), value: sheet)
    }
}

/// Sheet header: 40×scale tinted glyph tile, `xl` title, `s` subtitle, and the circular close button.
struct SheetHeader: View {
    var systemImage: String
    var title: String
    var subtitle: String?
    var theme: JanusTheme
    @Environment(\.janusSheetClose) private var close

    var body: some View {
        HStack(spacing: 14) {
            TintIconTile(
                systemImage: systemImage,
                theme: theme,
                size: theme.s(40),
                cornerRadius: 12,
                glyphSize: theme.size(.l) * 0.85
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .janusFont(theme, .xl, .bold)
                    .janusTracking(-0.01, size: theme.size(.xl))
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .janusFont(theme, .s)
                        .foregroundStyle(theme.muted)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            SheetCloseButton(theme: theme, action: close)
        }
        .padding(.top, 20)
        .padding(.horizontal, 22)
        .padding(.bottom, 16)
    }
}

struct SheetCloseButton: View {
    var theme: JanusTheme
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(isHovered ? theme.text : theme.muted)
                .frame(width: 32, height: 32)
                .background(isHovered ? theme.hover : theme.surface, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Close  esc")
        .accessibilityLabel("Close")
    }
}

/// Sheet footer: optional 1pt top rule, padding 14 × 22 × 20.
struct SheetFooter<Content: View>: View {
    var theme: JanusTheme
    var showsDivider = true
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 10) {
            content
        }
        .padding(.top, 14)
        .padding(.horizontal, 22)
        .padding(.bottom, 20)
        .overlay(alignment: .top) {
            if showsDivider {
                Rectangle().fill(theme.line).frame(height: 1)
            }
        }
    }
}

/// A scroll view that hugs its content height until its container caps it, so sheets size
/// to their content like the design's `max-height: 92%` cards.
struct HuggingScrollView<Content: View>: View {
    var showsIndicators = true
    @ViewBuilder var content: Content
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            content
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: HuggingHeightKey.self, value: proxy.size.height)
                    }
                }
        }
        .scrollIndicators(showsIndicators ? .automatic : .hidden)
        .frame(maxHeight: contentHeight > 0 ? contentHeight : nil)
        .onPreferenceChange(HuggingHeightKey.self) { height in
            if abs(height - contentHeight) > 0.5 {
                contentHeight = height
            }
        }
    }
}

private struct HuggingHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Labeled text input used by sheets: `xs` 650 label over a `field` input with radius 12.
struct SheetTextField: View {
    var label: String?
    var placeholder: String
    @Binding var text: String
    var theme: JanusTheme
    var mono = false
    var verticalPadding: CGFloat = 10
    var horizontalPadding: CGFloat = 14
    var cornerRadius: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let label {
                Text(label)
                    .janusFont(theme, .xs, .emphasized)
                    .foregroundStyle(theme.faint)
            }
            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(theme.faint))
                .textFieldStyle(.plain)
                .janusFont(theme, .m, mono: mono)
                .padding(.vertical, verticalPadding + 1)
                .padding(.horizontal, horizontalPadding + 1)
                .janusSurface(theme.field, cornerRadius: cornerRadius, border: theme.line)
                .accessibilityLabel(label ?? placeholder)
        }
    }
}

/// Multi-line editor on the design's `field` well.
struct SheetTextArea: View {
    @Binding var text: String
    var placeholder: String
    var theme: JanusTheme
    var mono = false
    var minHeight: CGFloat
    var lineHeight: CGFloat = 1.5
    var padding = EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
    var fill: Color?
    var border: Color?

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder)
                    .janusFont(theme, .m, mono: mono)
                    .foregroundStyle(theme.faint)
                    .padding(.top, padding.top + 1)
                    .padding(.leading, padding.leading + 1)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $text)
                .font(theme.font(.m, mono: mono))
                .janusLineHeight(lineHeight, size: theme.size(.m))
                .scrollContentBackground(.hidden)
                .padding(.top, padding.top + 1)
                .padding(.bottom, padding.bottom + 1)
                .padding(.leading, padding.leading - 4)
                .padding(.trailing, padding.trailing - 4)
        }
        // Like the design's textarea: a fixed height that scrolls, rather than growing to fill the row.
        .frame(height: minHeight, alignment: .topLeading)
        .janusSurface(fill ?? theme.field, cornerRadius: 14, border: border ?? theme.line)
        .accessibilityLabel(placeholder)
    }
}
