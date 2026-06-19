import JanusCore
import SwiftUI

struct EspansoImportSheet: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab = ImportTab.local
    @State private var gitURL = ""
    @State private var gitPackageName = ""
    @State private var hubPackageName = ""
    @State private var hubVersion = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Import Espanso")
                        .font(.title3.weight(.semibold))
                    Text("Preview snippets and package actions before adding them to Janus.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") {
                    dismiss()
                }
            }

            Picker("Import Source", selection: $selectedTab) {
                ForEach(ImportTab.allCases, id: \.self) { tab in
                    Text(tab.label).tag(tab)
                }
            }
            .pickerStyle(.segmented)

            sourceControls

            Divider()

            preview

            HStack {
                Text(store.packageImportStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                Button {
                    store.commitPendingEspansoImport()
                } label: {
                    Label("Import", systemImage: "checkmark.circle")
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.pendingImportResult == nil || store.isImportingPackage)
            }
        }
        .padding(22)
        .frame(width: 680, height: 560)
        .onboardingAnchor(.importEspanso)
        .accessibilityLabel("Import Espanso sheet")
    }

    @ViewBuilder
    private var sourceControls: some View {
        switch selectedTab {
        case .local:
            VStack(alignment: .leading, spacing: 10) {
                Text("Choose a `.yml` / `.yaml` file or an Espanso package folder containing `_manifest.yml` and `package.yml`.")
                    .foregroundStyle(.secondary)
                Button {
                    store.previewLocalEspansoImport()
                } label: {
                    Label("Choose File or Folder", systemImage: "folder")
                }
                .disabled(store.isImportingPackage)
            }
        case .git:
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Git URL")
                    TextField("https://github.com/org/repo.git", text: $gitURL)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Package")
                    TextField("Optional when repository contains one package", text: $gitPackageName)
                        .textFieldStyle(.roundedBorder)
                }
            }
            Button {
                store.previewGitEspansoPackage(url: gitURL, packageName: gitPackageName)
            } label: {
                Label("Fetch Git Package", systemImage: "arrow.down.circle")
            }
            .disabled(store.isImportingPackage || gitURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        case .hub:
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Hub Name")
                    TextField("lorem", text: $hubPackageName)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Version")
                    TextField("Optional latest", text: $hubVersion)
                        .textFieldStyle(.roundedBorder)
                }
            }
            Button {
                store.previewHubEspansoPackage(name: hubPackageName, version: hubVersion)
            } label: {
                Label("Fetch Hub Package", systemImage: "shippingbox")
            }
            .disabled(store.isImportingPackage || hubPackageName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    @ViewBuilder
    private var preview: some View {
        if store.isImportingPackage {
            HStack(spacing: 10) {
                ProgressView()
                Text("Building preview...")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let result = store.pendingImportResult {
            ImportPreview(result: result, sourceLabel: store.pendingImportSourceLabel, diff: store.pendingPackageUpdateDiff)
        } else {
            ContentUnavailableView(
                "No Preview",
                systemImage: "square.and.arrow.down",
                description: Text("Select a local file/folder, Git URL, or Hub package to preview the import.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct ImportPreview: View {
    var result: EspansoImportResult
    var sourceLabel: String
    var diff: PackageUpdateDiff?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let package = result.packageRecord {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(package.title)
                            .font(.headline)
                        Text(package.packageDescription.isEmpty ? package.name : package.packageDescription)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            Label(package.name, systemImage: "shippingbox")
                            if let version = package.version {
                                Text(version)
                            }
                            if let author = package.author {
                                Text(author)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                } else {
                    Label(sourceLabel.isEmpty ? "Local YAML" : sourceLabel, systemImage: "doc.text")
                        .font(.headline)
                }

                HStack(spacing: 14) {
                    PreviewStat(title: "Snippets", value: "\(result.snippets.count)")
                    PreviewStat(title: "Actions", value: "\(result.snippets.filter { $0.insertionMode == .action }.count)")
                    PreviewStat(title: "Review", value: "\(result.snippets.filter { $0.trust == .packageReviewRequired }.count)")
                    PreviewStat(title: "Warnings", value: "\(result.warnings.count)")
                }

                if let diff {
                    PackageDiffSummary(diff: diff)
                }

                if !result.warnings.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Warnings")
                            .font(.subheadline.weight(.semibold))
                        ForEach(result.warnings, id: \.self) { warning in
                            Label(warning, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        }
                    }
                    .font(.caption)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Snippets")
                        .font(.subheadline.weight(.semibold))
                    ForEach(result.snippets.prefix(12)) { snippet in
                        HStack {
                            Text(snippet.title)
                                .lineLimit(1)
                            Spacer()
                            Text(snippet.triggers.first?.value ?? "")
                                .foregroundStyle(.secondary)
                            TrustLabel(trust: snippet.trust)
                        }
                        .font(.caption)
                    }
                }

                if let readme = result.readmeMarkdown, !readme.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("README")
                            .font(.subheadline.weight(.semibold))
                        Text(readme)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct PackageDiffSummary: View {
    var diff: PackageUpdateDiff

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                PreviewStat(title: "Added", value: "\(diff.added.count)")
                PreviewStat(title: "Changed", value: "\(diff.changed.count)")
                PreviewStat(title: "Removed", value: "\(diff.removed.count)")
                PreviewStat(title: "Unsafe", value: diff.hasUnsafeChanges ? "Yes" : "No")
            }

            if diff.hasUnsafeChanges {
                Label("Review required: this update changes trust, actions, dynamic templates, regex triggers, app scopes, or provenance.", systemImage: "checkmark.shield")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if !diff.added.isEmpty {
                PackageSnippetChangeList(title: "Added", snippets: Array(diff.added.prefix(6)))
            }

            ForEach(diff.changed.prefix(6)) { change in
                HStack {
                    Text(change.after.title)
                    Spacer()
                    ForEach(change.reviewReasons.isEmpty ? ["Content"] : change.reviewReasons, id: \.self) { reason in
                        Text(reason)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if !diff.removed.isEmpty {
                PackageSnippetChangeList(title: "Removed", snippets: Array(diff.removed.prefix(6)))
            }
        }
        .padding(10)
        .background(Color.orange.opacity(diff.hasUnsafeChanges ? 0.10 : 0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

private struct PackageSnippetChangeList: View {
    var title: String
    var snippets: [PackageSnippetChange]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))

            ForEach(snippets) { snippet in
                HStack {
                    Text(snippet.title)
                        .lineLimit(1)
                    Spacer()
                    if snippet.reviewReasons.isEmpty {
                        Text(snippet.triggerSummary.joined(separator: ", "))
                            .lineLimit(1)
                    } else {
                        ForEach(snippet.reviewReasons, id: \.self) { reason in
                            Text(reason)
                        }
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }
}

private struct PreviewStat: View {
    var title: String
    var value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.title3.weight(.semibold))
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(minWidth: 78, alignment: .leading)
    }
}

private struct TrustLabel: View {
    var trust: TrustState

    var body: some View {
        Text(label)
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
    }

    private var label: String {
        switch trust {
        case .trusted: "Trusted"
        case .untrusted: "Blocked"
        case .packageReviewRequired: "Review"
        case .disabled: "Off"
        }
    }

    private var color: Color {
        switch trust {
        case .trusted: .green
        case .untrusted: .red
        case .packageReviewRequired: .orange
        case .disabled: .secondary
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
