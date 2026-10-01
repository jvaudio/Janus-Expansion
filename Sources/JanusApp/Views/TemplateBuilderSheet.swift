import AppKit
import JanusCore
import SwiftUI
import UniformTypeIdentifiers

/// The Template Builder's working copy. The snippet changes only on Save Template.
@MainActor
final class TemplateBuilderSession: ObservableObject {
    enum PreviewMode: Hashable {
        case visual
        case source
    }

    enum Status: Equatable {
        case proposing
        case proposed
        case message(String)
    }

    @Published private(set) var model = TemplateBuilderModel()
    @Published var selectedItemID: UUID?
    @Published var previewMode: PreviewMode = .visual
    @Published var prompt = ""
    @Published private(set) var status: Status?
    /// The current selection, as a UTF-16 range of `model.source()`.
    @Published var sourceSelection = NSRange(location: 0, length: 0)
    @Published private(set) var entranceStamp = Date()
    @Published var draggingItemID: UUID?
    /// The card added last animates in on its own, without the list's stagger.
    @Published private(set) var lastAddedItemID: UUID?

    private(set) var snippetID: UUID?
    private var modelBeforeProposal: TemplateBuilderModel?
    private var proposalTask: Task<Void, Never>?

    var isProposing: Bool { status == .proposing }

    func load(snippet: Snippet?, references: Set<String>) {
        snippetID = snippet?.id
        model = TemplateBuilderModel.load(from: snippet?.markdown ?? "", knownReferences: references)
        selectedItemID = nil
        entranceStamp = Date()
    }

    func add(_ kind: TemplateBuilderItemKind) {
        let id = model.append(kind)
        lastAddedItemID = id
        entranceStamp = Date()
        selectedItemID = id
        clearProposalStatus()
    }

    func update(_ id: UUID, _ change: (inout TemplateBuilderItem) -> Void) {
        model.update(id, change)
    }

    func setBlockText(_ id: UUID, _ text: String) {
        model.setBlockText(id, text)
    }

    func remove(_ id: UUID) {
        model.remove(id)
        if selectedItemID == id { selectedItemID = nil }
    }

    func move(_ id: UUID, to target: UUID) {
        model.move(id, to: target)
    }

    func move(_ id: UUID, by offset: Int) {
        model.move(id, by: offset)
    }

    func toggleSelection(_ id: UUID) {
        selectedItemID = selectedItemID == id ? nil : id
    }

    /// Make Field: the selected plain text becomes a text field.
    func makeField(fromSourceRange range: NSRange) {
        guard let id = model.makeField(fromSourceRange: range) else {
            status = .message("Select plain text, not a field, to make a field.")
            return
        }
        lastAddedItemID = id
        entranceStamp = Date()
        selectedItemID = id
        sourceSelection = NSRange(location: 0, length: 0)
        clearProposalStatus()
    }

    // MARK: Propose Fields

    func propose(profileKeys: [String], allowsAI: Bool) {
        let description = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !description.isEmpty else { return }
        guard allowsAI else {
            status = .message("Writing commands & templates is off in Settings → AI.")
            return
        }
        let availability = AppleFoundationModelAuthoringService.availability()
        guard availability.isAvailable else {
            status = .message(availability.message)
            return
        }
        proposalTask?.cancel()
        status = .proposing
        let references = model.knownReferences
        proposalTask = Task { [weak self] in
            // The on-device model sometimes returns a template that doesn't validate, so a
            // failed proposal is retried once before the error is shown.
            var lastError: String?
            for _ in 0..<2 {
                let result = await AppleFoundationModelAuthoringService.templateProposal(description: description, profileKeys: profileKeys)
                guard let self, !Task.isCancelled else { return }
                switch result {
                case let .blocked(message):
                    self.status = .message(message)
                    return
                case let .ready(proposal):
                    do {
                        var proposed = try TemplateBuilderModel.model(from: proposal)
                        proposed.knownReferences = references
                        self.modelBeforeProposal = self.model
                        self.model = proposed
                        self.selectedItemID = nil
                        self.entranceStamp = Date()
                        self.status = .proposed
                        return
                    } catch {
                        lastError = error.localizedDescription
                    }
                }
            }
            guard let self, !Task.isCancelled else { return }
            self.status = .message(lastError ?? "The on-device model couldn’t propose fields.")
        }
    }

    func cancelProposal() {
        proposalTask?.cancel()
        proposalTask = nil
        if status == .proposing { status = nil }
    }

    func undoProposal() {
        guard let previous = modelBeforeProposal else { return }
        model = previous
        modelBeforeProposal = nil
        selectedItemID = nil
        status = nil
        entranceStamp = Date()
    }

    func dismissStatus() {
        status = nil
    }

    private func clearProposalStatus() {
        if case .message = status { status = nil }
    }
}

