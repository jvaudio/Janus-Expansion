import JanusCore
import SwiftUI

/// Import & Migrate: Espanso files and packages (Local, Git, Hub), plus exports from
/// TextExpander, Typinator, aText, Alfred, Raycast, and CSV with a compatibility report.
struct EspansoImportSheet: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedTab = ImportTab.local
    @State private var gitURL = ""
    @State private var gitPackageName = ""
    @State private var hubPackageName = ""
    @State private var hubVersion = ""
    @State private var source: MigrationSource = .espanso
    @State private var filePath = ""
    @State private var report: MigrationReport?
    @State private var loadError: String?
    @State private var conversions: [UUID: String] = [:]
    @State private var aiConvertedItemIDs: Set<UUID> = []
    @State private var suggestingConstructIDs: Set<String> = []
    /// Bumped whenever the report is replaced, so suggestions still running for an older
    /// report neither write conversions nor clear the newer report's progress.
    @State private var reportGeneration = 0

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)

        VStack(spacing: 0) {
            SheetHeader(
                systemImage: "arrow.down",
                title: "Import & Migrate",
                subtitle: "Bring snippets from Espanso, TextExpander, Typinator, aText, Alfred, Raycast, or CSV.",
                theme: theme
            )

            HuggingScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    FlowLayout(spacing: 8, rowSpacing: 8) {
                        ForEach(MigrationSource.allCases) { option in
                            SourceChip(source: option, isSelected: option == source, theme: theme) {
                                selectSource(option)
                            }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Import from")

                    if source == .espanso {
                        CapsuleSegmented(
                            options: ImportTab.allCases.map { SegmentOption(value: $0, label: $0.label) },
                            selection: $selectedTab,
                            theme: theme,
                            segmentHorizontalPadding: 16,
                            accessibilityLabel: "Import source"
                        )

                        sourceControls(theme: theme)

                        preview(theme: theme)
                    } else {
                        migrationControls(theme: theme)

                        migrationReportView(theme: theme)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 16)
            }

            SheetFooter(theme: theme) {
                Text(source == .espanso ? footerStatus : migrationStatus)
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.muted)
                    .lineLimit(2)
                Spacer(minLength: 8)
                CancelButton(theme: theme)
                Button("Import") {
                    if source == .espanso {
                        store.commitPendingEspansoImport()
                    } else if let report {
                        store.commitMigration(report, conversions: conversions)
                    }
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .m, weight: .emphasized, horizontalPadding: 22, verticalPadding: 9))
                .disabled(source == .espanso
                    ? store.pendingImportResult == nil || store.isImportingPackage
                    : readyCount == 0 || !suggestingConstructIDs.isEmpty)
            }
        }
        .onboardingAnchor(.importEspanso)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Import & Migrate")
    }

    private var footerStatus: String {
        if let result = store.pendingImportResult, !store.isImportingPackage {
            let reviewCount = result.snippets.filter { $0.trust == .packageReviewRequired }.count
            let count = result.snippets.count
            let snippets = count == 1 ? "1 snippet" : "\(count) snippets"
            return reviewCount > 0
                ? "Preview ready · \(snippets) will arrive as review-required"
                : "Preview ready · \(snippets)"
        }
        return store.packageImportStatus
    }

    @ViewBuilder
    private func sourceControls(theme: JanusTheme) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            switch selectedTab {
            case .local:
                VStack(alignment: .leading, spacing: 5) {
                    Text("File or folder")
                        .janusFont(theme, .xs, .emphasized)
                        .foregroundStyle(theme.faint)
                    Button {
                        store.previewLocalEspansoImport()
                    } label: {
                        Text(store.pendingImportSourceLabel.isEmpty ? "Choose a .yml file or package folder" : store.pendingImportSourceLabel)
                            .janusFont(theme, .m, mono: true)
                            .foregroundStyle(store.pendingImportSourceLabel.isEmpty ? theme.faint : theme.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 11)
                            .padding(.horizontal, 15)
                            .janusSurface(theme.field, cornerRadius: 12, border: theme.line)
                            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("File or folder")
                }
                .frame(minWidth: 180, maxWidth: .infinity)
                fetchButton("Choose…", theme: theme, isDisabled: store.isImportingPackage) {
                    store.previewLocalEspansoImport()
                }
            case .git:
                SheetTextField(label: "Git URL", placeholder: "https://github.com/org/repo.git", text: $gitURL, theme: theme, mono: true)
                    .frame(minWidth: 180, maxWidth: .infinity)
                    .layoutPriority(2)
                SheetTextField(label: "Package", placeholder: "Optional", text: $gitPackageName, theme: theme, mono: true)
                    .frame(minWidth: 180, maxWidth: .infinity)
                    .layoutPriority(1)
                fetchButton("Fetch Git Package", theme: theme, isDisabled: store.isImportingPackage || gitURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                    store.previewGitEspansoPackage(url: gitURL, packageName: gitPackageName)
                }
            case .hub:
                SheetTextField(label: "Hub name", placeholder: "lorem", text: $hubPackageName, theme: theme, mono: true)
                    .frame(minWidth: 180, maxWidth: .infinity)
                    .layoutPriority(2)
                SheetTextField(label: "Version", placeholder: "Latest", text: $hubVersion, theme: theme, mono: true)
                    .frame(minWidth: 180, maxWidth: .infinity)
                    .layoutPriority(1)
                fetchButton("Fetch Hub Package", theme: theme, isDisabled: store.isImportingPackage || hubPackageName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                    store.previewHubEspansoPackage(name: hubPackageName, version: hubVersion)
                }
            }
        }
    }

    private func fetchButton(_ title: String, theme: JanusTheme, isDisabled: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .m, weight: .semibold, horizontalPadding: 18, verticalPadding: 10))
            .disabled(isDisabled)
    }

    @ViewBuilder
    private func preview(theme: JanusTheme) -> some View {
        if store.isImportingPackage {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("Building preview…")
                    .janusFont(theme, .m)
                    .foregroundStyle(theme.muted)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        } else if let result = store.pendingImportResult {
            ImportPreviewCard(result: result, sourceLabel: store.pendingImportSourceLabel, diff: store.pendingPackageUpdateDiff, theme: theme)
        } else {
            Text("Choose a local file or folder, a Git URL, or an Espanso Hub package to preview the import.")
                .janusFont(theme, .m)
                .foregroundStyle(theme.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .padding(.horizontal, 18)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    // MARK: Other sources

    private func selectSource(_ option: MigrationSource) {
        guard option != source else { return }
        source = option
        filePath = ""
        report = nil
        loadError = nil
        conversions = [:]
        aiConvertedItemIDs = []
        suggestingConstructIDs = []
        reportGeneration += 1
    }

    private var unsupportedRemaining: Int {
        report?.items.filter { $0.status == .unsupported && conversions[$0.id] == nil }.count ?? 0
    }

    private var readyCount: Int {
        guard let report else { return 0 }
        return report.items.count - unsupportedRemaining
    }

    private var migrationStatus: String {
        guard report != nil else { return loadError == nil ? "" : "Nothing to import yet" }
        let ready = readyCount == 1 ? "1 snippet ready" : "\(readyCount) snippets ready"
        switch unsupportedRemaining {
        case 0: return ready
        case 1: return "\(ready) · 1 unsupported item listed above"
        default: return "\(ready) · \(unsupportedRemaining) unsupported items listed above"
        }
    }

    private func migrationControls(theme: JanusTheme) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            SheetTextField(label: "Export file", placeholder: source.examplePath, text: $filePath, theme: theme, mono: true)
                .onSubmit { loadTypedPath() }
                .frame(minWidth: 220, maxWidth: .infinity)
            Button("Choose…") {
                if let url = store.chooseMigrationFile(for: source) {
                    filePath = (url.path as NSString).abbreviatingWithTildeInPath
                    load(url)
                }
            }
            .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .m, weight: .semibold, horizontalPadding: 18, verticalPadding: 9))
            .help("Choose a \(source.label) export")
        }
    }

    private func loadTypedPath() {
        let trimmed = filePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        load(URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath))
    }

    private func load(_ url: URL) {
        conversions = [:]
        aiConvertedItemIDs = []
        suggestingConstructIDs = []
        reportGeneration += 1
        do {
            report = try store.migrationReport(for: source, at: url)
            loadError = nil
        } catch {
            report = nil
            loadError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    @ViewBuilder
    private func migrationReportView(theme: JanusTheme) -> some View {
        if let report {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Compatibility report")
                            .janusFont(theme, .l, .bold)
                        Text(report.summary)
                            .janusFont(theme, .s)
                            .foregroundStyle(theme.muted)
                    }
                    .frame(minWidth: 200, maxWidth: .infinity, alignment: .leading)
                    StatusCapsule(label: "Scripts never run during import", color: theme.ok, theme: theme, fillOpacity: 0.14, horizontalPadding: 10, verticalPadding: 3)
                }

                StatGrid(theme: theme, stats: [
                    ("Supported", "\(report.count(.supported))", theme.ok),
                    ("Converted", "\(report.count(.converted))", theme.accent),
                    ("Needs review", "\(report.count(.needsReview))", theme.warn),
                    ("Unsupported", "\(report.count(.unsupported))", theme.bad)
                ])
                .padding(.top, 14)

                if !report.warnings.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(report.warnings, id: \.self) { warning in
                            Label(warning, systemImage: "exclamationmark.triangle")
                                .janusFont(theme, .xs)
                                .foregroundStyle(theme.warn)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, 12)
                }

                VStack(spacing: 0) {
                    ForEach(report.constructs) { construct in
                        constructRow(construct, in: report, theme: theme)
                    }
                }
                .padding(.top, 14)
            }
            .padding(.vertical, 16)
            .padding(.horizontal, 18)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        } else {
            Text(loadError ?? "Choose a \(source.label) export to see what carries over. Janus reads it as data, and nothing changes until you import.")
                .janusFont(theme, .m)
                .foregroundStyle(loadError == nil ? theme.muted : theme.warn)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .padding(.horizontal, 18)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    @ViewBuilder
    private func constructRow(_ construct: MigrationConstruct, in report: MigrationReport, theme: JanusTheme) -> some View {
        let unsupportedItems = report.items.filter { construct.itemIDs.contains($0.id) && $0.status == .unsupported }
        let isSuggested = construct.status == .unsupported && !unsupportedItems.isEmpty
            && unsupportedItems.allSatisfy { conversions[$0.id] != nil }
        let isSuggesting = suggestingConstructIDs.contains(construct.id)
        let status: MigrationStatus = isSuggested ? .needsReview : construct.status

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                Text(construct.source.count > 36 ? String(construct.source.prefix(35)) + "…" : construct.source)
                    .janusFont(theme, .s, mono: true)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.vertical, 3)
                    .padding(.horizontal, 9)
                    .janusSurface(theme.field, cornerRadius: 7, border: theme.line)
                JanusGlyphView(glyph: .arrowRight, size: 14)
                    .foregroundStyle(theme.faint)
                Text(isSuggested
                    ? (unsupportedItems.contains { aiConvertedItemIDs.contains($0.id) }
                        ? "✦ Suggested conversion · arrives disabled for review"
                        : "Suggested conversion · arrives disabled for review")
                    : construct.equivalent)
                    .janusFont(theme, .s)
                    .foregroundStyle(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minWidth: 150, maxWidth: .infinity, alignment: .leading)
                if construct.status == .unsupported, !unsupportedItems.isEmpty {
                    if isSuggesting {
                        ProgressView()
                            .controlSize(.mini)
                            .accessibilityLabel("Suggesting a conversion")
                    } else if isSuggested {
                        Button("Undo") {
                            for item in unsupportedItems {
                                conversions[item.id] = nil
                                aiConvertedItemIDs.remove(item.id)
                            }
                        }
                        .buttonStyle(.plain)
                        .janusFont(theme, .xs, .emphasized)
                        .foregroundStyle(theme.muted)
                        .fixedSize()
                        .help("Leave these snippets out of the import")
                    } else {
                        Button("✦ Suggest conversion") {
                            suggestConversion(for: construct, items: unsupportedItems, source: report.source)
                        }
                        .buttonStyle(.plain)
                        .janusFont(theme, .xs, .emphasized)
                        .foregroundStyle(theme.accent)
                        .lineLimit(1)
                        .fixedSize()
                        .help(store.canSuggestMigrationConversionsWithAI
                            ? "Propose a Janus template. It arrives disabled for review."
                            : "Propose a Janus template from fixed mappings. It arrives disabled for review.")
                    }
                }
                StatusCapsule(label: status.label, color: color(for: status, theme: theme), theme: theme, fillOpacity: 0.15)
            }

            if isSuggested, let first = unsupportedItems.first, let template = conversions[first.id] {
                Text(first.snippet.title + ": " + template.replacingOccurrences(of: "\t", with: "⇥").replacingOccurrences(of: "\n", with: "⏎ "))
                    .janusFont(theme, .xs, mono: true)
                    .foregroundStyle(theme.faint)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
                    .padding(.leading, 2)
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
        .accessibilityElement(children: .contain)
    }

    private func suggestConversion(for construct: MigrationConstruct, items: [MigrationItem], source: MigrationSource) {
        let generation = reportGeneration
        suggestingConstructIDs.insert(construct.id)
        Task { @MainActor in
            for item in items where conversions[item.id] == nil {
                let suggestion = await store.suggestMigrationConversion(for: item, source: source)
                // Another file or source replaced the report meanwhile; drop the result.
                guard reportGeneration == generation else { return }
                conversions[item.id] = suggestion.template
                if suggestion.usedAI { aiConvertedItemIDs.insert(item.id) }
            }
            if reportGeneration == generation {
                suggestingConstructIDs.remove(construct.id)
            }
        }
    }

    private func color(for status: MigrationStatus, theme: JanusTheme) -> Color {
        switch status {
        case .supported: theme.ok
        case .converted: theme.accent
        case .needsReview: theme.warn
        case .unsupported: theme.bad
        }
    }
}

