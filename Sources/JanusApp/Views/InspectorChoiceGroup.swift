import JanusCore
import SwiftUI

/// Inspector → Choice Group (C6): one trigger that offers several snippets in a picker.
struct ChoiceGroupInspectorGroup: View {
    @EnvironmentObject private var store: JanusStore
    var snippet: Snippet
    var theme: JanusTheme
    @State private var isAddingChoice = false
    @State private var isManaging = false

    var body: some View {
        let group = store.choiceGroup(containing: snippet.id)

        InsetGroup(title: "Choice Group", theme: theme, titleSpacing: 8) {
            if let group {
                ChoiceTriggerKeycap(text: group.trigger, theme: theme)
            }
        } content: {
            if let group {
                grouped(group)
            } else {
                ungrouped
            }
        }
    }

    // MARK: Grouped

    private func grouped(_ group: ChoiceGroup) -> some View {
        let choices = ChoiceGroupService.ranked(group, in: store.library, focusedApplication: nil, includeIneligible: true)

        return VStack(alignment: .leading, spacing: 0) {
            Text("This trigger opens a picker. Trusted choices are ranked by app and recent use.")
                .janusFont(theme, .xs, lineHeight: 1.45)
                .foregroundStyle(theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 8)

            ForEach(choices) { choice in
                ChoiceRow(choice: choice, theme: theme) {
                    guard choice.snippet.id != snippet.id else { return }
                    store.selectSnippet(choice.snippet.id)
                }
            }

            HStack(spacing: 8) {
                Button("+ Add Choice") {
                    isAddingChoice = true
                }
                .buttonStyle(outlinePill)
                .popover(isPresented: $isAddingChoice, arrowEdge: .bottom) {
                    AddChoicePopover(group: group, theme: theme) {
                        isAddingChoice = false
                    }
                    .environmentObject(store)
                }

                Button("Manage") {
                    isManaging = true
                }
                .buttonStyle(outlinePill)
                .popover(isPresented: $isManaging, arrowEdge: .bottom) {
                    ManageChoiceGroupPopover(groupID: group.id, theme: theme) {
                        isManaging = false
                    }
                    .environmentObject(store)
                }
            }
            .padding(.top, 10)
        }
    }

    // MARK: Not grouped

    private var ungrouped: some View {
        let canGroup = ChoiceGroupService.groupTrigger(for: snippet, defaultPrefix: store.library.manifest.settings.defaultPrefix) != nil

        return VStack(alignment: .leading, spacing: 0) {
            Text("Let one trigger offer several versions — like Work, Personal, and Client signatures.")
                .janusFont(theme, .xs, lineHeight: 1.45)
                .foregroundStyle(theme.muted)
                .fixedSize(horizontal: false, vertical: true)

            Button("Create Choice Group") {
                store.createChoiceGroup(for: snippet.id)
            }
            .buttonStyle(outlinePill)
            .disabled(!canGroup)
            .help(canGroup ? "Make this trigger open a picker of versions" : "Add a non-regex trigger first")
            .padding(.top, 10)
        }
    }

    /// Outline pill, `xs` 650, padding 7×10, full width.
    private var outlinePill: PillButtonStyle {
        PillButtonStyle(theme: theme, kind: .outline, textStyle: .xs, weight: .emphasized, horizontalPadding: 10, verticalPadding: 7, fillsWidth: true)
    }
}

/// One ranked choice: a 22pt number circle (the first accent-filled), the title `s` 600, and the
/// context `xs faint`, under a 1pt `line`.
private struct ChoiceRow: View {
    var choice: RankedChoice
    var theme: JanusTheme
    var select: () -> Void

    var body: some View {
        let isFirst = choice.rank == 1 && choice.isEligible

        HStack(spacing: 10) {
            NumberCircle(
                number: choice.rank,
                size: 22,
                fill: isFirst ? theme.accent : theme.seg,
                color: isFirst ? theme.onAccent : theme.muted,
                theme: theme
            )
            VStack(alignment: .leading, spacing: 0) {
                Text(choice.snippet.title.isEmpty ? "Untitled" : choice.snippet.title)
                    .janusFont(theme, .s, .semibold)
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(choice.context)
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 9)
        .overlay(alignment: .top) {
            Rectangle().fill(theme.line).frame(height: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Choice \(choice.rank): \(choice.snippet.title), \(choice.context)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { select() }
    }
}

/// The group trigger in the header: SF Mono `xs` 650 on `key`, padding 3×10, radius 8, 2pt lip.
private struct ChoiceTriggerKeycap: View {
    var text: String
    var theme: JanusTheme

    var body: some View {
        Text(verbatim: text)
            .janusFont(theme, .xs, .emphasized, mono: true)
            .foregroundStyle(theme.text)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 11)
            .padding(.vertical, 4)
            .background {
                ZStack {
                    BottomLip(cornerRadius: 8, offset: 2, color: theme.keyBorder)
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.key)
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(theme.keyBorder, lineWidth: 1)
                }
            }
            .accessibilityLabel("Choice group trigger \(text)")
    }
}

// MARK: - Add Choice

/// Pick a snippet to add; it gets the group trigger.
private struct AddChoicePopover: View {
    @EnvironmentObject private var store: JanusStore
    var group: ChoiceGroup
    var theme: JanusTheme
    var done: () -> Void
    @State private var search = ""
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        let candidates = self.candidates

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Add Choice")
                    .janusFont(theme, .m, .bold)
                Spacer(minLength: 8)
                ChoiceTriggerKeycap(text: group.trigger, theme: theme)
            }
            Text("The snippet you pick also answers to \(group.trigger).")
                .janusFont(theme, .xs, lineHeight: 1.45)
                .foregroundStyle(theme.muted)
                .fixedSize(horizontal: false, vertical: true)

