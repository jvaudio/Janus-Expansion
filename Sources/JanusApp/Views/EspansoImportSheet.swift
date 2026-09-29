import JanusCore
import SwiftUI

/// Import Espanso: preview snippets and package actions before adding them to Janus.
struct EspansoImportSheet: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedTab = ImportTab.local
    @State private var gitURL = ""
    @State private var gitPackageName = ""
    @State private var hubPackageName = ""
    @State private var hubVersion = ""

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)

        VStack(spacing: 0) {
            SheetHeader(
                systemImage: "arrow.down",
                title: "Import Espanso",
                subtitle: "Preview snippets and package actions before adding them to Janus.",
                theme: theme
            )

            HuggingScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    CapsuleSegmented(
                        options: ImportTab.allCases.map { SegmentOption(value: $0, label: $0.label) },
                        selection: $selectedTab,
                        theme: theme,
                        segmentHorizontalPadding: 16,
                        accessibilityLabel: "Import source"
                    )

                    sourceControls(theme: theme)

                    preview(theme: theme)
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 16)
            }

            SheetFooter(theme: theme) {
                Text(footerStatus)
                    .font(theme.font(.xs))
                    .foregroundStyle(theme.muted)
                    .lineLimit(2)
                Spacer(minLength: 8)
                CancelButton(theme: theme)
                Button("Import") {
                    store.commitPendingEspansoImport()
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .m, weight: .emphasized, horizontalPadding: 22, verticalPadding: 9))
                .disabled(store.pendingImportResult == nil || store.isImportingPackage)
            }
        }
        .onboardingAnchor(.importEspanso)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Import Espanso")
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
                        .font(theme.font(.xs, .emphasized))
                        .foregroundStyle(theme.faint)
                    Button {
                        store.previewLocalEspansoImport()
                    } label: {
                        Text(store.pendingImportSourceLabel.isEmpty ? "Choose a .yml file or package folder" : store.pendingImportSourceLabel)
                            .font(theme.font(.m, mono: true))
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
                    .font(theme.font(.m))
                    .foregroundStyle(theme.muted)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        } else if let result = store.pendingImportResult {
            ImportPreviewCard(result: result, sourceLabel: store.pendingImportSourceLabel, diff: store.pendingPackageUpdateDiff, theme: theme)
        } else {
            Text("Choose a local file or folder, a Git URL, or an Espanso Hub package to preview the import.")
                .font(theme.font(.m))
                .foregroundStyle(theme.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .padding(.horizontal, 18)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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
                            .font(theme.font(.l, .bold))
                        Text(package.packageDescription.isEmpty ? package.name : package.packageDescription)
                            .font(theme.font(.s))
                            .foregroundStyle(theme.muted)
                            .padding(.top, 2)
                        Text([package.name, package.version, package.author].compactMap { $0 }.joined(separator: " · "))
                            .font(theme.font(.xs))
                            .foregroundStyle(theme.faint)
                            .padding(.top, 5)
                    } else {
                        Text(sourceLabel.isEmpty ? "Local YAML" : sourceLabel)
                            .font(theme.font(.l, .bold))
                        Text("Espanso matches")
                            .font(theme.font(.s))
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
                            .font(theme.font(.xs, .semibold))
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
                        .font(theme.font(.xs))
                    }
                }
                .padding(.top, 12)
            }

            if !result.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(result.warnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .font(theme.font(.xs))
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
                            .font(theme.font(.s, mono: true))
                            .foregroundStyle(theme.muted)
                            .lineLimit(1)
                        TrustBadge(trust: snippet.trust, theme: theme)
                    }
                    .font(theme.font(.s))
                    .padding(.vertical, 9)
                    .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                }
                if result.snippets.count > 12 {
                    Text("+ \(result.snippets.count - 12) more")
                        .font(theme.font(.xs))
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
                        .font(theme.font(.xs))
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
                        .font(theme.font(.xl, .bold))
                        .foregroundStyle(stat.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(stat.label)
                        .font(theme.font(.xs))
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
