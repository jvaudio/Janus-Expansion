import AppKit
import JanusCore
import SwiftUI

/// Fill-in form: pick a profile, fill the values, and review the live preview before inserting.
struct ExpansionFormView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    /// The request on screen, kept while the sheet fades out after Insert or Cancel.
    @State private var shownRequest: PendingExpansionForm?

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
        let pending = store.expansionService.pendingFormRequest

        VStack(spacing: 0) {
            if let request = pending ?? shownRequest {
                FillInFormContent(request: request, store: store, theme: theme)
                    // A new request starts a fresh form.
                    .id(request.id)
            } else {
                SheetHeader(systemImage: "pencil", title: "No Fill-In", subtitle: "There is no pending fill-in snippet.", theme: theme)
                    .padding(.bottom, 8)
            }
        }
        .onboardingAnchor(.editor)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Fill-in form")
        .onAppear { shownRequest = pending }
        .onChange(of: pending?.id) { _, _ in
            if let pending { shownRequest = pending }
        }
    }
}

private struct FillInFormContent: View {
    @EnvironmentObject private var store: JanusStore
    @StateObject private var model: FillInFormModel
    @ObservedObject private var profiles: ProfileStore
    var theme: JanusTheme
    @FocusState private var focusedFieldID: String?
    @State private var revealStamp = Date()
    @State private var tabMonitor = FormTabMonitor()

    init(request: PendingExpansionForm, store: JanusStore, theme: JanusTheme) {
        _model = StateObject(wrappedValue: FillInFormModel(request: request, store: store))
        _profiles = ObservedObject(wrappedValue: store.profiles)
        self.theme = theme
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                systemImage: "pencil",
                title: model.request.match.snippet.title,
                subtitle: "Pick a profile, fill the values, and review the preview before inserting.",
                theme: theme
            )

            profileRow
                .padding(.horizontal, 22)
                .padding(.bottom, 14)

            if model.showsBanner {
                extractionBanner
                    .padding(.horizontal, 22)
                    .padding(.bottom, 14)
                    .janusEntrance(.disclosure, stamp: model.bannerStamp)
                    .id(model.bannerStamp)
            }

            HuggingScrollView {
                FillInColumns(spacing: 16, leadingMinimum: 300, trailingMinimum: 280) {
                    leftColumn
                    rightColumn
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 16)
            }