/// Template Builder (C2, A2): build fields visually; Janus writes the template syntax.
struct TemplateBuilderSheet: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.janusSheetClose) private var close
    @StateObject private var session = TemplateBuilderSession()
    @State private var paletteHeight: CGFloat = 0

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
        let validation = session.model.validate()
        let snippet = store.templateBuilderSnippet
        let blocker = store.templateBuilderSaveBlocker(for: snippet)

        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(
                systemImage: "plus.square",
                title: "Template Builder",
                subtitle: "Build fields visually — Janus writes the template syntax for you.",
                theme: theme
            )

            promptRow(theme: theme)
            if let status = session.status {
                statusRow(status, theme: theme)
            }

            HStack(alignment: .top, spacing: 14) {
                palette(theme: theme)
                fieldsColumn(theme: theme)
                previewColumn(theme: theme)
            }
            .frame(height: max(paletteHeight, theme.s(300)))
            .padding(.horizontal, 22)
            .padding(.bottom, 16)

            SheetFooter(theme: theme) {
                footerStatus(validation: validation, blocker: blocker, theme: theme)
                Spacer(minLength: 8)
                CaptureFooterButton(title: "Cancel", kind: .secondary, theme: theme) {
                    session.cancelProposal()
                    close()
                }
                .keyboardShortcut(.cancelAction)
                CaptureFooterButton(title: "Save Template", kind: .primary, theme: theme) {
                    save()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!validation.isValid || blocker != nil || session.isProposing)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Template Builder")
        .onAppear {
            session.load(snippet: snippet, references: store.captureReferences(for: snippet))
        }
        .onDisappear { session.cancelProposal() }
    }

    // MARK: Prompt

    private func promptRow(theme: JanusTheme) -> some View {
        let settings = store.library.manifest.settings.onDeviceAI
        let availability = AppleFoundationModelAuthoringService.availability()
        return HStack(spacing: 10) {
            HStack(spacing: 10) {
                Text("✦")
                    .janusFont(theme, .m, .bold)
                    .foregroundStyle(theme.accent)
                    .accessibilityHidden(true)
                TextField(
                    "",
                    text: $session.prompt,
                    prompt: Text("Describe a template in plain language…").foregroundStyle(theme.faint)
                )
                .textFieldStyle(.plain)
                .font(theme.font(.m))
                .lineLimit(1)
                .onSubmit { propose() }
                .accessibilityLabel("Describe a template")
            }
            .padding(.horizontal, 15)
            .frame(height: theme.s(42))
            .frame(maxWidth: .infinity)
            .janusSurface(theme.field, cornerRadius: 14, border: theme.line)

            Button {
                propose()
            } label: {
                HStack(spacing: 8) {
                    if session.isProposing {
                        ProgressView()
                            .controlSize(.small)
                            .tint(theme.onAccent)
                    }
                    Text("Propose Fields")
                }
            }
            .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .m, weight: .emphasized, horizontalPadding: 18, verticalPadding: 9))
            .disabled(session.prompt.trimmingCharacters(in: .whitespaces).isEmpty || session.isProposing)
            .help(settings.writingCommandsEnabled
                ? (availability.isAvailable ? "Propose fields on device. Review them before saving." : availability.message)
                : "Writing commands & templates is off in Settings → AI.")
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 14)
    }

    private func statusRow(_ status: TemplateBuilderSession.Status, theme: JanusTheme) -> some View {
        HStack(spacing: 10) {
            switch status {
            case .proposing:
                ProgressView()
                    .controlSize(.mini)
                Text("✦ Proposing fields on device…")
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.muted)
                Button("Cancel") { session.cancelProposal() }
                    .buttonStyle(.plain)
                    .janusFont(theme, .xs, .emphasized)
                    .foregroundStyle(theme.accent)
            case .proposed:
                Text("✦ Proposed from your description. Review every field before saving.")
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.muted)
                    .lineLimit(1)
                Button("Undo") { session.undoProposal() }
                    .buttonStyle(.plain)
                    .janusFont(theme, .xs, .emphasized)
                    .foregroundStyle(theme.accent)
            case let .message(message):
                Text(message)
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.warn)
                    .lineLimit(2)
                Button("Dismiss") { session.dismissStatus() }
                    .buttonStyle(.plain)
                    .janusFont(theme, .xs, .emphasized)
                    .foregroundStyle(theme.accent)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 26)
        .padding(.top, -4)
        .padding(.bottom, 10)
    }

    // MARK: Palette

    private func palette(theme: JanusTheme) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                SheetSectionLabel(text: "Add field", theme: theme)
                    .padding(.top, 2)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                ForEach(TemplateBuilderItemKind.allCases, id: \.self) { kind in
                    PaletteRow(kind: kind, theme: theme) {
                        withAnimation(.janus(0.3)) {
                            session.add(kind)
                        }
                    }
                }
            }
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: BuilderPaletteHeightKey.self, value: proxy.size.height)
                }
            }
        }
        .scrollIndicators(.never)
        .frame(width: theme.s(190))
        .onPreferenceChange(BuilderPaletteHeightKey.self) { height in
            if abs(height - paletteHeight) > 0.5 { paletteHeight = height }
        }
    }

    // MARK: Fields

    private func fieldsColumn(theme: JanusTheme) -> some View {
        let items = session.model.orderedItems
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SheetSectionLabel(text: "Fields", theme: theme)
                Spacer(minLength: 8)
                Text("Drag to reorder")
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .lineLimit(1)
            }
            .padding(.top, 2)
            .padding(.horizontal, 4)
            .padding(.bottom, 4)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if items.isEmpty {
                            Text("No fields yet. Add one from the list, describe a template above, or select text in the preview and choose Make Field.")
                                .janusFont(theme, .s, lineHeight: 1.45)
                                .foregroundStyle(theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            BuilderFieldCard(
                                item: item,
                                isOpen: session.selectedItemID == item.id,
                                session: session,
                                profileKeys: profileKeys,
                                snippets: nestableSnippets,
                                theme: theme
                            )
                            .id(item.id)
                            .janusEntrance(.healthRow, index: item.id == session.lastAddedItemID ? 0 : index, stamp: session.entranceStamp)
                            .onDrop(of: [.text], delegate: BuilderFieldDropDelegate(targetID: item.id, session: session))
                        }
                    }
                    .padding(.bottom, 2)
                }
                .scrollIndicators(.automatic)
                .onChange(of: session.selectedItemID) { _, id in
                    guard let id else { return }
                    withAnimation(.janus(0.3)) {
                        proxy.scrollTo(id)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: Preview

    private func previewColumn(theme: JanusTheme) -> some View {
        let hasSelection = session.sourceSelection.length > 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                CapsuleSegmented(
                    options: [
                        SegmentOption(value: TemplateBuilderSession.PreviewMode.visual, label: "Visual"),
                        SegmentOption(value: TemplateBuilderSession.PreviewMode.source, label: "Source")
                    ],
                    selection: Binding(
                        get: { session.previewMode },
                        set: { session.previewMode = $0; session.sourceSelection = NSRange(location: 0, length: 0) }
                    ),
                    theme: theme,
                    accessibilityLabel: "Preview"
                )
                Spacer(minLength: 0)
            }

            ZStack(alignment: .bottomTrailing) {
                Group {
                    if session.previewMode == .visual {
                        visualPreview(theme: theme)
                    } else {
                        sourcePreview(theme: theme)
                    }
                }
                if hasSelection {
                    Button("Make Field") {
                        withAnimation(.janus(0.3)) {
                            session.makeField(fromSourceRange: session.sourceSelection)
                        }
                    }
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .s, weight: .emphasized, horizontalPadding: 14, verticalPadding: 7))
                    .help("Turn the selected text into a field")
                    .padding(12)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .animation(.easeOut(duration: 0.15), value: hasSelection)
        }
        .frame(width: theme.s(340))
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func visualPreview(theme: JanusTheme) -> some View {
        let mapped = session.model.mappedPreviewSegments()
        return SelectablePreviewText(
            segments: mapped,
            theme: theme,
            selection: $session.sourceSelection
        )
        .padding(.vertical, 17)
        .padding(.horizontal, 19)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .janusSurface(theme.tint, cornerRadius: 16, border: theme.tintLine)
        .accessibilityLabel("Visual preview")
    }

    private func sourcePreview(theme: JanusTheme) -> some View {
        TemplateSourceTextView(
            text: session.model.source(),
            theme: theme,
            selection: $session.sourceSelection
        )
        .padding(.vertical, 17)
        .padding(.leading, 19)
        .padding(.trailing, 13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .janusSurface(theme.field, cornerRadius: 16, border: theme.line)
        .accessibilityLabel("Template source")
    }

    // MARK: Footer

    private func footerStatus(validation: TemplateBuilderValidation, blocker: String?, theme: JanusTheme) -> some View {
        let isValid = validation.isValid && blocker == nil
        let count = validation.fieldCount
        let text = blocker
            ?? validation.issues.first
            ?? "Template valid · \(count) \(count == 1 ? "field" : "fields") · parsed by the Janus template engine"
        return HStack(spacing: 8) {
            Circle()
                .fill(isValid ? theme.ok : theme.bad)
                .frame(width: 8, height: 8)
            Text(text)
                .janusFont(theme, .xs)
                .foregroundStyle(theme.muted)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Helpers

    private var profileKeys: [String] {
        var keys = store.profileVariableKeys
        for item in session.model.orderedItems {
            if let key = item.field.profileDefaultKey, !keys.contains(key) { keys.append(key) }
        }
        return keys.isEmpty ? ["name", "email", "company", "project", "phone"] : keys
    }

    private var nestableSnippets: [(title: String, trigger: String)] {
        let prefix = store.library.manifest.settings.defaultPrefix
        return store.library.snippets
            .filter { $0.id != session.snippetID && $0.action == nil && $0.insertionMode != .action }
            .compactMap { snippet in
                guard let trigger = snippet.triggers.first(where: { $0.kind != .regex }) else { return nil }
                return (snippet.title, CompiledSnippetMatcher.effectiveTrigger(trigger, defaultPrefix: prefix))
            }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private func propose() {
        session.propose(
            profileKeys: store.profileVariableKeys,
            allowsAI: store.library.manifest.settings.onDeviceAI.writingCommandsEnabled
        )
    }

    private func save() {
        guard session.model.validate().isValid else { return }
        if store.saveTemplate(markdown: session.model.source(), snippetID: session.snippetID) != nil {
            close()
        }
    }
}

private struct BuilderPaletteHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// MARK: - Palette row

private struct PaletteRow: View {
    var kind: TemplateBuilderItemKind
    var theme: JanusTheme
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(kind.glyph)
                    .janusFont(theme, .s, .heavy)
                    .foregroundStyle(theme.accent)
                    .frame(width: theme.s(26), height: theme.s(26))
                    .background(theme.tint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(kind.label)
                    .janusFont(theme, .s)
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                    .fixedSize()
                Spacer(minLength: 0)
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .background(isHovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Add a \(kind.label.lowercased()) field")
        .accessibilityLabel("Add \(kind.label)")
    }
}

// MARK: - Field card

private struct BuilderFieldCard: View {
    var item: TemplateBuilderItem
    var isOpen: Bool
    @ObservedObject var session: TemplateBuilderSession
    var profileKeys: [String]
    var snippets: [(title: String, trigger: String)]
    var theme: JanusTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if isOpen {
                properties
                    .transition(.opacity)
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isOpen ? theme.tint : theme.surface)
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isOpen ? theme.tintLine : .clear, lineWidth: 1)
        }
        .contextMenu {
            Button("Move Up") { withAnimation(.janus(0.3)) { session.move(item.id, by: -1) } }
            Button("Move Down") { withAnimation(.janus(0.3)) { session.move(item.id, by: 1) } }
            Divider()
            Button("Remove Field", role: .destructive) { withAnimation(.janus(0.3)) { session.remove(item.id) } }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("⋮⋮")
                .janusFont(theme, .s)
                .tracking(-2)
                .foregroundStyle(theme.faint)
                .fixedSize()
                .accessibilityHidden(true)
            Text(item.displayToken)
                .janusFont(theme, .s, .emphasized, mono: true)
                .foregroundStyle(theme.accent)
                .lineLimit(1)
                .fixedSize()
            Text(item.displayLabel)
                .janusFont(theme, .s)
                .foregroundStyle(theme.text)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(item.kind.label)
                .janusFont(theme, .xs, .emphasized)
                .foregroundStyle(theme.muted)
                .lineLimit(1)
                .fixedSize()
                .padding(.vertical, 3)
                .padding(.horizontal, 9)
                .background(theme.seg, in: Capsule(style: .continuous))
            if item.field.isRequired, item.kind.isFormField {
                Circle()
                    .fill(theme.bad)
                    .frame(width: 7, height: 7)
                    .help("Required")
                    .accessibilityLabel("Required")
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 13)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.janus(0.3)) {
                session.toggleSelection(item.id)
            }
        }
        .onDrag {
            session.draggingItemID = item.id
            return NSItemProvider(object: item.id.uuidString as NSString)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(isOpen ? "Collapses the field's properties" : "Shows the field's properties")
        .accessibilityAction {
            withAnimation(.janus(0.3)) {
                session.toggleSelection(item.id)
            }
        }
        .accessibilityAction(named: "Move Up") { session.move(item.id, by: -1) }
        .accessibilityAction(named: "Move Down") { session.move(item.id, by: 1) }
        .accessibilityAction(named: "Remove Field") { session.remove(item.id) }
    }

    @ViewBuilder
    private var properties: some View {
        VStack(alignment: .leading, spacing: 0) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], alignment: .leading, spacing: 8) {
                propertyCells
            }
            .padding(.horizontal, 13)
            .padding(.bottom, 13)

            if item.kind == .dropdown {
                OptionChips(item: item, session: session, theme: theme)
                    .padding(.horizontal, 13)
                    .padding(.bottom, 13)
                    .padding(.top, -1)
            }
        }
    }

    @ViewBuilder
    private var propertyCells: some View {
        switch item.kind {
        case .text, .paragraph:
            labelCell
            defaultTextCell
            validationCell
            helpCell
        case .dropdown:
            labelCell
            PropertyCell(title: "Default", theme: theme) {
                PropertyMenu(
                    title: item.field.defaultValue.flatMap { $0.isEmpty ? nil : $0 } ?? "None",
                    theme: theme,
                    accessibilityLabel: "Default choice"
                ) {
                    Button("None") { session.update(item.id) { $0.field.defaultValue = nil } }
                    Divider()
                    ForEach(item.field.options, id: \.self) { option in
                        Button(option) { session.update(item.id) { $0.field.defaultValue = option } }
                    }
                }
            }
            PropertyCell(title: "Choose", theme: theme) {
                PropertyMenu(title: item.allowsMultipleSelection ? "Several" : "One", theme: theme, accessibilityLabel: "How many choices") {
                    Button("One") { session.update(item.id) { $0.allowsMultipleSelection = false } }
                    Button("Several") { session.update(item.id) { $0.allowsMultipleSelection = true } }
                }
            }
            helpCell
        case .checkbox:
            labelCell
            helpCell
            PropertyCell(title: "Text when on", theme: theme) {
                PropertyTextInput(text: binding(\.field.checkedText), placeholder: "Inserted when checked", theme: theme)
            }
            PropertyCell(title: "Text when off", theme: theme) {
                PropertyTextInput(text: binding(\.field.uncheckedText), placeholder: "Inserted when unchecked", theme: theme)
            }
        case .date:
            labelCell
            PropertyCell(title: "Default", theme: theme) {
                CommittedTextInput(
                    value: TemplateBuilderPropertyText.dateDefaultDescription(item.field.defaultValue),
                    placeholder: "Today",
                    theme: theme
                ) { text in
                    session.update(item.id) { $0.field.defaultValue = TemplateBuilderPropertyText.dateDefaultValue(from: text) }
                }
            }
            PropertyCell(title: "Format", theme: theme) {
                PropertyTextInput(text: binding(\.field.format), placeholder: "MMM d", theme: theme)
            }
            validationCell
        case .optionalSection:
            labelCell
            PropertyCell(title: "Show when", theme: theme) {
                PropertyStaticValue(text: "Checked", theme: theme)
            }
            containsCell
            PropertyCell(title: "Default", theme: theme) {
                PropertyMenu(title: item.field.defaultValue?.lowercased() == "on" ? "On" : "Off", theme: theme, accessibilityLabel: "Default") {
                    Button("On") { session.update(item.id) { $0.field.defaultValue = "on" } }
                    Button("Off") { session.update(item.id) { $0.field.defaultValue = nil } }
                }
            }
        case .repeatSection:
            PropertyCell(title: "Repeat", theme: theme) {
                PropertyTextInput(text: expressionBinding, placeholder: "3, or a list field", theme: theme, mono: true)
            }
            PropertyCell(title: "As", theme: theme) {
                PropertyTextInput(
                    text: Binding(get: { item.repeatVariable }, set: { value in session.update(item.id) { $0.repeatVariable = value } }),
                    placeholder: "item",
                    theme: theme,
                    mono: true
                )
            }
            containsCell
        case .condition:
            PropertyCell(title: "Show when", theme: theme) {
                PropertyTextInput(text: expressionBinding, placeholder: "urgent == \"true\"", theme: theme, mono: true)
            }
            containsCell
        case .formula:
            PropertyCell(title: "Formula", theme: theme) {
                PropertyTextInput(text: expressionBinding, placeholder: "amount * 2", theme: theme, mono: true)
            }
        case .nestedSnippet:
            PropertyCell(title: "Snippet", theme: theme) {
                PropertyMenu(title: item.nestedTrigger.isEmpty ? "Choose…" : item.nestedTrigger, theme: theme, accessibilityLabel: "Nested snippet") {
                    ForEach(snippets, id: \.trigger) { snippet in
                        Button("\(snippet.title)  \(snippet.trigger)") {
                            session.update(item.id) { $0.nestedTrigger = snippet.trigger }
                        }
                    }
                }
            }
        }
    }

    private var labelCell: some View {
        PropertyCell(title: "Label", theme: theme) {
            PropertyTextInput(
                text: Binding(get: { item.field.label }, set: { value in session.update(item.id) { $0.field.label = value } }),
                placeholder: "Label",
                theme: theme
            )
        }
    }

    private var helpCell: some View {
        PropertyCell(title: "Help text", theme: theme) {
            PropertyTextInput(text: binding(\.field.helpText), placeholder: "Shown under the field", theme: theme)
        }
    }

    private var validationCell: some View {
        PropertyCell(title: "Validation", theme: theme) {
            CommittedTextInput(
                value: TemplateBuilderPropertyText.validationDescription(for: item.formField),
                placeholder: "None",
                theme: theme
            ) { text in
                session.update(item.id) { item in
                    var field = item.formField
                    TemplateBuilderPropertyText.applyValidation(text, to: &field)
                    item.field.isRequired = field.isRequired
                    item.field.maxLength = field.maxLength
                    item.field.minimum = field.minimum
                    item.field.pattern = field.pattern
                }
            }
            .help("For example: Required · max 60, Not in the past, or pattern [A-Z]+")
        }
    }

    private var defaultTextCell: some View {
        PropertyCell(title: "Default", theme: theme) {
            HStack(spacing: 6) {
                if let key = item.field.profileDefaultKey {
                    HStack(spacing: 6) {
                        Text("From profile · \(key)")
                            .janusFont(theme, .s)
                            .foregroundStyle(theme.info)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 0)
                        Button {
                            session.update(item.id) { $0.field.defaultValue = nil }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(theme.faint)
                        }
                        .buttonStyle(.plain)
                        .help("Clear the profile default")
                        .accessibilityLabel("Clear the profile default")
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 11)
                    .frame(maxWidth: .infinity)
                    .janusSurface(theme.field, cornerRadius: 9, border: theme.line)
                } else {
                    PropertyTextInput(text: binding(\.field.defaultValue), placeholder: "None", theme: theme)
                }
                Menu {
                    ForEach(profileKeys, id: \.self) { key in
                        Button("profile.\(key)") {
                            session.update(item.id) { $0.field.defaultValue = "profile.\(key)" }
                        }
                    }
                } label: {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.accent)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("From profile")
                .accessibilityLabel("Default from profile")
            }
        }
    }

    @ViewBuilder
    private var containsCell: some View {
        if let text = session.model.blockText(item.id) {
            PropertyCell(title: "Text", theme: theme) {
                PropertyTextInput(
                    text: Binding(get: { text }, set: { value in session.setBlockText(item.id, value) }),
                    placeholder: "Text inside the section",
                    theme: theme
                )
            }
        } else {
            PropertyCell(title: "Contains", theme: theme) {
                PropertyStaticValue(text: session.model.containedTokens(item.id).joined(separator: ", "), theme: theme, mono: true)
            }
        }
    }

    private var expressionBinding: Binding<String> {
        Binding(get: { item.expression }, set: { value in session.update(item.id) { $0.expression = value } })
    }

    private func binding(_ keyPath: WritableKeyPath<TemplateBuilderItem, String?>) -> Binding<String> {
        Binding(
            get: { item[keyPath: keyPath] ?? "" },
            set: { value in session.update(item.id) { $0[keyPath: keyPath] = value.isEmpty ? nil : value } }
        )
    }
}

