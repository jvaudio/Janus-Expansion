import JanusCore
import SwiftUI

/// The editor "paper" panel: breadcrumb, title, mode, body, and the twin strip.
struct SnippetEditorView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var codeSelection = NSRange(location: 0, length: 0)

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)

        Group {
            if let snippet = store.selectedSnippet {
                editor(for: snippet, theme: theme)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "text.cursor")
                        .font(.system(size: 30 * theme.scale, weight: .medium))
                        .foregroundStyle(theme.faint)
                    Text("No snippet selected")
                        .janusFont(theme, .l, .bold)
                    Text("Create or select a snippet to edit its text, triggers, tags, and trust.")
                        .janusFont(theme, .s)
                        .foregroundStyle(theme.muted)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(1)
        .background(theme.paper, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(theme.line, lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Snippet editor")
    }

    private func editor(for snippet: Snippet, theme: JanusTheme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(for: snippet, theme: theme)

            Group {
                switch snippet.insertionMode {
                case .markdown, .richText:
                    WYSIWYGMarkdownEditor(
                        markdown: Binding(
                            get: { snippet.markdown },
                            set: { value in store.updateSelectedSnippet { $0.markdown = value } }
                        ),
                        mode: snippet.insertionMode
                    )
                case .plainText, .action:
                    VStack(spacing: 0) {
                        LiveTextEditor(
                            text: Binding(
                                get: { snippet.markdown },
                                set: { value in store.updateSelectedSnippet { $0.markdown = value } }
                            ),
                            selectedRange: $codeSelection,
                            theme: theme,
                            style: .code,
                            horizontalInset: 30,
                            verticalInset: 22
                        )
                        .accessibilityLabel("Snippet text editor")

                        if snippet.insertionMode == .action {
                            ActionSourceCard(snippet: snippet, theme: theme)
                                .padding(.horizontal, 30)
                                .padding(.bottom, 22)
                        }
                    }
                    .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onboardingAnchor(.wysiwygEditor)

            TwinStrip(snippet: snippet, theme: theme)
        }
        .id(snippet.id)
    }

    private func header(for snippet: Snippet, theme: JanusTheme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(folderName(for: snippet))
                    .lineLimit(1)
                Text("›")
                Text(channelName(for: snippet))
                    .lineLimit(1)
                Spacer(minLength: 8)
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(editedLabel(snippet.updatedAt, now: context.date))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .janusFont(theme, .xs, .semibold)
            .foregroundStyle(theme.faint)

            TextField("Snippet title", text: Binding(
                get: { snippet.title },
                set: { value in store.updateSelectedSnippet { $0.title = value } }
            ))
            .textFieldStyle(.plain)
            .janusFont(theme, .hero, .bold)
            .janusTracking(-0.02, size: theme.size(.hero))
            .padding(.vertical, 1)
            .padding(.top, 8)
            .accessibilityLabel("Snippet title")

            // The design's row wraps like CSS flex-wrap, with a flex spacer after the mode picker.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    modePicker(for: snippet, theme: theme)
                    Spacer(minLength: 0)
                    builderButton(theme: theme)
                    testButton(theme: theme)
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        modePicker(for: snippet, theme: theme)
                        Spacer(minLength: 0)
                        builderButton(theme: theme)
                    }
                    testButton(theme: theme)
                }
                VStack(alignment: .leading, spacing: 12) {
                    modePicker(for: snippet, theme: theme)
                    HStack(spacing: 12) {
                        builderButton(theme: theme)
                        testButton(theme: theme)
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    modePicker(for: snippet, theme: theme)
                    builderButton(theme: theme)
                    testButton(theme: theme)
                }
            }
            .padding(.top, 14)
        }
        .padding(.top, 22)
        .padding(.horizontal, 28)
        .padding(.bottom, 16)
    }

    private func modePicker(for snippet: Snippet, theme: JanusTheme) -> some View {
        CapsuleSegmented(
            options: InsertionMode.allCases.map { SegmentOption(value: $0, label: $0.label) },
            selection: Binding(
                get: { snippet.insertionMode },
                set: { value in store.updateSelectedSnippet { $0.insertionMode = value } }
            ),
            theme: theme,
            accessibilityLabel: "Snippet insertion mode"
        )
        .onboardingAnchor(.insertionMode)
    }

    private func builderButton(theme: JanusTheme) -> some View {
        Button {
            store.showTemplateBuilder()
        } label: {
            HStack(spacing: 7) {
                JanusGlyphView(glyph: .templateBuilder, size: 14)
                Text("Template Builder")
            }
        }
        .buttonStyle(TintPillButtonStyle(theme: theme))
        .help("Build this snippet's fields visually")
        .accessibilityLabel("Template Builder")
    }

    private func testButton(theme: JanusTheme) -> some View {
        Button {
            store.showSnippetTestHarness()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "play.fill")
                    .font(.system(size: 10.5 * theme.scale))
                Text("Test Snippet")
            }
        }
        .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 7))
        .onboardingAnchor(.snippetTest)
        .accessibilityLabel("Test Snippet")
    }

    private func folderName(for snippet: Snippet) -> String {
        guard let folderID = snippet.folderID,
              let folder = store.library.manifest.folders.first(where: { $0.id == folderID })
        else {
            return "Unfiled"
        }
        return folder.name
    }

    private func channelName(for snippet: Snippet) -> String {
        let channelID = LibraryChannelService.channelID(for: snippet)
        return store.library.manifest.channels.first { $0.id == channelID }?.name ?? "Personal"
    }

    private func editedLabel(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        switch seconds {
        case ..<60:
            return "Edited just now"
        case ..<3_600:
            return "Edited \(Int(seconds / 60)) min ago"
        case ..<86_400:
            let hours = Int(seconds / 3_600)
            return "Edited \(hours) hr ago"
        default:
            return "Edited \(date.formatted(date: .abbreviated, time: .omitted))"
        }
    }
}

