import AppKit
import JanusCore
import SwiftUI

/// What Capture was opened with: the selection, or the clipboard as an explicit fallback.
struct CaptureRequest: Equatable {
    var text: String
    var application: FocusedApplication?
    var usedClipboard: Bool
}

/// Capture's review state. Nothing is written to the library until Save.
@MainActor
final class CaptureSession: ObservableObject {
    enum Mode: Hashable {
        case asIs
        case reusable
    }

    @Published var mode: Mode = .reusable
    @Published private(set) var text = ""
    @Published private(set) var values: [CaptureDetectedValue] = []
    /// Values the user clicked to keep as fixed text, by their original text.
    @Published private(set) var fixedOriginals: Set<String> = []
    @Published private(set) var title = ""
    @Published private(set) var trigger = ""
    @Published var folderID: UUID?
    @Published private(set) var isAnalyzing = false
    @Published private(set) var titleEdited = false
    @Published private(set) var triggerEdited = false

    let referenceDate = Date()
    private var proposal: CaptureAIProposal?
    private var prefix = ":"
    private var existingTriggers: Set<String> = []
    private var analysisTask: Task<Void, Never>?

    var enabledIDs: Set<String> {
        Set(values.filter { !fixedOriginals.contains($0.original) }.map(\.id))
    }

    var hasText: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func configure(text: String, prefix: String, existingTriggers: Set<String>, folderID: UUID?, allowsAI: Bool) {
        cancelAnalysis()
        self.text = text
        self.prefix = prefix
        self.existingTriggers = existingTriggers
        self.folderID = folderID
        proposal = nil
        fixedOriginals = []
        titleEdited = false
        triggerEdited = false
        values = hasText
            ? CaptureDetectionService.detect(in: text, referenceDate: referenceDate)
            : []
        refreshProposals()
        guard hasText, allowsAI, AppleFoundationModelAuthoringService.availability().isAvailable else { return }
        startAnalysis()
    }

    func setMode(_ newMode: Mode) {
        mode = newMode
        refreshProposals()
    }

    func toggle(_ value: CaptureDetectedValue) {
        if fixedOriginals.contains(value.original) {
            fixedOriginals.remove(value.original)
        } else {
            fixedOriginals.insert(value.original)
        }
        refreshProposals()
    }

    func editTitle(_ value: String) {
        title = value
        titleEdited = true
    }

    func editTrigger(_ value: String) {
        trigger = value.replacingOccurrences(of: " ", with: "")
        triggerEdited = true
    }

    func cancelAnalysis() {
        analysisTask?.cancel()
        analysisTask = nil
        isAnalyzing = false
    }

    /// The snippet text Save writes: the template in Make reusable, the raw text otherwise.
    var markdown: String {
        guard mode == .reusable else { return text }
        return CaptureDetectionService.reusableTemplate(
            text: text,
            values: values,
            enabledIDs: enabledIDs,
            referenceDate: referenceDate
        )
    }

    private func startAnalysis() {
        isAnalyzing = true
        let text = self.text
        let prefix = self.prefix
        let occupied = Array(existingTriggers)
        analysisTask = Task { [weak self] in
            let result = await AppleFoundationModelAuthoringService.captureProposal(text: text, prefix: prefix, occupiedTriggers: occupied)
            guard let self, !Task.isCancelled else { return }
            self.isAnalyzing = false
            guard case let .ready(proposal) = result else { return }
            self.proposal = proposal
            let hints = CaptureDetectionService.validatedHints(proposal.hints, in: text)
            if !hints.isEmpty {
                self.values = CaptureDetectionService.detect(in: text, referenceDate: self.referenceDate, entityHints: hints)
            }
            self.refreshProposals()
        }
    }

    private func refreshProposals() {
        if !titleEdited {
            title = proposedTitle
        }
        if !triggerEdited {
            trigger = proposedTrigger
        }
    }

    private var proposedTitle: String {
        if let proposal, let title = Self.validTitle(mode == .reusable ? proposal.reusableTitle : proposal.literalTitle) {
            return title
        }
        guard hasText else { return "" }
        let source = mode == .reusable
            ? CaptureDetectionService.generalizedText(text, values: values, enabledIDs: enabledIDs)
            : text
        return CaptureDetectionService.suggestedTitle(for: source)
    }