            footer
        }
        .background {
            WindowProbe { tabMonitor.window = $0 }
        }
        .onAppear {
            // A trigger typed in another app opens this form; bring Janus forward to show it.
            if !NSApp.isActive {
                NSApp.activate(ignoringOtherApps: true)
            }
            model.start()
            focusFirstField()
            tabMonitor.start { backwards in
                moveFocus(backwards: backwards)
            }
        }
        .onDisappear {
            tabMonitor.stop()
        }
    }

    // MARK: Profile row

    private var profileRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                profileLabel
                profileChips
                Spacer(minLength: 0)
                fillFromSelectionButton
            }
            VStack(alignment: .leading, spacing: 8) {
                FlowLayout(spacing: 8, rowSpacing: 8) {
                    profileLabel
                    profileChips
                }
                fillFromSelectionButton
            }
        }
    }

    private var profileLabel: some View {
        Text("Profile")
            .janusFont(theme, .xs, .emphasized)
            .foregroundStyle(theme.faint)
            .lineLimit(1)
            .fixedSize()
            .padding(.trailing, 4)
    }

    @ViewBuilder
    private var profileChips: some View {
        ForEach(profiles.profiles) { profile in
            ProfileChip(profile: profile, isSelected: profile.id == model.selectedProfileID, theme: theme) {
                withAnimation(.easeOut(duration: 0.15)) {
                    model.selectProfile(profile.id)
                }
            }
            .help(profile.subtitle.isEmpty ? profile.name : profile.subtitle)
        }
    }

    private var fillFromSelectionButton: some View {
        Button("✦ Fill from Selection") {
            withAnimation(.janus(0.3)) {
                model.fillFromSelection()
            }
        }
        .buttonStyle(TintPillButtonStyle(theme: theme))
        .help("Propose values from the text selected in \(model.appName)")
        .accessibilityLabel("Fill from Selection")
    }

    // MARK: Extraction banner

    private var extractionBanner: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                bannerTitle
                    .janusFont(theme, .s, .emphasized)
                    .fixedSize(horizontal: false, vertical: true)
                if let extraction = model.extraction {
                    InlineRunsText(
                        runs: quoteRuns(extraction),
                        baseSize: theme.size(.s),
                        baseColor: theme.muted,
                        lineHeight: 1.55
                    )
                    .padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(model.extraction == nil || model.proposedCount == 0 ? "Dismiss" : "Undo") {
                withAnimation(.janus(0.3)) {
                    model.undoExtraction()
                }
            }
            .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 7))
            .help("Clear the values proposed from your selection")
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .janusSurface(theme.tint, cornerRadius: 12, border: theme.tintLine)
        .accessibilityElement(children: .contain)
    }

    private var bannerTitle: Text {
        if let message = model.selectionMessage {
            return Text("✦ No selection to read. ").foregroundStyle(theme.accent) + Text(message)
        }
        let count = model.proposedCount
        let choiceCount = model.extraction?.choices.count ?? 0
        let lead: String
        let tail: String
        switch (count, choiceCount) {
        case (0, 0):
            lead = model.isAssisting ? "✦ Reading your selection…" : "✦ No values found in your selection."
            tail = model.isAssisting ? "" : " Fill the fields yourself."
        case (0, _):
            lead = "✦ Your selection has more than one match."
            tail = " Pick one under the field."
        default:
            lead = count == 1 ? "✦ 1 value proposed from your selection." : "✦ \(count) values proposed from your selection."
            tail = choiceCount > 0
                ? " Check the highlighted fields, and pick where it found more than one."
                : " Check the highlighted fields."
        }
        if model.isAssisting, count + choiceCount > 0 {
            return Text(lead).foregroundStyle(theme.accent) + Text(" Checking names and topics on this Mac…").foregroundStyle(theme.text)
        }
        return Text(lead).foregroundStyle(theme.accent) + Text(tail).foregroundStyle(theme.text)
    }

    private func quoteRuns(_ extraction: SelectionExtractionResult) -> [InlineRun] {
        var highlights = extraction.highlightSpans
        for candidates in extraction.choices.values {
            highlights += candidates.map(\.highlightSpan)
        }
        let unique = Array(Set(highlights)).sorted { $0.location < $1.location }
        // Overlapping spans would double-highlight; keep the first of any overlap.
        var spans: [SelectionSpan] = []
        for span in unique where !spans.contains(where: { $0.overlaps(span) }) {
            spans.append(span)
        }
        let segments = EvidenceExcerpt.segments(selection: extraction.selection, highlights: spans)
        var runs: [InlineRun] = [.plain("“")]
        runs += segments.map { $0.isEvidence ? .evidence($0.text, theme: theme) : .plain($0.text) }
        runs.append(.plain("”"))
        return runs
    }

    // MARK: Columns

    private var valueFields: [FormFieldDefinition] {
        model.fields.filter { field in
            field.parentSectionID == nil && field.kind != .checkbox && field.kind != .optionalSection
        }
    }

    private var includeFields: [FormFieldDefinition] {
        model.fields.filter { field in
            field.parentSectionID == nil && (field.kind == .checkbox || field.kind == .optionalSection)
        }
    }

    /// Sections that are on and hold visible fields, in form order.
    private var openSections: [(section: FormFieldDefinition, children: [FormFieldDefinition])] {
        model.fields.compactMap { section in
            guard section.kind == .optionalSection, model.isVisible(section), model.value(for: section) == "true" else { return nil }
            let children = model.fields.filter { $0.parentSectionID == section.id }
            return children.isEmpty ? nil : (section, children)
        }
    }

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(valueFields) { field in
                fieldBlock(field)
            }

            if !includeFields.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Include")
                        .janusFont(theme, .xs, .emphasized)
                        .foregroundStyle(theme.muted)
                        .padding(.bottom, 4)
                    ForEach(includeFields) { field in
                        checkboxRow(field)
                    }
                }
            }

            ForEach(openSections, id: \.section.id) { entry in
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(entry.children.enumerated()), id: \.element.id) { index, child in
                        if child.kind == .checkbox || child.kind == .optionalSection {
                            checkboxRow(child)
                        } else {
                            fieldBlock(
                                child,
                                helper: index == 0 ? "Shown because “\(entry.section.label)” is on" : nil,
                                inputVerticalPadding: 10
                            )
                        }
                    }
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .janusEntrance(.disclosure, stamp: revealStamp)
            }

            ForEach(model.templateErrors, id: \.self) { message in
                errorText(message)
            }

            rememberRow
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                SheetSectionLabel(text: "Live preview", theme: theme)
                Text(verbatim: model.previewText)
                    .janusFont(theme, .m, lineHeight: 1.6)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 10)
            }
            .padding(.vertical, 17)
            .padding(.horizontal, 19)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .janusSurface(theme.tint, cornerRadius: 18, border: theme.tintLine)
            .accessibilityElement(children: .combine)

            sessionRow
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Rows

    private var rememberRow: some View {
        HStack(spacing: 10) {
            JanusToggle(isOn: $model.remembersValues, theme: theme, size: .small, accessibilityLabel: "Remember non-sensitive values")
            VStack(alignment: .leading, spacing: 2) {
                Text("Remember non-sensitive values")
                    .janusFont(theme, .s, .semibold)
                Text(model.rememberSummary)
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 12)
        .overlay(alignment: .top) {
            Rectangle().fill(theme.line).frame(height: 1)
        }
    }

    private var sessionRow: some View {
        HStack(spacing: 10) {
            JanusToggle(
                isOn: Binding(
                    get: { model.sharesAcrossSnippets && model.keepsSessionValues },
                    set: { model.keepsSessionValues = $0 }
                ),
                theme: theme,
                size: .small,
                accessibilityLabel: "Keep values for this session"
            )
            .disabled(!model.sharesAcrossSnippets)
            VStack(alignment: .leading, spacing: 2) {
                Text("Keep values for this session")
                    .janusFont(theme, .s, .semibold)
                Text(model.sharesAcrossSnippets
                    ? model.sessionSummary
                    : "Turn on Share values across snippets in Settings → Profiles to reuse values.")
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .opacity(model.sharesAcrossSnippets ? 1 : 0.6)
        .padding(.vertical, 11)
        .padding(.horizontal, 14)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func checkboxRow(_ field: FormFieldDefinition) -> some View {
        JanusCheckboxRow(
            label: field.label,
            isOn: Binding(
                get: { model.value(for: field) == "true" },
                set: { isOn in
                    revealStamp = Date()
                    withAnimation(.janus(0.3)) {
                        model.setValue(isOn ? "true" : "false", for: field)
                    }
                }
            ),
            theme: theme
        )
        .help(field.helpText ?? "")
    }

    // MARK: Field blocks

    private func fieldBlock(
        _ field: FormFieldDefinition,
        helper: String? = nil,
        inputVerticalPadding: CGFloat = 11
    ) -> some View {
        let isExtracted = model.isFromSelection(field)
        let errors = model.fieldErrors[field.id] ?? []

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                (Text(field.label).foregroundStyle(theme.muted)
                    + Text(field.isRequired ? " *" : "").foregroundStyle(theme.bad))
                    .janusFont(theme, .xs, .emphasized)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let helper {
                    Text(helper)
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.faint)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let badge = badge(for: field) {
                    ValueSourceBadge(kind: badge, theme: theme)
                        .transition(.opacity)
                }
            }

            input(for: field, isExtracted: isExtracted, verticalPadding: inputVerticalPadding)

            let choices = model.choices(for: field)
            if !choices.isEmpty {
                choiceChips(choices, for: field)
            }

            if let help = field.helpText, !help.isEmpty {
                Text(help)
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ForEach(errors, id: \.self) { message in
                errorText(message)
            }
        }
        .animation(.easeOut(duration: 0.2), value: isExtracted)
    }

    private func badge(for field: FormFieldDefinition) -> ValueSourceBadgeKind? {
        switch model.layer(for: field) {
        case .captured: model.isFromSelection(field) ? .selection : nil
        case .profile: .profile
        case .session, .remembered: .remembered
        case .typed, .fieldDefault, nil: nil
        }
    }

    @ViewBuilder
    private func input(for field: FormFieldDefinition, isExtracted: Bool, verticalPadding: CGFloat) -> some View {
        switch field.kind {
        case .dropdown where field.options.count <= 4:
            CapsuleSegmented(
                options: field.options.map { SegmentOption(value: Optional($0), label: $0) },
                selection: Binding<String?>(
                    get: {
                        let value = model.value(for: field)
                        return value.isEmpty ? nil : value
                    },
                    set: { model.setValue($0 ?? "", for: field) }
                ),
                theme: theme,
                accessibilityLabel: field.label
            )
            .extractionRing(isExtracted, cornerRadius: 999, theme: theme)
        case .dropdown:
            dropdownMenu(field, isExtracted: isExtracted)
        case .multiSelect:
            multiSelect(field)
        case .date:
            let date = TemplateSyntax.date(fromISO: model.value(for: field)) ?? Calendar.current.startOfDay(for: model.openedAt)
            InlineWeekPicker(
                selection: Binding(
                    get: { date },
                    set: { model.setValue(TemplateSyntax.isoDateString($0), for: field) }
                ),
                theme: theme,
                border: isExtracted ? theme.tintLine : theme.line
            )
            // Re-align the visible week when Fill from Selection sets a date in another week.
            .id("\(field.id)-\(isExtracted ? model.value(for: field) : "")")
            .extractionRing(isExtracted, cornerRadius: 14, theme: theme)
        case .singleLine, .multiLine, .checkbox, .optionalSection:
            textInput(field, isExtracted: isExtracted, verticalPadding: verticalPadding)
        }
    }

    private func textInput(_ field: FormFieldDefinition, isExtracted: Bool, verticalPadding: CGFloat) -> some View {
        let isMultiline = field.kind == .multiLine
        let placeholder = field.placeholder.flatMap { $0.isEmpty ? nil : $0 } ?? field.label
        return TextField(
            "",
            text: Binding(
                get: { model.value(for: field) },
                set: { model.setValue($0, for: field) }
            ),
            prompt: Text(placeholder).foregroundStyle(theme.faint),
            axis: isMultiline ? .vertical : .horizontal
        )
        .textFieldStyle(.plain)
        .font(theme.font(.m))
        .lineLimit(isMultiline ? 3...8 : 1...1)
        .focused($focusedFieldID, equals: field.id)
        .padding(.vertical, verticalPadding + 1)
        .padding(.horizontal, 15)
        .janusSurface(theme.field, cornerRadius: 12, border: isExtracted ? theme.tintLine : theme.line)
        .extractionRing(isExtracted, cornerRadius: 12, theme: theme)
        .accessibilityLabel(field.label)
        .accessibilityHint(field.helpText ?? "")
    }

    private func dropdownMenu(_ field: FormFieldDefinition, isExtracted: Bool) -> some View {
        let value = model.value(for: field)
        return Menu {
            ForEach(field.options, id: \.self) { option in
                Button(option) {
                    model.setValue(option, for: field)
                }
            }
        } label: {
            HStack {
                Text(value.isEmpty ? (field.placeholder ?? "Choose…") : value)
                    .foregroundStyle(value.isEmpty ? theme.faint : theme.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.faint)
            }
            .janusFont(theme, .m)
            .padding(.vertical, 12)
            .padding(.horizontal, 15)
            .janusSurface(theme.field, cornerRadius: 12, border: isExtracted ? theme.tintLine : theme.line)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .extractionRing(isExtracted, cornerRadius: 12, theme: theme)
        .accessibilityLabel(field.label)
    }

    private func multiSelect(_ field: FormFieldDefinition) -> some View {
        let selected = Set(model.value(for: field).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        return FlowLayout(spacing: 8, rowSpacing: 8) {
            ForEach(field.options, id: \.self) { option in
                let isOn = selected.contains(option)
                Button {
                    var next = field.options.filter { selected.contains($0) }
                    if isOn {
                        next.removeAll { $0 == option }
                    } else {
                        next = field.options.filter { selected.contains($0) || $0 == option }
                    }
                    model.setValue(next.joined(separator: ", "), for: field)
                } label: {
                    Text(option)
                        .janusFont(theme, .s, .semibold)
                        .foregroundStyle(isOn ? theme.text : theme.muted)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(isOn ? theme.tint : .clear, in: Capsule(style: .continuous))
                        .overlay {
                            Capsule(style: .continuous).strokeBorder(isOn ? theme.tintLine : theme.line, lineWidth: 1)
                        }
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(HoverCapsuleButtonStyle(theme: theme, isEnabledHover: !isOn))
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(field.label)
    }

    /// Ambiguous values from the selection, offered as choices.
    private func choiceChips(_ candidates: [SelectionCandidate], for field: FormFieldDefinition) -> some View {
        let current = model.value(for: field)
        let isCaptured = model.isFromSelection(field)
        return FlowLayout(spacing: 6, rowSpacing: 6) {
            Text("From your selection:")
                .janusFont(theme, .xs, .emphasized)
                .foregroundStyle(theme.faint)
                .fixedSize()
                .padding(.trailing, 2)
            ForEach(candidates, id: \.self) { candidate in
                let isOn = isCaptured && candidate.value == current
                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        model.choose(candidate, for: field)
                    }
                } label: {
                    Text(choiceLabel(candidate, for: field))
                        .janusFont(theme, .s, .semibold)
                        .foregroundStyle(isOn ? theme.accent : theme.text)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4)
                        .background(isOn ? theme.tint : theme.surface, in: Capsule(style: .continuous))
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(HoverCapsuleButtonStyle(theme: theme, isEnabledHover: !isOn))
                .help("“\(candidate.evidence)”")
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
        }
    }

    private func choiceLabel(_ candidate: SelectionCandidate, for field: FormFieldDefinition) -> String {
        guard field.kind == .date, let date = TemplateSyntax.date(fromISO: candidate.value) else { return candidate.value }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    private func errorText(_ message: String) -> some View {
        Text(message)
            .janusFont(theme, .xs, .semibold)
            .foregroundStyle(theme.bad)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Footer

    private var footer: some View {
        SheetFooter(theme: theme) {
            Text(footerText)
                .janusFont(theme, .xs)
                .foregroundStyle(theme.muted)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            Button("Cancel") {
                store.cancelExpansionForm()
            }
            .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .m, weight: .semibold, horizontalPadding: 18, verticalPadding: 9))
            .keyboardShortcut(.cancelAction)
            Button("Insert") {
                model.submit()
            }
            .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .m, weight: .emphasized, horizontalPadding: 22, verticalPadding: 9))
            .disabled(!model.isReady)
            .animation(.easeOut(duration: 0.15), value: model.isReady)
            .keyboardShortcut(.return, modifiers: .command)
            .help(model.isReady ? "Insert  ⌘↩" : "Fill the required fields to insert")
        }
    }

    private var footerText: String {
        let request = model.request
        let hints = "⇥ next field · ⌘↩ insert"
        let app = request.focusedApplication?.processName ?? ""
        let place = app.isEmpty ? "" : " in \(app)"
        guard request.match.matchedText != "Quick Insert" else {
            return "Quick Insert\(place) · \(hints)"
        }
        let trigger = CompiledSnippetMatcher.effectiveTrigger(request.match.trigger, defaultPrefix: store.library.manifest.settings.defaultPrefix)
        return "Triggered by \(trigger)\(place) · \(hints)"
    }

    // MARK: Focus

    /// The form's text inputs in reading order: value fields, then fields in open sections.
    private var focusOrder: [String] {
        let isText: (FormFieldDefinition) -> Bool = { $0.kind == .singleLine || $0.kind == .multiLine }
        return valueFields.filter(isText).map(\.id)
            + openSections.flatMap { $0.children.filter(isText).map(\.id) }
    }

    private func focusFirstField() {
        let order = focusOrder
        let target = order.first { id in
            guard let field = model.fields.first(where: { $0.id == id }) else { return false }
            return field.isRequired && model.value(for: field).isEmpty
        } ?? order.first
        guard let target else { return }
        // After the sheet's own first-responder reset and entrance.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            focusedFieldID = target
        }
    }

    /// ⇥ / ⇧⇥ cycle through the form's fields without leaving the sheet.
    private func moveFocus(backwards: Bool) -> Bool {
        let order = focusOrder
        guard !order.isEmpty else { return false }
        guard let current = focusedFieldID, let index = order.firstIndex(of: current) else {
            focusedFieldID = backwards ? order.last : order.first
            return true
        }
        focusedFieldID = order[(index + (backwards ? order.count - 1 : 1)) % order.count]
        return true
    }
}

// MARK: - Tab handling

/// Routes ⇥ / ⇧⇥ in the form's window to the form, so focus never lands on the window
/// content behind the sheet.
@MainActor
private final class FormTabMonitor {
    weak var window: NSWindow?
    private var monitor: Any?

    func start(_ handler: @escaping @MainActor (_ backwards: Bool) -> Bool) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 48, let window = self?.window, event.window === window else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags.isDisjoint(with: [.command, .control, .option]) else { return event }
            return MainActor.assumeIsolated { handler(flags.contains(.shift)) } ? nil : event
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }
}

/// Reports the window a view is in.
private struct WindowProbe: NSViewRepresentable {
    var onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ view: ProbeView, context: Context) {
        view.onWindow = onWindow
    }

    final class ProbeView: NSView {
        var onWindow: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindow?(window)
        }
    }
}

