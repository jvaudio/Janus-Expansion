import AppKit
import JanusCore
import SwiftUI

/// Markdown and Rich snippet body: the formatting bar, any image assets, and the live editor.
struct WYSIWYGMarkdownEditor: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @Binding var markdown: String
    var mode: InsertionMode
    @State private var selectedRange = NSRange(location: 0, length: 0)
    @State private var isDynamicBuilderPresented = false
    @State private var isTableBuilderPresented = false
    @AppStorage("janus27.showsMarkdownMarks") private var showsMarkdownMarks = false

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)

        VStack(spacing: 0) {
            FormattingBar(
                theme: theme,
                showsMarkdownMarks: $showsMarkdownMarks,
                apply: { command in
                    let result = MarkdownFormatter.apply(command, to: markdown, selectedRange: selectedRange)
                    markdown = result.text
                    selectedRange = result.selectedRange
                },
                insert: insert,
                insertImage: {
                    store.chooseImageForSelectedSnippet { asset in insert("{{image:\(asset.id.uuidString)}}") }
                },
                insertTable: {
                    isTableBuilderPresented = true
                },
                openDynamicBuilder: {
                    isDynamicBuilderPresented = true
                },
                snippetTriggers: snippetTriggers
            )
            .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
            .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }

            if let assets = store.selectedSnippet?.assets, !assets.isEmpty {
                AssetStrip(assets: assets, theme: theme)
                    .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
            }

            LiveTextEditor(
                text: $markdown,
                selectedRange: $selectedRange,
                theme: theme,
                style: .markdown,
                showsMarkup: showsMarkdownMarks,
                horizontalInset: 30,
                verticalInset: 26
            )
            .accessibilityLabel(mode == .richText ? "Rich text snippet editor" : "Markdown snippet editor")
        }
        .sheet(isPresented: $isDynamicBuilderPresented) {
            DynamicContentBuilder(fields: TemplateParser.formFields(in: markdown), theme: theme) { value in
                insert(value)
                isDynamicBuilderPresented = false
            }
        }
        .sheet(isPresented: $isTableBuilderPresented) {
            MarkdownTableBuilder(theme: theme) { value in
                insert(value)
                isTableBuilderPresented = false
            }
        }
    }

    private var snippetTriggers: [(title: String, trigger: String)] {
        let prefix = store.library.manifest.settings.defaultPrefix
        return store.library.snippets
            .filter { $0.id != store.selectedSnippetID && $0.insertionMode != .action }
            .compactMap { snippet in
                let trigger = SnippetDisplay.primaryTrigger(snippet, defaultPrefix: prefix)
                return trigger.isEmpty ? nil : (snippet.title, trigger)
            }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private func insert(_ value: String) {
        let source = markdown as NSString
        let location = min(selectedRange.location, source.length)
        let range = NSRange(location: location, length: min(selectedRange.length, max(0, source.length - location)))
        markdown = source.replacingCharacters(in: range, with: value)
        selectedRange = NSRange(location: range.location + (value as NSString).length, length: 0)
    }
}

// MARK: - Formatting bar

private struct FormattingBar: View {
    var theme: JanusTheme
    @Binding var showsMarkdownMarks: Bool
    var apply: (MarkdownFormatCommand) -> Void
    var insert: (String) -> Void
    var insertImage: () -> Void
    var insertTable: () -> Void
    var openDynamicBuilder: () -> Void
    var snippetTriggers: [(title: String, trigger: String)]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                FormatGlyphButton(help: "Bold", theme: theme, action: { apply(.bold) }) {
                    Text("B").font(theme.font(.m, .heavy))
                }
                FormatGlyphButton(help: "Italic", theme: theme, action: { apply(.italic) }) {
                    Text("I").font(.custom("Georgia", size: theme.size(.m)).italic().weight(.medium))
                }
                FormatGlyphButton(help: "Inline Code", theme: theme, action: { apply(.inlineCode) }) {
                    Text("</>").font(theme.font(.m, .semibold, mono: true))
                }
                FormatGlyphButton(help: "Bulleted List", theme: theme, action: { apply(.unorderedList) }) {
                    Text("•").font(theme.font(.m, .heavy))
                }
                FormatGlyphButton(help: "Task List", theme: theme, action: { apply(.taskList) }) {
                    Text("☐").font(theme.font(.m, .medium))
                }
                FormatGlyphButton(help: "Block Quote", theme: theme, action: { apply(.blockQuote) }) {
                    Text("❝").font(.custom("Georgia", size: theme.size(.m)).weight(.medium))
                }
                FormatGlyphButton(help: "Link", theme: theme, action: { apply(.link) }) {
                    Image(systemName: "link").font(.system(size: theme.size(.m) * 0.85, weight: .medium))
                }