private struct BuilderFieldDropDelegate: DropDelegate {
    var targetID: UUID
    var session: TemplateBuilderSession

    @MainActor
    func dropEntered(info: DropInfo) {
        guard let dragging = session.draggingItemID, dragging != targetID else { return }
        withAnimation(.janus(0.25)) {
            session.move(dragging, to: targetID)
        }
    }

    @MainActor
    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    @MainActor
    func performDrop(info: DropInfo) -> Bool {
        session.draggingItemID = nil
        return true
    }

    @MainActor
    func dropExited(info: DropInfo) {}
}

// MARK: - Property inputs

private struct PropertyCell<Content: View>: View {
    var title: String
    var theme: JanusTheme
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .janusFont(theme, .xs, .emphasized)
                .foregroundStyle(theme.faint)
                .lineLimit(1)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PropertyTextInput: View {
    @Binding var text: String
    var placeholder: String
    var theme: JanusTheme
    var mono = false

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(theme.faint))
            .textFieldStyle(.plain)
            .font(theme.font(.s, mono: mono))
            .lineLimit(1)
            .padding(.vertical, 8)
            .padding(.horizontal, 11)
            .janusSurface(theme.field, cornerRadius: 9, border: theme.line)
            .accessibilityLabel(placeholder)
    }
}