// MARK: - Extraction ring

private extension View {
    /// A field filled by Fill from Selection: a 3pt `accent` @20% ring outside its border, like
    /// CSS `box-shadow: 0 0 0 3px`.
    func extractionRing(_ isOn: Bool, cornerRadius: CGFloat, theme: JanusTheme) -> some View {
        background {
            if isOn {
                RoundedRectangle(cornerRadius: cornerRadius + 3, style: .continuous)
                    .strokeBorder(theme.accent.opacity(0.20), lineWidth: 3)
                    .padding(-3)
                    .transition(.opacity)
            }
        }
    }
}

// MARK: - Columns

/// Two `flex: 1` columns with minimum widths that wrap onto separate rows when they don't fit,
/// like the design's `flex-wrap` row. Side by side, the trailing column stretches to the row's
/// height so the preview well fills it.
private struct FillInColumns: Layout {
    var spacing: CGFloat
    var leadingMinimum: CGFloat
    var trailingMinimum: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let width = proposal.width ?? (leadingMinimum + trailingMinimum + spacing)
        if fitsSideBySide(width) {
            let column = columnWidth(width)
            let leading = subviews[0].sizeThatFits(ProposedViewSize(width: column, height: nil)).height
            let trailing = subviews[1].sizeThatFits(ProposedViewSize(width: column, height: nil)).height
            return CGSize(width: width, height: max(leading, trailing))
        }
        let leading = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        let trailing = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        return CGSize(width: width, height: leading + spacing + trailing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        if fitsSideBySide(bounds.width) {
            let column = columnWidth(bounds.width)
            subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: column, height: nil))
            subviews[1].place(
                at: CGPoint(x: bounds.minX + column + spacing, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: column, height: bounds.height)
            )
        } else {
            let leading = subviews[0].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
            subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
            subviews[1].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY + leading + spacing),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: nil)
            )
        }
    }

    private func fitsSideBySide(_ width: CGFloat) -> Bool {
        width >= leadingMinimum + trailingMinimum + spacing
    }

    private func columnWidth(_ width: CGFloat) -> CGFloat {
        max(leadingMinimum, (width - spacing) / 2)
    }
}