                Menu {
                    Button("Heading") { apply(.heading(level: 2)) }
                    Button("Numbered List") { apply(.orderedList) }
                    Button("Indent List Item") { apply(.indent) }
                    Button("Outdent List Item") { apply(.outdent) }
                    Button("Code Block") { apply(.codeBlock) }
                    Divider()
                    Button("Insert Image…") { insertImage() }
                    Button("Insert Table…") { insertTable() }
                    Divider()
                    Button("Condition") { insert("{{if:condition}}Text{{else}}Other{{endif}}") }
                    Button("Validation") { insert("{{validate:amount > 0|Amount must be greater than zero.}}") }
                    Button("Repeat") { insert("{{repeat:count as item}}{{formula:item}}{{endrepeat}}") }
                    Button("Dynamic Content Builder…") { openDynamicBuilder() }
                    Divider()
                    Toggle("Show Markdown Marks", isOn: $showsMarkdownMarks)
                } label: {
                    FormatGlyphLabel(theme: theme) {
                        Image(systemName: "ellipsis").font(.system(size: theme.size(.m) * 0.85, weight: .semibold))
                    }
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More formatting")
                .accessibilityLabel("More formatting")

                Rectangle()
                    .fill(theme.line)
                    .frame(width: 1, height: 20)
                    .padding(.horizontal, 6)

                Text("Insert")
                    .font(theme.font(.xs, .semibold))
                    .foregroundStyle(theme.faint)
                    .padding(.trailing, 4)
                    .fixedSize()

                TokenChip(label: "Cursor", theme: theme) { insert(CursorHint.marker) }
                TokenChip(label: "Date", theme: theme) { insert("{{date}}") }
                TokenChip(label: "Clipboard", theme: theme) { insert("{{clipboard}}") }
                TokenChip(label: "Field", theme: theme) { insert("{{field:name:Name}}") }
                Menu {
                    if snippetTriggers.isEmpty {
                        Text("No other snippets")
                    }
                    ForEach(snippetTriggers, id: \.trigger) { item in
                        Button("\(item.title)  \(item.trigger)") {
                            insert("{{snippet:\(item.trigger)}}")
                        }
                    }
                } label: {
                    TokenChipLabel(label: "Snippet", theme: theme)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Insert a nested snippet")
                TokenChip(label: "Formula", theme: theme, action: openDynamicBuilder)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 22)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }
}

private struct FormatGlyphButton<Glyph: View>: View {
    var help: String
    var theme: JanusTheme
    var action: () -> Void
    @ViewBuilder var glyph: Glyph

    var body: some View {
        Button(action: action) {
            FormatGlyphLabel(theme: theme) { glyph }
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Formatting button face: min 34×32 scaled, radius 8, `muted` turning `text` with a `hover` fill.
private struct FormatGlyphLabel<Glyph: View>: View {
    var theme: JanusTheme
    @ViewBuilder var glyph: Glyph
    @State private var isHovered = false

    var body: some View {
        glyph
            .foregroundStyle(isHovered ? theme.text : theme.muted)
            .padding(.horizontal, 8)
            .frame(minWidth: theme.s(34), minHeight: theme.s(32))
            .background(isHovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

private struct TokenChip: View {
    var label: String
    var theme: JanusTheme
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            TokenChipLabel(label: label, theme: theme)
        }
        .buttonStyle(.plain)
        .help("Insert \(label.lowercased()) token")
        .accessibilityLabel("Insert \(label)")
    }
}

private struct TokenChipLabel: View {
    var label: String
    var theme: JanusTheme
    @State private var isHovered = false

    var body: some View {
        Text(label)
            .font(theme.font(.xs, .semibold))
            .foregroundStyle(theme.accent)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(theme.tint, in: Capsule(style: .continuous))
            .brightness(isHovered ? 0.08 : 0)
            .contentShape(Capsule(style: .continuous))
            .onHover { isHovered = $0 }
    }
}

// MARK: - Assets

private struct AssetStrip: View {
    @EnvironmentObject private var store: JanusStore
    var assets: [SnippetAsset]
    var theme: JanusTheme

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(assets) { asset in
                    if let data = SnippetAssetStore.data(for: asset), let image = NSImage(data: data) {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 90, height: 56)
                                .accessibilityLabel(asset.accessibilityDescription)
                            HStack(spacing: 6) {
                                TextField("Alt text", text: Binding(
                                    get: { asset.accessibilityDescription },
                                    set: { store.updateAssetDescription(asset.id, description: $0) }
                                ))
                                .textFieldStyle(.plain)
                                .font(theme.font(.xs))
                                .frame(width: 110)
                                Button(role: .destructive) {
                                    store.removeAsset(asset.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(theme.bad)
                                }
                                .buttonStyle(.plain)
                                .help("Remove image")
                                .accessibilityLabel("Remove image")
                            }
                        }
                        .padding(8)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 8)
        }
        .frame(height: 96)
    }
}

// MARK: - Builders

private enum DynamicContentKind: String, CaseIterable, Identifiable {
    case formula = "Formula"
    case condition = "Condition"
    case validation = "Validation"
    case repeatSection = "Repeat"

    var id: String { rawValue }
}

private struct MarkdownTableBuilder: View {
    @Environment(\.dismiss) private var dismiss
    var theme: JanusTheme
    var insert: (String) -> Void
    @State private var rows = 2
    @State private var columns = 2
    @State private var cells: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Insert Table")
                .font(theme.font(.xl, .bold))
            HStack(spacing: 16) {
                Stepper("Rows: \(rows)", value: $rows, in: 1...10)
                Stepper("Columns: \(columns)", value: $columns, in: 1...8)
            }
            .font(theme.font(.s))
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(0...rows, id: \.self) { row in
                    GridRow {
                        ForEach(0..<columns, id: \.self) { column in
                            TextField(row == 0 ? "Header \(column + 1)" : "Value", text: binding(row, column))
                                .textFieldStyle(.plain)
                                .font(theme.font(.s))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(width: 130)
                                .janusSurface(theme.field, cornerRadius: 10, border: theme.line)
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .m, horizontalPadding: 18, verticalPadding: 9))
                Button("Insert") { insert(markdown) }
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .m, weight: .emphasized, horizontalPadding: 20, verticalPadding: 9))
            }
        }
        .foregroundStyle(theme.text)
        .padding(22)
    }

    private func binding(_ row: Int, _ column: Int) -> Binding<String> {
        Binding(get: { cells["\(row):\(column)"] ?? "" }, set: { cells["\(row):\(column)"] = $0 })
    }

    private var markdown: String {
        let lines = (0...rows).map { row in
            "| " + (0..<columns).map { (cells["\(row):\($0)"] ?? "").replacingOccurrences(of: "|", with: "\\|") }.joined(separator: " | ") + " |"
        }
        let separator = "| " + Array(repeating: "---", count: columns).joined(separator: " | ") + " |"
        return ([lines[0], separator] + Array(lines.dropFirst())).joined(separator: "\n")
    }
}

