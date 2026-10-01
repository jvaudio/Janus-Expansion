import AppKit
import JanusCore
import SwiftUI

/// The selection Rewrite was opened with.
struct RewriteRequest: Equatable {
    var text: String
    var application: FocusedApplication?
}

/// Rewrite's review state. Commands run only when clicked; nothing replaces the selection
/// until Replace Selection.
@MainActor
final class RewriteSession: ObservableObject {
    enum Phase: Equatable {
        case idle
        case running(isTranslation: Bool)
        case ready
        case failed(String)
    }

    @Published private(set) var original = ""
    @Published private(set) var selectedCommandID: UUID?
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var result = ""
    @Published private(set) var segments: [RewriteSegment] = []
    @Published private(set) var protectedCount = 0
    @Published private(set) var glossaryKept: [String] = []
    @Published private(set) var engineLabel = ""
    @Published private(set) var isTranslationResult = false
    @Published private(set) var translationRequest: RewriteTranslationRequest?

    private var task: Task<Void, Never>?
    private var runID = UUID()
    private var pendingSpans: [ProtectedSpan] = []

    var hasText: Bool {
        !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    func configure(text: String) {
        cancel()
        original = text
        selectedCommandID = nil
        phase = .idle
        result = ""
        segments = []
    }

    /// Runs `command` on the selection. `style` is included only when it is on.
    func run(_ command: WritingCommand, settings: JanusSettings, style: StyleProfile?) {
        guard hasText else { return }
        cancel()
        let id = UUID()
        runID = id
        selectedCommandID = command.id
        result = ""
        segments = []

        if let target = command.kind.translationTarget {
            runTranslation(to: target, settings: settings, runID: id)
        } else {
            runRewrite(command, settings: settings, style: style, runID: id)
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        translationRequest = nil
        runID = UUID()
        if isRunning { phase = .idle }
    }

    /// Called by the translation host with the translated text.
    func finishTranslation(_ request: RewriteTranslationRequest, _ outcome: Result<String, RewriteTranslationFailure>) {
        guard request.id == translationRequest?.id, isRunning else { return }
        translationRequest = nil
        switch outcome {
        case let .success(text):
            do {
                let verified = try ProtectedSpanVerifier.enforce(text, spans: pendingSpans)
                present(verified, spans: pendingSpans, isTranslation: true)
            } catch {
                phase = .failed(error.localizedDescription)
            }
        case let .failure(failure):
            phase = .failed(failure.message)
        }
    }

    private func runRewrite(_ command: WritingCommand, settings: JanusSettings, style: StyleProfile?, runID id: UUID) {
        engineLabel = "On-device · Apple Foundation Model" + (style.map { " · \($0.name)" } ?? "")
        guard settings.onDeviceAI.writingCommandsEnabled else {
            phase = .failed("Writing commands & templates is off in Settings → AI.")
            return
        }
        let availability = AppleFoundationModelAuthoringService.availability()
        guard availability.isAvailable else {
            phase = .failed(availability.message)
            return
        }
        guard let instruction = command.kind.modelInstruction, !instruction.trimmingCharacters(in: .whitespaces).isEmpty else {
            phase = .failed("This command has no instruction.")
            return
        }

        // Protected spans are found before the model runs and restored in code afterwards.
        let spans = ProtectedSpanDetector.detect(in: original, includesDates: command.kind.protectsDates)
        let mask = ProtectedTextMask(text: original, spans: spans)
        phase = .running(isTranslation: false)
        let styleDescription = style?.styleDescription
        task = Task { [weak self] in
            let outcome = await AppleFoundationModelAuthoringService.rewrite(
                maskedText: mask.maskedText,
                instruction: instruction,
                styleDescription: styleDescription
            )
            guard let self, !Task.isCancelled, self.runID == id else { return }
            switch outcome {
            case let .blocked(message):
                self.phase = .failed(message)
            case let .ready(output):
                do {
                    let restored = try mask.unmask(output)
                    let verified = try ProtectedSpanVerifier.enforce(restored, spans: spans)
                    self.present(verified, spans: spans, isTranslation: false)
                } catch {
                    self.phase = .failed(error.localizedDescription)
                }
            }
        }
    }

    private func runTranslation(to target: String, settings: JanusSettings, runID id: UUID) {
        engineLabel = "On-device · Apple Translation"
        guard settings.onDeviceAI.translationEnabled else {
            phase = .failed("Translation is off in Settings → AI.")
            return
        }
        let text = original
        let spans = ProtectedSpanDetector.detect(in: text, includesDates: false)
        let source = RewriteTranslationService.detectedLanguage(of: text) ?? "en"
        pendingSpans = spans
        phase = .running(isTranslation: true)
        task = Task { [weak self] in
            let problem = await RewriteTranslationService.readiness(source: source, target: target)
            guard let self, !Task.isCancelled, self.runID == id else { return }
            if let problem {
                self.phase = .failed(problem)
                return
            }
            self.translationRequest = RewriteTranslationRequest(
                text: text,
                sourceLanguage: source,
                targetLanguage: target,
                protectedTexts: spans.map(\.text)
            )
        }
    }

    private func present(_ text: String, spans: [ProtectedSpan], isTranslation: Bool) {
        result = text
        isTranslationResult = isTranslation
        // A translation shares no words with its source, so it shows only protected spans.
        segments = isTranslation
            ? RewriteDiffService.segments(original: text, result: text, protected: spans)
            : RewriteDiffService.segments(original: original, result: text, protected: spans)
        protectedCount = RewriteDiffService.protectedCount(spans, in: text)
        glossaryKept = spans.filter { $0.kind == .glossary && text.contains($0.text) }.map(\.text)
        phase = .ready
    }
}

/// Rewrite Selection (A4, A6): saved writing commands with a reviewed diff.
struct RewriteSheet: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.janusSheetClose) private var close
    @StateObject private var session = RewriteSession()
    @State private var isAddingCommand = false
    @State private var isEditingStyle = false
    @State private var didCopy = false

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
        let request = store.rewriteRequest

        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(
                systemImage: "paragraphsign",
                title: "Rewrite Selection",
                subtitle: "Saved writing commands. Review every change before it replaces your text.",
                theme: theme
            )