/// An input whose text is parsed when editing ends (Return or focus leaves), so partial
/// text like "Required · m" isn't rewritten while typing.
private struct CommittedTextInput: View {
    var value: String
    var placeholder: String
    var theme: JanusTheme
    var onCommit: (String) -> Void
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(theme.faint))
            .textFieldStyle(.plain)
            .font(theme.font(.s))
            .lineLimit(1)
            .focused($isFocused)
            .padding(.vertical, 8)
            .padding(.horizontal, 11)
            .janusSurface(theme.field, cornerRadius: 9, border: theme.line)
            .onAppear { text = value }
            .onChange(of: value) { _, newValue in
                if !isFocused { text = newValue }
            }
            .onChange(of: isFocused) { _, focused in
                if !focused { commit() }
            }
            .onSubmit(commit)
            .accessibilityLabel(placeholder)
    }

    private func commit() {
        guard text != value else { return }
        onCommit(text)
    }
}

private struct PropertyStaticValue: View {
    var text: String
    var theme: JanusTheme
    var mono = false

    var body: some View {
        Text(text.isEmpty ? " " : text)
            .janusFont(theme, .s, mono: mono)
            .foregroundStyle(theme.muted)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.vertical, 8)
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .janusSurface(theme.field, cornerRadius: 9, border: theme.line)
    }
}