private enum ImportTab: CaseIterable {
    case local
    case git
    case hub

    var label: String {
        switch self {
        case .local: "Local"
        case .git: "Git"
        case .hub: "Espanso Hub"
        }
    }
}

private struct ImportPreviewCard: View {
    @EnvironmentObject private var store: JanusStore
    var result: EspansoImportResult
    var sourceLabel: String
    var diff: PackageUpdateDiff?
    var theme: JanusTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                TintIconTile(systemImage: result.packageRecord == nil ? "doc.text" : "shippingbox", theme: theme, size: theme.s(40), cornerRadius: 11, glyphSize: 17)
                VStack(alignment: .leading, spacing: 0) {
                    if let package = result.packageRecord {
                        Text(package.title)
                            .janusFont(theme, .l, .bold)
                        Text(package.packageDescription.isEmpty ? package.name : package.packageDescription)
                            .janusFont(theme, .s)
                            .foregroundStyle(theme.muted)
                            .padding(.top, 2)
                        Text([package.name, package.version, package.author].compactMap { $0 }.joined(separator: " · "))
                            .janusFont(theme, .xs)
                            .foregroundStyle(theme.faint)
                            .padding(.top, 5)
                    } else {
                        Text(sourceLabel.isEmpty ? "Local YAML" : sourceLabel)
                            .janusFont(theme, .l, .bold)
                        Text("Espanso matches")
                            .janusFont(theme, .s)
                            .foregroundStyle(theme.muted)
                            .padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
            }

            StatGrid(theme: theme, stats: [
                ("Snippets", "\(result.snippets.count)", theme.text),
                ("Actions", "\(result.snippets.filter { $0.insertionMode == .action }.count)", theme.text),
                ("Review", "\(result.snippets.filter { $0.trust == .packageReviewRequired }.count)", theme.warn),
                ("Warnings", "\(result.warnings.count)", result.warnings.isEmpty ? theme.text : theme.warn)
            ])
            .padding(.top, 14)

            if let diff {
                VStack(alignment: .leading, spacing: 10) {
                    StatGrid(theme: theme, stats: [
                        ("Added", "\(diff.added.count)", theme.text),
                        ("Changed", "\(diff.changed.count)", theme.text),
                        ("Removed", "\(diff.removed.count)", theme.text),
                        ("Unsafe", diff.hasUnsafeChanges ? "Yes" : "No", diff.hasUnsafeChanges ? theme.warn : theme.text)
                    ])
                    if diff.hasUnsafeChanges {
                        Label("Review required: this update changes trust, actions, dynamic templates, regex triggers, app scopes, or provenance.", systemImage: "exclamationmark.triangle")
                            .janusFont(theme, .xs, .semibold)
                            .foregroundStyle(theme.warn)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(theme.warn.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    ForEach(diff.changed.prefix(6)) { change in
                        HStack(spacing: 10) {
                            Text(change.after.title)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text((change.reviewReasons.isEmpty ? ["Content"] : change.reviewReasons).joined(separator: ", "))
                                .foregroundStyle(theme.muted)
                                .lineLimit(1)
                        }
                        .janusFont(theme, .xs)
                    }
                }
                .padding(.top, 12)
            }

            if !result.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(result.warnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .janusFont(theme, .xs)
                            .foregroundStyle(theme.warn)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 12)
            }

            VStack(spacing: 0) {
                ForEach(result.snippets.prefix(12)) { snippet in
                    HStack(spacing: 10) {
                        Text(snippet.title)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(SnippetDisplay.primaryTrigger(snippet, defaultPrefix: store.library.manifest.settings.defaultPrefix))
                            .janusFont(theme, .s, mono: true)
                            .foregroundStyle(theme.muted)
                            .lineLimit(1)
                        TrustBadge(trust: snippet.trust, theme: theme)
                    }
                    .janusFont(theme, .s)
                    .padding(.vertical, 9)
                    .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                }
                if result.snippets.count > 12 {
                    Text("+ \(result.snippets.count - 12) more")
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.faint)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 9)
                        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                }
            }
            .padding(.top, 14)