            HuggingScrollView {
                HStack(alignment: .top, spacing: 16) {
                    commandsColumn(theme: theme)
                    resultColumn(request: request, theme: theme)
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 12)
            }

            SheetFooter(theme: theme) {
                Text(footerSummary(request: request))
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                CaptureFooterButton(title: didCopy ? "Copied" : "Copy", kind: .secondary, theme: theme) {
                    copyResult()
                }
                .disabled(session.phase != .ready)
                CaptureFooterButton(title: "Save as Snippet", kind: .secondary, theme: theme) {
                    store.saveRewriteResultAsSnippet(session.result)
                }
                .disabled(session.phase != .ready)
                CaptureFooterButton(title: "Replace Selection", kind: .primary, theme: theme) {
                    store.replaceRewriteSelection(with: session.result)
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(session.phase != .ready)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Rewrite Selection")
        .rewriteTranslationHost(request: session.translationRequest) { request, outcome in
            session.finishTranslation(request, outcome)
        }
        .onAppear { session.configure(text: request?.text ?? "") }
        .onChange(of: store.rewriteRequest) { _, newValue in
            session.configure(text: newValue?.text ?? "")
        }
        .onDisappear { session.cancel() }
    }

    // MARK: Commands

    private func commandsColumn(theme: JanusTheme) -> some View {
        let commands = store.library.manifest.settings.writingCommands
        let style = store.library.manifest.settings.styleProfiles.first
        return VStack(alignment: .leading, spacing: 2) {
            SheetSectionLabel(text: "Commands", theme: theme)
                .padding(.top, 2)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            ForEach(commands) { command in
                RewriteCommandRow(
                    command: command,
                    isSelected: session.selectedCommandID == command.id,
                    theme: theme
                ) {
                    run(command)
                }
                .disabled(!session.hasText)
                .contextMenu {
                    if !WritingCommand.defaults.contains(where: { $0.id == command.id }) {
                        Button("Delete Command", role: .destructive) {
                            store.deleteWritingCommand(command.id)
                        }
                    }
                }
            }
            if isAddingCommand {
                NewWritingCommandEditor(theme: theme) { name, kind in
                    store.addWritingCommand(name: name, kind: kind)
                    isAddingCommand = false
                } cancel: {
                    isAddingCommand = false
                }
                .padding(.horizontal, 4)
                .padding(.top, 6)
                .janusEntrance(.disclosure, stamp: Date())
            } else {
                Button("+ New Command") {
                    isAddingCommand = true
                }
                .buttonStyle(.plain)
                .janusFont(theme, .s, .emphasized)
                .foregroundStyle(theme.accent)
                .padding(.vertical, 8)
                .padding(.horizontal, 12)
                .contentShape(Rectangle())
                .help("Save your own writing command")
            }

            SheetSectionLabel(text: "Style", theme: theme)
                .padding(.top, 14)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            styleCard(style, theme: theme)
                .padding(.horizontal, 4)
        }
        .frame(width: theme.s(230), alignment: .topLeading)
    }

    private func styleCard(_ style: StyleProfile?, theme: JanusTheme) -> some View {
        HStack(spacing: 10) {
            Button {
                isEditingStyle = true
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(style?.name ?? "Add a style")
                        .janusFont(theme, .s, .emphasized)
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(style.map(StyleProfileAnalyzer.summary(for:)) ?? "Describe your voice from snippets you choose")
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(style == nil ? "Create a style profile from snippets you choose" : "Edit this style profile")
            .popover(isPresented: $isEditingStyle, arrowEdge: .trailing) {
                StyleProfileEditor(profile: style, theme: theme) {
                    isEditingStyle = false
                }
                .environmentObject(store)
            }

            if let style {
                JanusToggle(
                    isOn: Binding(
                        get: { style.isEnabled },
                        set: { store.setStyleProfileEnabled(style.id, isEnabled: $0) }
                    ),
                    theme: theme,
                    size: .small,
                    accessibilityLabel: "Use \(style.name)"
                )
            }
        }
        .padding(12)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contextMenu {
            if let style {
                Button("Edit Style…") { isEditingStyle = true }
                Button("Delete Style", role: .destructive) { store.deleteStyleProfile(style.id) }
            }
        }
    }

    // MARK: Original and result

    private func resultColumn(request: RewriteRequest?, theme: JanusTheme) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SheetSectionLabel(text: "Original", theme: theme)
            Group {
                if session.hasText {
                    Text(session.original)
                        .janusFont(theme, .m, lineHeight: 1.6)
                        .foregroundStyle(theme.muted)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(request?.application.map { "Nothing is selected in \($0.processName). Select text and press ⌥⇧R." } ?? "Nothing is selected. Select text and press ⌥⇧R.")
                        .janusFont(theme, .m, lineHeight: 1.6)
                        .foregroundStyle(theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 15)
            .padding(.horizontal, 17)
            .janusSurface(theme.field, cornerRadius: 14, border: theme.line)

            HStack(spacing: 12) {
                SheetSectionLabel(text: "Result", theme: theme)
                Spacer(minLength: 8)
                legend(theme: theme)
            }
            .padding(.top, 4)

            resultWell(theme: theme)

            if session.phase == .ready {
                HStack(spacing: 8) {
                    StatusCapsule(
                        label: "✓ \(session.protectedCount) protected \(session.protectedCount == 1 ? "span" : "spans") unchanged",
                        color: theme.ok,
                        theme: theme,
                        fillOpacity: 0.14,
                        horizontalPadding: 10,
                        verticalPadding: 3
                    )
                    if session.isTranslationResult, !session.glossaryKept.isEmpty {
                        StatusCapsule(
                            label: "Glossary kept: \(session.glossaryKept.joined(separator: ", "))",
                            color: theme.info,
                            theme: theme,
                            fillOpacity: 0.14,
                            horizontalPadding: 10,
                            verticalPadding: 3
                        )
                    }
                    Spacer(minLength: 8)
                    Text(session.engineLabel)
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.faint)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func resultWell(theme: JanusTheme) -> some View {
        Group {
            switch session.phase {
            case .ready:
                InlineRunsText(
                    runs: session.segments.map { segment in
                        switch segment.kind {
                        case .same: .plain(segment.text)
                        case .removed: .diffRemoved(segment.text, theme: theme)
                        case .added: .diffAdded(segment.text, theme: theme)
                        case .protected: .diffProtected(segment.text, theme: theme)
                        }
                    },
                    baseSize: theme.size(.m),
                    baseColor: theme.text,
                    lineHeight: 1.85,
                    accessibilityLabel: session.result
                )
            case let .running(isTranslation):
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(isTranslation ? "Translating on device…" : "Rewriting on device…")
                        .janusFont(theme, .m)
                        .foregroundStyle(theme.muted)
                    Spacer(minLength: 8)
                    Button("Cancel") {
                        session.cancel()
                    }
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 6))
                }
            case let .failed(message):
                VStack(alignment: .leading, spacing: 10) {
                    Text(message)
                        .janusFont(theme, .m, lineHeight: 1.5)
                        .foregroundStyle(theme.bad)
                        .fixedSize(horizontal: false, vertical: true)
                    if let command = selectedCommand {
                        Button("Try Again") {
                            run(command)
                        }
                        .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 6))
                    }
                }
            case .idle:
                Text(session.hasText
                    ? "Choose a command. Every change appears here before anything replaces your text."
                    : "Rewrite works on selected text.")
                    .janusFont(theme, .m, lineHeight: 1.6)
                    .foregroundStyle(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 15)
        .padding(.horizontal, 17)
        .janusSurface(theme.tint, cornerRadius: 14, border: theme.tintLine)
        .animation(.easeOut(duration: 0.15), value: session.phase)
    }

    private func legend(theme: JanusTheme) -> some View {
        HStack(spacing: 12) {
            legendItem("Removed", theme: theme) {
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(theme.bad.opacity(0.22))
            }
            legendItem("Added", theme: theme) {
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(theme.ok.opacity(0.22))
            }
            legendItem("Protected", theme: theme) {
                Rectangle()
                    .fill(theme.accent)
                    .frame(height: 2)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func legendItem<Swatch: View>(_ label: String, theme: JanusTheme, @ViewBuilder swatch: () -> Swatch) -> some View {
        HStack(spacing: 5) {
            swatch()
                .frame(width: 10, height: 10)
            Text(label)
                .janusFont(theme, .xs)
                .foregroundStyle(theme.faint)
                .lineLimit(1)
                .fixedSize()
        }
    }

    // MARK: Helpers

    private var selectedCommand: WritingCommand? {
        store.library.manifest.settings.writingCommands.first { $0.id == session.selectedCommandID }
    }

    private func run(_ command: WritingCommand) {
        let settings = store.library.manifest.settings
        let style = command.styleProfileID.flatMap { id in settings.styleProfiles.first { $0.id == id } }
            ?? settings.styleProfiles.first
        didCopy = false
        session.run(command, settings: settings, style: style?.isEnabled == true ? style : nil)
    }

    private func copyResult() {
        guard session.phase == .ready else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(session.result, forType: .string)
        didCopy = true
    }

    private func footerSummary(request: RewriteRequest?) -> String {
        guard session.hasText else { return "No selection" }
        let sentences = SelectionTextStatistics.plural(SelectionTextStatistics.sentenceCount(session.original), "sentence")
        if let app = request?.application?.processName, !app.isEmpty {
            return "Selection from \(app) · \(sentences)"
        }
        return "Selection · \(sentences)"
    }
}

// MARK: - Command row

private struct RewriteCommandRow: View {
    var command: WritingCommand
    var isSelected: Bool
    var theme: JanusTheme
    var action: () -> Void
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let button = Button(action: action) {
            HStack(spacing: 8) {
                Text(command.name)
                    .janusFont(theme, .m, isSelected ? .emphasized : .regular)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let shortcut = command.shortcut, !shortcut.isEmpty {
                    Text(shortcut)
                        .janusFont(theme, .xs)
                        .opacity(0.65)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .foregroundStyle(isSelected ? theme.onAccent : theme.text)
            .padding(.vertical, 9)
            .padding(.horizontal, 12)
            .background(
                isSelected ? theme.accent : (isHovered && isEnabled ? theme.hover : .clear),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .opacity(isEnabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .help(help)

        if let key = shortcutKey {
            button.keyboardShortcut(key, modifiers: .option)
        } else {
            button
        }
    }

    private var help: String {
        switch command.kind {
        case let .translate(language):
            "Translate the selection to \(RewriteTranslationService.languageName(language)) on device"
        default:
            command.kind.modelInstruction ?? command.name
        }
    }

    /// "⌥1" → the key "1" with Option.
    private var shortcutKey: KeyEquivalent? {
        guard let shortcut = command.shortcut, shortcut.hasPrefix("⌥"), shortcut.count == 2, let character = shortcut.last else { return nil }
        return KeyEquivalent(character)
    }
}

// MARK: - New command

private struct NewWritingCommandEditor: View {
    enum Kind: Hashable {
        case instruction
        case translation
    }

    var theme: JanusTheme
    var save: (String, WritingCommandKind) -> Void
    var cancel: () -> Void
    @State private var name = ""
    @State private var kind: Kind = .instruction
    @State private var instruction = ""
    @State private var language = "fr"

    private static let languages = ["es", "fr", "de", "it", "pt-BR", "nl", "ja", "ko", "zh-Hans", "en"]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CapsuleSegmented(
                options: [
                    SegmentOption(value: Kind.instruction, label: "Rewrite"),
                    SegmentOption(value: Kind.translation, label: "Translate")
                ],
                selection: $kind,
                theme: theme,
                small: true,
                accessibilityLabel: "Command type"
            )
            input("Name", text: $name, placeholder: kind == .translation ? "Translate → \(RewriteTranslationService.languageName(language))" : "Warmer")
            if kind == .instruction {
                input("Instruction", text: $instruction, placeholder: "Make it warmer and more personal")
            } else {
                Menu {
                    ForEach(Self.languages, id: \.self) { identifier in
                        Button(RewriteTranslationService.languageName(identifier)) { language = identifier }
                    }
                } label: {
                    HStack {
                        Text(RewriteTranslationService.languageName(language))
                            .janusFont(theme, .s)
                            .foregroundStyle(theme.text)
                        Spacer(minLength: 4)
                        Text("▾").janusFont(theme, .s).foregroundStyle(theme.faint)
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 11)
                    .janusSurface(theme.field, cornerRadius: 9, border: theme.line)
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .accessibilityLabel("Language")
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Cancel", action: cancel)
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .xs, weight: .semibold, horizontalPadding: 12, verticalPadding: 5))
                Button("Add") {
                    submit()
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .xs, weight: .emphasized, horizontalPadding: 12, verticalPadding: 5))
                .disabled(kind == .instruction && instruction.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(12)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func input(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        TextField("", text: text, prompt: Text(placeholder).foregroundStyle(theme.faint))
            .textFieldStyle(.plain)
            .font(theme.font(.s))
            .padding(.vertical, 8)
            .padding(.horizontal, 11)
            .janusSurface(theme.field, cornerRadius: 9, border: theme.line)
            .accessibilityLabel(label)
            .onSubmit(submit)
    }

    private func submit() {
        switch kind {
        case .instruction:
            let trimmed = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let title = name.trimmingCharacters(in: .whitespaces).isEmpty ? String(trimmed.prefix(28)) : name
            save(title, .custom(instruction: String(trimmed.prefix(500))))
        case .translation:
            let title = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Translate → \(RewriteTranslationService.languageName(language))" : name
            save(title, .translate(languageIdentifier: language))
        }
    }
}

// MARK: - Style profile editor

/// Builds a style profile from snippets the user picks. Janus reads only those snippets, once,
/// to write a short description; nothing else is read or learned.
private struct StyleProfileEditor: View {
    var profile: StyleProfile?
    var theme: JanusTheme
    var done: () -> Void
    @EnvironmentObject private var store: JanusStore
    @State private var name = ""
    @State private var selectedIDs: Set<UUID> = []
    @State private var search = ""

    var body: some View {
        let candidates = candidateSnippets
        let description = StyleProfileAnalyzer.describe(examples)
        VStack(alignment: .leading, spacing: 10) {
            Text(profile == nil ? "New Style" : "Edit Style")
                .janusFont(theme, .l, .bold)
            TextField("", text: $name, prompt: Text("My email voice").foregroundStyle(theme.faint))
                .textFieldStyle(.plain)
                .font(theme.font(.m))
                .padding(.vertical, 9)
                .padding(.horizontal, 12)
                .janusSurface(theme.field, cornerRadius: 10, border: theme.line)
                .accessibilityLabel("Style name")

            SheetSectionLabel(text: "Examples", theme: theme)
            TextField("", text: $search, prompt: Text("Search snippets").foregroundStyle(theme.faint))
                .textFieldStyle(.plain)
                .font(theme.font(.s))
                .padding(.vertical, 7)
                .padding(.horizontal, 11)
                .janusSurface(theme.field, cornerRadius: 9, border: theme.line)
                .accessibilityLabel("Search snippets")
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(candidates) { snippet in
                        Button {
                            if selectedIDs.contains(snippet.id) {
                                selectedIDs.remove(snippet.id)
                            } else {
                                selectedIDs.insert(snippet.id)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                JanusCheckbox(isOn: selectedIDs.contains(snippet.id), theme: theme)
                                Text(snippet.title)
                                    .janusFont(theme, .s)
                                    .foregroundStyle(theme.text)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 5)
                            .padding(.horizontal, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selectedIDs.contains(snippet.id) ? [.isSelected] : [])
                    }
                    if candidates.isEmpty {
                        Text("No text snippets match.")
                            .janusFont(theme, .s)
                            .foregroundStyle(theme.faint)
                            .padding(.vertical, 6)
                    }
                }
            }
            .frame(height: 190)

            Text(selectedIDs.isEmpty
                ? "Choose a few snippets that sound like you."
                : "From \(selectedIDs.count) example\(selectedIDs.count == 1 ? "" : "s") · \(description)")
                .janusFont(theme, .s, .semibold)
                .foregroundStyle(selectedIDs.isEmpty ? theme.faint : theme.accent)
            Text("Janus reads only the snippets you choose, once, to write this short description. Nothing is fine-tuned or read in the background.")
                .janusFont(theme, .xs, lineHeight: 1.45)
                .foregroundStyle(theme.faint)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                if let profile {
                    Button("Delete") {
                        store.deleteStyleProfile(profile.id)
                        done()
                    }
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .destructive, textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 6))
                }
                Spacer(minLength: 0)
                Button("Cancel", action: done)
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 6))
                Button("Save Style") {
                    store.saveStyleProfile(StyleProfile(
                        id: profile?.id ?? UUID(),
                        name: name.trimmingCharacters(in: .whitespaces).isEmpty ? "My voice" : name.trimmingCharacters(in: .whitespaces),
                        styleDescription: description,
                        exampleSnippetIDs: Array(selectedIDs),
                        isEnabled: profile?.isEnabled ?? true
                    ))
                    done()
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .s, weight: .emphasized, horizontalPadding: 14, verticalPadding: 6))
                .disabled(selectedIDs.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 360)
        .onAppear {
            name = profile?.name ?? ""
            selectedIDs = Set(profile?.exampleSnippetIDs ?? [])
        }
    }

    private var candidateSnippets: [Snippet] {
        let snippets = store.library.snippets.filter { $0.action == nil && $0.insertionMode != .action && $0.builtInKind == nil }
        let query = search.trimmingCharacters(in: .whitespaces)
        let filtered = query.isEmpty ? snippets : snippets.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.markdown.localizedCaseInsensitiveContains(query)
        }
        return filtered.sorted { lhs, rhs in
            let left = selectedIDs.contains(lhs.id)
            let right = selectedIDs.contains(rhs.id)
            if left != right { return left }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    /// The chosen snippets' text, with template tokens removed.
    private var examples: [String] {
        store.library.snippets
            .filter { selectedIDs.contains($0.id) }
            .map { $0.markdown.replacingOccurrences(of: #"\{\{[^}]*\}\}"#, with: "", options: .regularExpression) }
    }
}