private struct PropertyMenu<Items: View>: View {
    var title: String
    var theme: JanusTheme
    var accessibilityLabel: String
    @ViewBuilder var items: Items

    var body: some View {
        Menu {
            items
        } label: {
            HStack(spacing: 6) {
                Text(title)
                    .janusFont(theme, .s)
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Text("▾")
                    .janusFont(theme, .s)
                    .foregroundStyle(theme.faint)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity)
            .janusSurface(theme.field, cornerRadius: 9, border: theme.line)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// Dropdown options: tinted chips and "+ Option".
private struct OptionChips: View {
    var item: TemplateBuilderItem
    @ObservedObject var session: TemplateBuilderSession
    var theme: JanusTheme
    @State private var isAdding = false
    @State private var newOption = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        FlowLayout(spacing: 6, rowSpacing: 6) {
            ForEach(item.field.options, id: \.self) { option in
                Text(option)
                    .janusFont(theme, .s, .semibold)
                    .foregroundStyle(theme.accent)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.vertical, 4)
                    .padding(.horizontal, 11)
                    .background(theme.tint, in: Capsule(style: .continuous))
                    .contextMenu {
                        Button("Remove Option", role: .destructive) {
                            session.update(item.id) { $0.field.options.removeAll { $0 == option } }
                        }
                    }
                    .accessibilityAction(named: "Remove Option") {
                        session.update(item.id) { $0.field.options.removeAll { $0 == option } }
                    }
            }
            if isAdding {
                TextField("", text: $newOption, prompt: Text("Option").foregroundStyle(theme.faint))
                    .textFieldStyle(.plain)
                    .font(theme.font(.s))
                    .focused($isFocused)
                    .frame(width: theme.s(110))
                    .padding(.vertical, 4)
                    .padding(.horizontal, 11)
                    .background(Capsule(style: .continuous).strokeBorder(theme.tintLine, lineWidth: 1))
                    .onSubmit(commit)
                    .onAppear { isFocused = true }
                    .onChange(of: isFocused) { _, focused in
                        if !focused { commit() }
                    }
                    .accessibilityLabel("New option")
            } else {
                Button("+ Option") {
                    isAdding = true
                }
                .buttonStyle(.plain)
                .janusFont(theme, .xs, .emphasized)
                .foregroundStyle(theme.text)
                .lineLimit(1)
                .fixedSize()
                .padding(.vertical, 5)
                .padding(.horizontal, 12)
                .background(Capsule(style: .continuous).strokeBorder(theme.line, lineWidth: 1))
                .contentShape(Capsule(style: .continuous))
            }
        }
    }

    private func commit() {
        let value = newOption.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: " ")
        if !value.isEmpty, !item.field.options.contains(value) {
            session.update(item.id) { $0.field.options.append(value) }
        }
        newOption = ""
        isAdding = false
    }
}