            if let readme = result.readmeMarkdown, !readme.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    SectionLabel(text: "README", theme: theme, weight: .emphasized)
                    Text(readme)
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.muted)
                        .textSelection(.enabled)
                        .lineLimit(12)
                }
                .padding(.top, 12)
            }
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 18)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// Four value/label tiles on the `field` well.
private struct StatGrid: View {
    var theme: JanusTheme
    var stats: [(label: String, value: String, color: Color)]

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 8), count: 4), spacing: 8) {
            ForEach(stats, id: \.label) { stat in
                VStack(alignment: .leading, spacing: 0) {
                    Text(stat.value)
                        .janusFont(theme, .xl, .bold)
                        .foregroundStyle(stat.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(stat.label)
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.faint)
                        .lineLimit(1)
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.field, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// A source app: a colored initial tile and its name; selected is `tint` with a `tintLine` ring.
private struct SourceChip: View {
    var source: MigrationSource
    var isSelected: Bool
    var theme: JanusTheme
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                InitialTile(text: source.initial, color: Color(hex: source.tileHex), size: theme.s(24), cornerRadius: 7, fontSize: 11)
                Text(source.label)
                    .janusFont(theme, .s, .semibold)
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.leading, 6)
            .padding(.trailing, 14)
            .padding(.vertical, 6)
            .background {
                Capsule(style: .continuous)
                    .fill(isSelected ? theme.tint : (isHovered ? theme.hover : .clear))
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(isSelected ? theme.tintLine : theme.line, lineWidth: 1)
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .accessibilityLabel(source.label)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}