/// The signature strip: what you type → what Janus inserts.
private struct TwinStrip: View {
    @EnvironmentObject private var store: JanusStore
    var snippet: Snippet
    var theme: JanusTheme
    @EnvironmentObject private var triggerEditorRouter: TriggerEditorRouter
    @State private var isKeycapHovered = false

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                SectionLabel(text: "You type", theme: theme)
                // The trigger is edited in the inspector; the keycap opens it there.
                Button {
                    triggerEditorRouter.openEditor(for: snippet.triggers.first?.id)
                } label: {
                    Keycap(text: trigger, size: .l, theme: theme, lip: 2)
                        .opacity(isKeycapHovered ? 0.8 : 1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isKeycapHovered = $0 }
                .help("Edit trigger")
                .accessibilityLabel("Edit trigger \(trigger)")
            }
            .fixedSize()

            // `margin-top: 16px` on a centered flex item lowers it by half that.
            TwinArrow(size: 26, color: theme.accent, weight: .semibold)
                .offset(y: 8)

            VStack(alignment: .leading, spacing: 5) {
                SectionLabel(text: "Janus inserts", theme: theme)
                Text(output)
                    .janusFont(theme, .l)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 15)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.tint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(theme.tintLine, lineWidth: 1)
                    }
            }
            .frame(minWidth: 200)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 22)
        .background(theme.surface)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
        .fixedSize(horizontal: false, vertical: true)
        // Contain rather than combine, so the keycap stays a button for VoiceOver.
        .accessibilityElement(children: .contain)
        .accessibilityLabel("You type \(trigger), Janus inserts \(output)")
    }

    private var trigger: String {
        SnippetDisplay.primaryTrigger(snippet, defaultPrefix: store.library.manifest.settings.defaultPrefix)
    }

    private var output: String {
        SnippetDisplay.singleLine(SnippetDisplay.rendered(snippet, library: store.library))
    }
}

/// Action mode: the command that runs, its capability kind and timeout, and the trust control.
private struct ActionSourceCard: View {
    @EnvironmentObject private var store: JanusStore
    var snippet: Snippet
    var theme: JanusTheme

    var body: some View {
        if let action = snippet.action {
            let grant = store.actionPermissionGrant(for: snippet)
            let requested = ActionExecutionService.requestedCapabilities(for: snippet)
            let needsGrant = !requested.isEmpty && grant == nil

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Text("Action Source")
                        .janusFont(theme, .m, .emphasized)
                    StatusCapsule(label: action.kind.displayName, color: theme.warn, theme: theme, fillOpacity: 0.16)
                    Spacer(minLength: 8)
                    Text("Timeout \(formattedTimeout(action.timeoutSeconds))")
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.muted)
                }

                Text(verbatim: commandText(action))
                    .janusFont(theme, .m, mono: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 14)
                    .janusSurface(theme.field, cornerRadius: 10, border: theme.line)
                    .padding(.top, 12)

                HStack(spacing: 10) {
                    Text(helperText(needsGrant: needsGrant))
                        .janusFont(theme, .s)
                        .foregroundStyle(theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if snippet.trust != .trusted {
                        Button("Trust Action") {
                            store.trustSelectedAction()
                        }
                        .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .s, weight: .emphasized, horizontalPadding: 16, verticalPadding: 8))
                    } else if needsGrant {
                        Button("Grant Capabilities") {
                            store.grantActionCapabilities(for: snippet)
                        }
                        .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .s, weight: .emphasized, horizontalPadding: 16, verticalPadding: 8))
                    }
                }
                .padding(.top, 14)
            }
            .padding(.vertical, 16)
            .padding(.horizontal, 18)
            .janusSurface(theme.warn.opacity(0.08), cornerRadius: 14, border: theme.warn.opacity(0.40))
        }
    }

    private func commandText(_ action: ActionDefinition) -> String {
        action.kind == .shell ? "$ \(action.source)" : action.source
    }

    private func helperText(needsGrant: Bool) -> String {
        if snippet.trust != .trusted || needsGrant {
            return "Requested capabilities must be granted before this action can run."
        }
        return "Trusted, with its requested capabilities granted."
    }

    private func formattedTimeout(_ timeoutSeconds: TimeInterval) -> String {
        timeoutSeconds == floor(timeoutSeconds) ? "\(Int(timeoutSeconds))s" : "\(timeoutSeconds)s"
    }
}

extension ActionKind {
    var displayName: String {
        switch self {
        case .shell: "shell"
        case .script: "AppleScript"
        case .form: "form"
        case .variable: "variable"
        case .javaScript: "JavaScript"
        case .keyMacro: "key macro"
        }
    }
}