// MARK: - Preview text views

/// The Visual preview: text, token pills, and markers drawn like `InlineRunsText`, but
/// selectable, so selected plain text can become a field. The selection is reported as a
/// range of the template source.
private struct SelectablePreviewText: NSViewRepresentable {
    var segments: [TemplateBuilderMappedSegment]
    var theme: JanusTheme
    @Binding var selection: NSRange

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let storage = NSTextStorage()
        let layoutManager = InlineRunsLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        let textView = NSTextView(frame: .zero, textContainer: container)
        configure(textView)
        textView.delegate = context.coordinator
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.documentView = textView
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.minSize = .zero
        textView.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        context.coordinator.selection = $selection
        let built = attributedString()
        context.coordinator.map = built.map
        if textView.textStorage?.isEqual(to: built.string) != true {
            // Decorations are new objects on every build, so storage can differ only in
            // attributes; keep the selection then, and reset it only when the text changed.
            let keepsSelection = textView.string == built.string.string
            let previousSelection = textView.selectedRange()
            context.coordinator.isUpdating = true
            textView.textStorage?.setAttributedString(built.string)
            textView.setSelectedRange(keepsSelection ? previousSelection : NSRange(location: 0, length: 0))
            context.coordinator.isUpdating = false
        }
        textView.setAccessibilityLabel(built.string.string)
    }

    private func configure(_ textView: NSTextView) {
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.selectedTextAttributes = [.backgroundColor: NSColor(theme.accent.opacity(0.28))]
    }

    /// Mirrors `InlineRunsText`'s layout: CSS line height, half-leading, decorated spans.
    private func attributedString() -> (string: NSAttributedString, map: [(visual: NSRange, source: NSRange)]) {
        let baseSize = theme.size(.m)
        let lineHeight = (1.8 * baseSize * 64).rounded(.down) / 64
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        paragraph.lineBreakMode = .byWordWrapping
        let baseFont = JanusFonts.nsFont(size: baseSize, weight: .regular, mono: false)
        let baselineOffset = (lineHeight - (baseFont.ascender - baseFont.descender)) / 2

        let result = NSMutableAttributedString()
        var map: [(visual: NSRange, source: NSRange)] = []
        for mapped in segments {
            let run: InlineRun
            switch mapped.segment {
            case let .text(value): run = .plain(value)
            case let .token(value): run = .tokenPill(value, theme: theme)
            case let .marker(value): run = .optionalMarker(value, theme: theme)
            }
            let size = run.size ?? baseSize
            let font = JanusFonts.nsFont(size: size, weight: run.weight ?? .regular, mono: run.mono)
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor(run.color ?? theme.text),
                .paragraphStyle: paragraph,
                .baselineOffset: baselineOffset
            ]
            if run.isDecorated, !run.text.isEmpty {
                var spacer = attributes
                spacer[.kern] = run.horizontalPadding
                result.append(NSAttributedString(string: "\u{200B}", attributes: spacer))
                attributes[.janusInlineDecoration] = InlineRunDecoration(
                    fill: run.fill.map { NSColor($0) },
                    ring: run.ring.map { NSColor($0) },
                    underbar: run.underbar.map { NSColor($0) },
                    horizontalPadding: run.horizontalPadding,
                    verticalPadding: run.verticalPadding,
                    cornerRadius: run.cornerRadius,
                    ascender: font.ascender,
                    descender: font.descender
                )
                let body = NSMutableAttributedString(string: run.text, attributes: attributes)
                body.addAttribute(.kern, value: run.horizontalPadding, range: NSRange(location: body.length - 1, length: 1))
                result.append(body)
            } else {
                let start = result.length
                result.append(NSAttributedString(string: run.text, attributes: attributes))
                if let source = mapped.sourceRange, source.length == (run.text as NSString).length {
                    map.append((NSRange(location: start, length: source.length), source))
                }
            }
        }
        return (result, map)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var selection: Binding<NSRange>
        var map: [(visual: NSRange, source: NSRange)] = []
        var isUpdating = false

        init(selection: Binding<NSRange>) {
            self.selection = selection
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isUpdating, let textView = notification.object as? NSTextView else { return }
            let range = textView.selectedRange()
            // Only a selection inside one run of plain text maps back to the source.
            var sourceRange = NSRange(location: 0, length: 0)
            if range.length > 0, let entry = map.first(where: { NSLocationInRange(range.location, $0.visual) && NSMaxRange(range) <= NSMaxRange($0.visual) }) {
                sourceRange = NSRange(location: entry.source.location + range.location - entry.visual.location, length: range.length)
            }
            let binding = selection
            DispatchQueue.main.async {
                binding.wrappedValue = sourceRange
            }
        }
    }
}