            TextField("", text: $search, prompt: Text("Search snippets").foregroundStyle(theme.faint))
                .textFieldStyle(.plain)
                .janusFont(theme, .s)
                .focused($isSearchFocused)
                .padding(.vertical, 8)
                .padding(.horizontal, 12)
                .janusSurface(theme.field, cornerRadius: 10, border: theme.line)
                .accessibilityLabel("Search snippets")

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(candidates) { snippet in
                        CandidateRow(snippet: snippet, theme: theme) {
                            store.addChoice(snippet.id, toGroup: group.id)
                            done()
                        }
                    }
                    if candidates.isEmpty {
                        Text("No other snippets match.")
                            .janusFont(theme, .s)
                            .foregroundStyle(theme.muted)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 240)
        }
        .padding(16)
        .frame(width: 320)
        .foregroundStyle(theme.text)
        .onAppear {
            DispatchQueue.main.async { isSearchFocused = true }
        }
    }

    private var candidates: [Snippet] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let members = Set(group.memberIDs)
        let pool = query.isEmpty
            ? SnippetSearchService.search(library: store.library, query: "")
            : SnippetSearchService.search(library: store.library, query: query)
        return pool.filter { !members.contains($0.id) && $0.insertionMode != .action }.prefix(60).map { $0 }
    }
}

private struct CandidateRow: View {
    @EnvironmentObject private var store: JanusStore
    var snippet: Snippet
    var theme: JanusTheme
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(snippet.title.isEmpty ? "Untitled" : snippet.title)
                    .janusFont(theme, .s, .semibold)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(SnippetDisplay.primaryTrigger(snippet, defaultPrefix: store.library.manifest.settings.defaultPrefix))
                    .janusFont(theme, .xs, mono: true)
                    .foregroundStyle(theme.muted)
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(theme.text)
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .background(isHovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel("Add \(snippet.title)")
    }
}

// MARK: - Manage

/// Reorder or remove choices, choose how they are ranked, or ungroup.
private struct ManageChoiceGroupPopover: View {
    @EnvironmentObject private var store: JanusStore
    var groupID: UUID
    var theme: JanusTheme
    var done: () -> Void

    var body: some View {
        if let group = store.library.manifest.choiceGroups.first(where: { $0.id == groupID }) {
            content(group)
        } else {
            Color.clear
                .frame(width: 1, height: 1)
                .onAppear(perform: done)
        }
    }

    private func content(_ group: ChoiceGroup) -> some View {
        let members = ChoiceGroupService.members(of: group, in: store.library)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("Manage Choices")
                    .janusFont(theme, .m, .bold)
                Spacer(minLength: 8)
                ChoiceTriggerKeycap(text: group.trigger, theme: theme)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Ranking")
                    .janusFont(theme, .xs, .emphasized)
                    .janusTracking(0.04, size: theme.size(.xs))
                    .foregroundStyle(theme.faint)
                FullWidthSegmented(
                    options: [
                        SegmentOption(value: ChoiceGroupRanking.contextAndRecency, label: "App & recent use"),
                        SegmentOption(value: ChoiceGroupRanking.manualOrder, label: "This order")
                    ],
                    selection: Binding(
                        get: { group.ranking },
                        set: { store.setChoiceGroupRanking($0, for: group.id) }
                    ),
                    theme: theme,
                    accessibilityLabel: "Ranking"
                )
                Text(group.ranking == .contextAndRecency
                     ? "Trusted choices used or scoped to the current app come first. This order breaks ties."
                     : "Choices always appear in this order.")
                    .janusFont(theme, .xs, lineHeight: 1.4)
                    .foregroundStyle(theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 0) {
                ForEach(Array(members.enumerated()), id: \.element.id) { offset, member in
                    HStack(spacing: 10) {
                        NumberCircle(number: offset + 1, size: 22, fill: theme.seg, color: theme.muted, theme: theme)
                        Text(member.title.isEmpty ? "Untitled" : member.title)
                            .janusFont(theme, .s, .semibold)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        ManageIconButton(systemImage: "chevron.up", help: "Move Up", theme: theme) {
                            store.moveChoice(member.id, by: -1, inGroup: group.id)
                        }
                        .disabled(offset == 0)
                        ManageIconButton(systemImage: "chevron.down", help: "Move Down", theme: theme) {
                            store.moveChoice(member.id, by: 1, inGroup: group.id)
                        }
                        .disabled(offset == members.count - 1)
                        ManageIconButton(systemImage: "minus.circle", help: "Remove from Group", theme: theme) {
                            store.removeChoice(member.id, fromGroup: group.id)
                        }
                    }
                    .padding(.vertical, 7)
                    .overlay(alignment: .top) {
                        Rectangle().fill(theme.line).frame(height: 1)
                    }
                }
            }

            Text("Removed choices keep their trigger, so Library Health flags them as duplicates.")
                .janusFont(theme, .xs, lineHeight: 1.4)
                .foregroundStyle(theme.faint)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("Ungroup") {
                    store.deleteChoiceGroup(group.id)
                    done()
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .destructive, textStyle: .xs, weight: .emphasized, horizontalPadding: 12, verticalPadding: 6))
                Spacer(minLength: 8)
                Button("Done", action: done)
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .xs, weight: .emphasized, horizontalPadding: 14, verticalPadding: 6))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 330)
        .foregroundStyle(theme.text)
    }
}

private struct ManageIconButton: View {
    var systemImage: String
    var help: String
    var theme: JanusTheme
    var action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.muted)
                .frame(width: 24, height: 22)
                .background(isHovered && isEnabled ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .opacity(isEnabled ? 1 : 0.35)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}
