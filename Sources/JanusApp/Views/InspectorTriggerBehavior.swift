import JanusCore
import SwiftUI

/// Inspector → Trigger Behavior: per-snippet overrides of the Settings → Insertion defaults.
/// Values show the snippet's resolved behavior; edits apply to every trigger of the snippet.
struct TriggerBehaviorInspectorGroup: View {
    @EnvironmentObject private var store: JanusStore
    var snippet: Snippet
    var theme: JanusTheme

    var body: some View {
        let behavior = store.resolvedTriggerBehavior(for: snippet)

        InsetGroup(title: "Trigger Behavior", theme: theme) {
            Text("This snippet")
                .janusFont(theme, .xs)
                .foregroundStyle(theme.faint)
                .lineLimit(1)
                .fixedSize()
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    SectionLabel(text: "Expand", theme: theme, weight: .emphasized)
                    FullWidthSegmented(
                        options: [
                            SegmentOption(value: TriggerExpandMode.immediately, label: "Immediately"),
                            SegmentOption(value: TriggerExpandMode.afterDelimiter, label: "After delimiter")
                        ],
                        selection: Binding(
                            get: { behavior.expandMode },
                            set: { mode in store.updateSelectedSnippetTriggerBehavior { $0.expandMode = mode } }
                        ),
                        theme: theme,
                        accessibilityLabel: "Expand"
                    )
                }

                VStack(alignment: .leading, spacing: 6) {
                    SectionLabel(text: "Letter case", theme: theme, weight: .emphasized)
                    FullWidthSegmented(
                        options: [
                            SegmentOption(value: TriggerCaseMode.match, label: "Match"),
                            SegmentOption(value: TriggerCaseMode.ignore, label: "Ignore"),
                            SegmentOption(value: TriggerCaseMode.propagate, label: "Propagate")
                        ],
                        selection: Binding(
                            get: { behavior.caseMode },
                            set: { mode in store.updateSelectedSnippetTriggerBehavior { $0.caseMode = mode } }
                        ),
                        theme: theme,
                        accessibilityLabel: "Letter case"
                    )
                    Text(caseNote(behavior.caseMode))
                        .janusFont(theme, .xs, lineHeight: 1.4)
                        .foregroundStyle(theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }

                toggleRow(
                    title: "Keep the delimiter",
                    subtitle: "Types the space or punctuation after expanding",
                    isOn: Binding(
                        get: { behavior.keepDelimiter },
                        set: { value in store.updateSelectedSnippetTriggerBehavior { $0.keepDelimiter = value } }
                    )
                )
                toggleRow(
                    title: "Whole words only",
                    subtitle: "Won’t expand inside a longer word",
                    isOn: Binding(
                        get: { behavior.wholeWord },
                        set: { value in store.updateSelectedSnippetTriggerBehavior { $0.wordBoundary = value } }
                    )
                )
                toggleRow(
                    title: "Literal bypass",
                    subtitle: "Type \(behavior.literalBypassCharacter)\(primaryTrigger) to type it without expanding",
                    isOn: Binding(
                        get: { behavior.allowsLiteralBypass },
                        set: { value in store.updateSelectedSnippetTriggerBehavior { $0.allowsLiteralBypass = value } }
                    )
                )
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Trigger Behavior")
    }

    /// The effective first trigger as its keycap shows it, for example `:gm` or `:ticket(…)`.
    private var primaryTrigger: String {
        guard let trigger = snippet.triggers.first else { return "" }
        return CompiledSnippetMatcher.displayTrigger(trigger, defaultPrefix: store.library.manifest.settings.defaultPrefix)
    }

    private func caseNote(_ mode: TriggerCaseMode) -> String {
        switch mode {
        case .match: "Only exact letter case expands."
        case .ignore: "Any letter case expands the same text."
        case .propagate: "“Gm” → “Good morning…” · “GM” → “GOOD MORNING…”"
        }
    }

    /// A 1pt `line` rule, padding-top 10, the `s` 600 label over the `xs faint` sub-copy, and
    /// the 38×23 switch.
    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .janusFont(theme, .s, .semibold)
                    .lineLimit(1)
                Text(subtitle)
                    .janusFont(theme, .xs, lineHeight: 1.35)
                    .foregroundStyle(theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            JanusToggle(isOn: isOn, theme: theme, size: .small, accessibilityLabel: title)
        }
        // The CSS border sits outside the 10pt padding.
        .padding(.top, 11)
        .overlay(alignment: .top) {
            Rectangle().fill(theme.line).frame(height: 1)
        }
    }
}
