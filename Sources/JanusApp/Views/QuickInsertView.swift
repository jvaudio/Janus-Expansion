import JanusCore
import SwiftUI

struct QuickInsertView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Quick Insert", systemImage: "text.magnifyingglass")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Close") {
                    dismiss()
                }
            }

            HStack {
                TextField("Search snippets, triggers, tags, folders, packages...", text: $store.quickInsertSearch)
                    .textFieldStyle(.roundedBorder)
                    .focused($searchFocused)
                Button(store.quickInsertContext.selectedText == nil ? "Use Selection" : "Selection Used") {
                    store.useSelectionForQuickInsert()
                }
                .disabled(store.quickInsertContext.selectedText != nil)
            }

            List {
                if store.quickInsertSearch.isEmpty, !store.quickInsertRecommendations.isEmpty {
                    Section("Recommended") {
                        ForEach(store.quickInsertRecommendations) { recommendation in
                            if let snippet = store.quickInsertSnippet(for: recommendation) {
                                QuickInsertRow(snippet: snippet, reason: recommendation.reasons.first) { insert(snippet) }
                            }
                        }
                    }
                }
                if store.quickInsertSearch.isEmpty, !store.quickInsertRecent.isEmpty {
                    Section("Recent") { ForEach(store.quickInsertRecent) { snippet in QuickInsertRow(snippet: snippet) { insert(snippet) } } }
                }
                Section(store.quickInsertSearch.isEmpty ? "All Snippets" : "Search Results") {
                    ForEach(store.quickInsertResults.prefix(30)) { snippet in
                        QuickInsertRow(snippet: snippet) { insert(snippet) }
                    }
                }
            }
            .listStyle(.inset)
        }
        .padding(18)
        .frame(width: 680, height: 560)
        .onboardingAnchor(.quickInsert)
        .accessibilityLabel("Quick Insert sheet")
        .onAppear { searchFocused = true }
    }

    private func insert(_ snippet: Snippet) {
                    guard snippet.trust == .trusted, snippet.insertionMode != .action else {
                        store.selectedSnippetID = snippet.id
                        dismiss()
                        return
                    }
                    store.insertQuickSnippet(snippet)
    }
}

private struct QuickInsertRow: View {
    @EnvironmentObject private var store: JanusStore
    var snippet: Snippet
    var reason: String? = nil
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(snippet.title)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    QuickTrustLabel(trust: snippet.trust)
                }

                Text(preview)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                if !snippet.assets.isEmpty {
                    HStack { ForEach(snippet.assets.prefix(3)) { AssetThumbnail(asset: $0) } }
                }

                if let reason { Label(reason, systemImage: "sparkles").font(.caption2).foregroundStyle(.blue) }

                HStack(spacing: 6) {
                    Label(insertionModeLabel, systemImage: insertionModeIcon)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    ForEach(snippet.triggers.prefix(3)) { trigger in
                        Text(CompiledSnippetMatcher.effectiveTrigger(
                            trigger,
                            defaultPrefix: store.library.manifest.settings.defaultPrefix
                        ))
                        .font(.caption2.monospaced())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }

                    if let folderName {
                        Label(folderName, systemImage: "folder")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    if let package = snippet.packageProvenance?.packageName {
                        Label(package, systemImage: "shippingbox")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    if let provenanceLabel {
                        Label(provenanceLabel, systemImage: "link")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    if !snippet.appScopes.isEmpty {
                        let evaluation = store.currentAppScopeEvaluation(for: snippet)
                        Label(appScopeLabel(evaluation), systemImage: appScopeIcon(evaluation))
                            .font(.caption2)
                            .foregroundStyle(appScopeColor(evaluation))
                    }

                    Spacer()

                    if snippet.insertionMode == .action || snippet.trust != .trusted {
                        Text("Review before insert")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }
            }
            .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
    }

    private var preview: String {
        ExpansionRenderer.render(
            snippet: snippet,
            library: store.library,
            defaultPrefix: store.library.manifest.settings.defaultPrefix
        ).text
            .replacingOccurrences(of: "\n", with: " ")
    }

    private var folderName: String? {
        guard let folderID = snippet.folderID else { return nil }
        return store.library.manifest.folders.first { $0.id == folderID }?.name
    }

    private var provenanceLabel: String? {
        if let sourcePath = snippet.packageProvenance?.sourcePath, !sourcePath.isEmpty {
            return sourcePath
        }

        guard let packageID = snippet.packageProvenance?.packageID,
              let package = store.library.manifest.packages.first(where: { $0.id == packageID })
        else { return nil }

        return sourceLabel(package.source)
    }

    private var insertionModeLabel: String {
        switch snippet.insertionMode {
        case .plainText:
            return "Plain"
        case .markdown:
            return "Markdown"
        case .richText:
            return "Rich"
        case .action:
            return "Action"
        }
    }

    private var insertionModeIcon: String {
        switch snippet.insertionMode {
        case .plainText:
            return "text.alignleft"
        case .markdown:
            return "text.badge.checkmark"
        case .richText:
            return "doc.richtext"
        case .action:
            return "play.square"
        }
    }

    private func sourceLabel(_ source: PackageSource) -> String {
        switch source {
        case .espansoHub(let name):
            return "Hub: \(name)"
        case .git(let url):
            return "Git: \(url)"
        case .local(let path):
            return path
        }
    }

    private func appScopeLabel(_ evaluation: AppScopeEvaluation) -> String {
        switch evaluation.status {
        case .unrestricted:
            return "All apps"
        case .missingFocusedApplication:
            return "App unknown"
        case .allowedByMatchingRule:
            return "Current app"
        case .blockedByMatchingRule:
            return "Blocked here"
        case .allowedByDefaultNoMatch:
            return "No scope match"
        }
    }

    private func appScopeIcon(_ evaluation: AppScopeEvaluation) -> String {
        evaluation.isAllowed ? "scope" : "nosign"
    }

    private func appScopeColor(_ evaluation: AppScopeEvaluation) -> Color {
        evaluation.isAllowed ? .blue : .orange
    }
}

private struct AssetThumbnail: View {
    var asset: SnippetAsset
    var body: some View {
        Group {
            if let data = SnippetAssetStore.data(for: asset), let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFit()
            } else { Image(systemName: "photo.badge.exclamationmark") }
        }
        .frame(width: 44, height: 32).background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
        .accessibilityLabel(asset.accessibilityDescription)
    }
}

private struct QuickTrustLabel: View {
    var trust: TrustState

    var body: some View {
        Text(label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    private var label: String {
        switch trust {
        case .trusted:
            return "Trusted"
        case .untrusted:
            return "Blocked"
        case .packageReviewRequired:
            return "Review"
        case .disabled:
            return "Off"
        }
    }

    private var color: Color {
        switch trust {
        case .trusted:
            return .green
        case .untrusted:
            return .red
        case .packageReviewRequired:
            return .orange
        case .disabled:
            return .secondary
        }
    }
}