    private var proposedTrigger: String {
        guard hasText else { return "" }
        if mode == .reusable, let proposal, let trigger = validTrigger(proposal.trigger) {
            return CaptureDetectionService.uniqueTrigger(trigger, existingTriggers: existingTriggers)
        }
        return CaptureDetectionService.suggestedTrigger(forTitle: proposedTitle, prefix: prefix, existingTriggers: existingTriggers)
    }

    private static func validTitle(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...60).contains(trimmed.count), !trimmed.contains("\n"), !trimmed.contains("{{") else { return nil }
        return trimmed
    }

    private func validTrigger(_ value: String) -> String? {
        var body = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !prefix.isEmpty, body.hasPrefix(prefix) {
            body.removeFirst(prefix.count)
        }
        body = body.filter { $0.isLetter || $0.isNumber }.lowercased()
        guard (2...12).contains(body.count) else { return nil }
        return prefix + body
    }
}

/// Save Selection as Snippet (C1, A2).
struct CaptureSheet: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.janusSheetClose) private var close
    @StateObject private var session = CaptureSession()
    @State private var entranceStamp = Date()

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
        let request = store.captureRequest

        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(
                systemImage: "plus",
                title: "Save Selection as Snippet",
                subtitle: subtitle(for: request),
                theme: theme
            )

            HuggingScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if session.hasText {
                        modeRow(request: request, theme: theme)
                        capturedWell(theme: theme)
                        if session.mode == .reusable {
                            detectedValues(theme: theme)
                        }
                        fieldsGrid(theme: theme)
                        suggestedBar(theme: theme)
                    } else {
                        emptyState(request: request, theme: theme)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 16)
            }

            SheetFooter(theme: theme) {
                Text("On-device · nothing is saved until you choose Save")
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                CaptureFooterButton(title: "Cancel", kind: .secondary, theme: theme) {
                    close()
                }
                .keyboardShortcut(.cancelAction)
                CaptureFooterButton(title: "Save Snippet", kind: .primary, theme: theme) {
                    save()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!session.hasText)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Save Selection as Snippet")
        .onAppear { configure(with: request) }
        .onChange(of: store.captureRequest) { _, newValue in
            configure(with: newValue)
        }
        .onDisappear { session.cancelAnalysis() }
    }

    // MARK: Sections

    private func modeRow(request: CaptureRequest?, theme: JanusTheme) -> some View {
        HStack(spacing: 10) {
            CapsuleSegmented(
                options: [
                    SegmentOption(value: CaptureSession.Mode.asIs, label: "Save as-is"),
                    SegmentOption(value: CaptureSession.Mode.reusable, label: "✦ Make reusable")
                ],
                selection: Binding(get: { session.mode }, set: { session.setMode($0) }),
                theme: theme,
                accessibilityLabel: "Capture mode"
            )
            Spacer(minLength: 8)
            Text(sourceSummary(request: request))
                .janusFont(theme, .xs)
                .foregroundStyle(theme.muted)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private func capturedWell(theme: JanusTheme) -> some View {
        let pieces = session.mode == .reusable
            ? CaptureDetectionService.pieces(of: session.text, values: session.values, enabledIDs: session.enabledIDs)
            : [.text(session.text)]
        let runs = pieces.map { piece -> InlineRun in
            switch piece {
            case let .text(value):
                return .plain(value)
            case let .value(id, _):
                return .tintedToken("{{\(id)}}", theme: theme)
            }
        }
        return InlineRunsText(
            runs: runs,
            baseSize: theme.size(.l),
            baseColor: theme.text,
            lineHeight: 1.8,
            accessibilityLabel: session.mode == .reusable ? CaptureDetectionService.generalizedText(session.text, values: session.values, enabledIDs: session.enabledIDs) : session.text
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 17)
        .padding(.horizontal, 19)
        .janusSurface(theme.field, cornerRadius: 14, border: theme.line)
        .animation(.easeOut(duration: 0.15), value: session.enabledIDs)
    }

    private func detectedValues(theme: JanusTheme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                SheetSectionLabel(text: "Detected values", theme: theme)
                if session.isAnalyzing {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("✦ Finding names on device…")
                            .janusFont(theme, .xs)
                            .foregroundStyle(theme.faint)
                            .lineLimit(1)
                        Button("Stop") {
                            session.cancelAnalysis()
                        }
                        .buttonStyle(.plain)
                        .janusFont(theme, .xs, .emphasized)
                        .foregroundStyle(theme.accent)
                        .help("Stop looking for names and keep the values found so far")
                    }
                }
                Spacer(minLength: 8)
                Text(session.values.isEmpty && !session.isAnalyzing
                    ? "No names, dates, or amounts found"
                    : "Click a value to keep it as fixed text")
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if !session.values.isEmpty {
                FlowLayout(spacing: 8, rowSpacing: 8) {
                    ForEach(Array(session.values.enumerated()), id: \.element.id) { index, value in
                    DetectedValueChip(
                        value: value,
                        isEnabled: !session.fixedOriginals.contains(value.original),
                        theme: theme
                    ) {
                        withAnimation(.easeOut(duration: 0.15)) {
                            session.toggle(value)
                        }
                    }
                    .janusEntrance(.row, index: index, stamp: entranceStamp)
                    }
                }
            }
        }
    }

    private func fieldsGrid(theme: JanusTheme) -> some View {
        let folders = store.library.manifest.folders.sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
        let folderName = folders.first { $0.id == session.folderID }?.name ?? "No Folder"
        return CaptureFieldColumns(fractions: [2, 1, 1], spacing: 10) {
                captureField("Title", theme: theme) {
                    TextField("", text: Binding(get: { session.title }, set: { session.editTitle($0) }))
                        .textFieldStyle(.plain)
                        .font(theme.font(.m))
                        .lineLimit(1)
                        .padding(.vertical, 11)
                        .padding(.horizontal, 15)
                        .janusSurface(theme.field, cornerRadius: 12, border: theme.line)
                        .accessibilityLabel("Title")
                }
                captureField("Trigger", theme: theme) {
                    KeycapInputField(
                        text: Binding(get: { session.trigger }, set: { session.editTrigger($0) }),
                        theme: theme,
                        accessibilityLabel: "Trigger"
                    )
                }
                captureField("Folder", theme: theme) {
                    Menu {
                        Button("No Folder") { session.folderID = nil }
                        Divider()
                        ForEach(folders) { folder in
                            Button(folder.name) { session.folderID = folder.id }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(folderName)
                                .janusFont(theme, .m)
                                .foregroundStyle(theme.text)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 4)
                            Text("▾")
                                .janusFont(theme, .m)
                                .foregroundStyle(theme.faint)
                        }
                        .padding(.vertical, 11)
                        .padding(.horizontal, 15)
                        .frame(maxWidth: .infinity)
                        .janusSurface(theme.field, cornerRadius: 12, border: theme.line)
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .accessibilityLabel("Folder")
                }
        }
    }

    private func captureField<Content: View>(_ label: String, theme: JanusTheme, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .janusFont(theme, .xs, .emphasized)
                .foregroundStyle(theme.muted)
                .lineLimit(1)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func suggestedBar(theme: JanusTheme) -> some View {
        if !(session.titleEdited && session.triggerEdited) {
            HStack(spacing: 10) {
                Text("✦ Suggested")
                    .janusFont(theme, .s, .bold)
                    .foregroundStyle(theme.accent)
                    .lineLimit(1)
                    .fixedSize()
                Text("Title and trigger proposed from the text. Edit anything before saving.")
                    .janusFont(theme, .s)
                    .foregroundStyle(theme.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 11)
            .padding(.horizontal, 14)
            .background(theme.tint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func emptyState(request: CaptureRequest?, theme: JanusTheme) -> some View {
        let appName = request?.application?.processName
        let hasClipboard = store.clipboardHasText
        return VStack(alignment: .leading, spacing: 10) {
            Text(request?.usedClipboard == true
                ? "The clipboard has no text."
                : appName.map { "Nothing is selected in \($0)." } ?? "Nothing is selected.")
                .janusFont(theme, .m, .semibold)
            Text("Select text in any app and press ⌥⇧C, or use the text on the clipboard. Janus reads the clipboard only when you ask.")
                .janusFont(theme, .s, lineHeight: 1.45)
                .foregroundStyle(theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Use Clipboard") {
                store.useClipboardForCapture()
            }
            .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 7))
            .disabled(!hasClipboard)
            .help(hasClipboard ? "Capture the text on the clipboard" : "The clipboard has no text")
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 17)
        .padding(.horizontal, 19)
        .janusSurface(theme.field, cornerRadius: 14, border: theme.line)
    }

    // MARK: Helpers

    private func subtitle(for request: CaptureRequest?) -> String {
        if request?.usedClipboard == true {
            return "Captured from the clipboard. Nothing is stored until you save."
        }
        if let app = request?.application?.processName, !app.isEmpty {
            return "Captured from \(app). Nothing is stored until you save."
        }
        return "Nothing is stored until you save."
    }

    private func sourceSummary(request: CaptureRequest?) -> String {
        let lines = SelectionTextStatistics.plural(SelectionTextStatistics.lineCount(session.text), "line")
        if request?.usedClipboard == true {
            return "Clipboard text · \(lines)"
        }
        var parts = ["Selected text", lines]
        if let app = request?.application?.processName, !app.isEmpty {
            parts.append(app)
        }
        return parts.joined(separator: " · ")
    }

    private func configure(with request: CaptureRequest?) {
        let settings = store.library.manifest.settings
        session.configure(
            text: request?.text ?? "",
            prefix: settings.defaultPrefix,
            existingTriggers: store.effectiveTriggers,
            folderID: store.selectedFolderID,
            allowsAI: settings.onDeviceAI.writingCommandsEnabled
        )
        entranceStamp = Date()
    }

    private func save() {
        guard session.hasText else { return }
        session.cancelAnalysis()
        store.saveCapturedSnippet(
            title: session.title,
            trigger: session.trigger,
            folderID: session.folderID,
            markdown: session.markdown
        )
        close()
    }
}

/// A detected value chip: original → token, type. Clicking keeps it as fixed text.
private struct DetectedValueChip: View {
    var value: CaptureDetectedValue
    var isEnabled: Bool
    var theme: JanusTheme
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(value.original)
                    .janusFont(theme, .s)
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                    .fixedSize()
                JanusGlyphView(glyph: .arrowRight, size: 12)
                    .foregroundStyle(theme.accent)
                    .frame(width: 12, height: 12)
                Text(value.token)
                    .janusFont(theme, .xs, .emphasized, mono: true)
                    .foregroundStyle(theme.accent)
                    .lineLimit(1)
                    .fixedSize()
                Text(value.typeLabel)
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 13)
            .background {
                Capsule(style: .continuous)
                    .fill(isEnabled ? theme.tint : .clear)
                Capsule(style: .continuous)
                    .strokeBorder(isEnabled ? theme.tintLine : theme.line, lineWidth: 1)
            }
            .contentShape(Capsule(style: .continuous))
            .opacity(isEnabled ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .help(isEnabled ? "Keep “\(value.original)” as fixed text" : "Make “\(value.original)” a field again")
        .accessibilityLabel("\(value.original), \(value.token), \(value.typeLabel)")
        .accessibilityValue(isEnabled ? "Field" : "Fixed text")
    }
}

/// Footer pills: `m`, padding 9×18. Cancel is `surface` with a `line` border.
struct CaptureFooterButton: View {
    enum Kind {
        case primary
        case secondary
    }

    var title: String
    var kind: Kind
    var theme: JanusTheme
    var action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(PillButtonStyle(
                theme: theme,
                kind: kind == .primary ? .primary : .secondary,
                textStyle: .m,
                weight: kind == .primary ? .emphasized : .semibold,
                horizontalPadding: 18,
                verticalPadding: 9
            ))
    }
}

/// CSS `grid-template-columns` with `minmax(0, Nfr)` tracks: each child gets its fraction of the
/// width after gaps, and the row is as tall as its tallest child.
struct CaptureFieldColumns: Layout {
    var fractions: [CGFloat]
    var spacing: CGFloat

    private func widths(for total: CGFloat, count: Int) -> [CGFloat] {
        let parts = (0..<count).map { $0 < fractions.count ? fractions[$0] : 1 }
        let sum = max(parts.reduce(0, +), 1)
        let available = max(0, total - spacing * CGFloat(max(count - 1, 0)))
        return parts.map { available * $0 / sum }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600
        let columnWidths = widths(for: width, count: subviews.count)
        let height = zip(subviews, columnWidths).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths(for: bounds.width, count: subviews.count)) {
            subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: nil))
            x += width + spacing
        }
    }
}