private struct DynamicContentBuilder: View {
    @Environment(\.dismiss) private var dismiss
    var fields: [FormFieldDefinition]
    var theme: JanusTheme
    var insert: (String) -> Void
    @State private var kind: DynamicContentKind = .formula
    @State private var expression = ""
    @State private var message = "Value is not valid."
    @State private var variable = "item"

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Insert Dynamic Content")
                .font(theme.font(.xl, .bold))
            CapsuleSegmented(
                options: DynamicContentKind.allCases.map { SegmentOption(value: $0, label: $0.rawValue) },
                selection: $kind,
                theme: theme,
                accessibilityLabel: "Dynamic content type"
            )
            if !fields.isEmpty {
                HStack(spacing: 6) {
                    Text("Fields")
                        .font(theme.font(.xs, .emphasized))
                        .foregroundStyle(theme.faint)
                    ForEach(fields.prefix(6)) { field in
                        Button(field.id) {
                            expression += expression.isEmpty ? field.id : " \(field.id)"
                        }
                        .buttonStyle(PillButtonStyle(theme: theme, kind: .outline, textStyle: .xs, weight: .emphasized, horizontalPadding: 12, verticalPadding: 5))
                    }
                }
            }
            builderField(kind == .repeatSection ? "Count or list expression" : "Expression", text: $expression, mono: true)
            if kind == .validation {
                builderField("Validation message", text: $message, mono: false)
            }
            if kind == .repeatSection {
                builderField("Item variable", text: $variable, mono: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel(text: "Generated template", theme: theme, weight: .emphasized)
                Text(generated)
                    .font(theme.font(.s, mono: true))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .janusSurface(theme.tint, cornerRadius: 12, border: theme.tintLine)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .m, horizontalPadding: 18, verticalPadding: 9))
                Button("Insert") { insert(generated) }
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .m, weight: .emphasized, horizontalPadding: 20, verticalPadding: 9))
                    .disabled(expression.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .foregroundStyle(theme.text)
        .padding(22)
        .frame(width: 560)
    }

    private func builderField(_ placeholder: String, text: Binding<String>, mono: Bool) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(theme.font(.m, mono: mono))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .janusSurface(theme.field, cornerRadius: 12, border: theme.line)
    }

    private var generated: String {
        switch kind {
        case .formula: "{{formula:\(expression)}}"
        case .condition: "{{if:\(expression)}}Text{{else}}Other{{endif}}"
        case .validation: "{{validate:\(expression)|\(message)}}"
        case .repeatSection: "{{repeat:\(expression) as \(variable)}}{{formula:\(variable)}}{{endrepeat}}"
        }
    }
}