/// The Source preview: the exact template text, mono `s`, line height 1.7, selectable.
private struct TemplateSourceTextView: NSViewRepresentable {
    var text: String
    var theme: JanusTheme
    @Binding var selection: NSRange

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        if let textView = scrollView.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.isRichText = false
            textView.drawsBackground = false
            textView.textContainerInset = .zero
            textView.textContainer?.lineFragmentPadding = 0
            textView.delegate = context.coordinator
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        context.coordinator.selection = $selection
        let size = theme.size(.s)
        let font = JanusFonts.nsFont(size: size, weight: .regular, mono: true)
        let lineHeight = (1.7 * size * 64).rounded(.down) / 64
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        paragraph.lineBreakMode = .byCharWrapping
        let attributed = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: NSColor(theme.text),
            .paragraphStyle: paragraph,
            .kern: JanusFonts.monoTracking(size: size),
            .baselineOffset: (lineHeight - (font.ascender - font.descender)) / 2
        ])
        textView.selectedTextAttributes = [.backgroundColor: NSColor(theme.accent.opacity(0.28))]
        if textView.textStorage?.isEqual(to: attributed) != true {
            context.coordinator.isUpdating = true
            textView.textStorage?.setAttributedString(attributed)
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            context.coordinator.isUpdating = false
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var selection: Binding<NSRange>
        var isUpdating = false

        init(selection: Binding<NSRange>) {
            self.selection = selection
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isUpdating, let textView = notification.object as? NSTextView else { return }
            let range = textView.selectedRange()
            let binding = selection
            DispatchQueue.main.async {
                binding.wrappedValue = range
            }
        }
    }
}
