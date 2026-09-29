import AppKit
import JanusCore
import SwiftUI

/// Which Channels or Packages card is open. The first card starts open, as in the design.
private enum SettingsCardExpansion: Equatable {
    case automatic
    case none
    case item(UUID)

    func openID(first: UUID?) -> UUID? {
        switch self {
        case .automatic: first
        case .none: nil
        case let .item(id): id
        }
    }
}

// MARK: - Channels

/// Channels: the Personal channel and each subscription as an expandable card.
struct ChannelsSettingsPage: View {
    @EnvironmentObject private var store: JanusStore
    var theme: JanusTheme
    @State private var expansion = SettingsCardExpansion.automatic
    @State private var openStamp = Date()

    var body: some View {
        let summaries = store.channelSummaries
        let openID = expansion.openID(first: summaries.first?.id)

        VStack(alignment: .leading, spacing: 18) {
            SettingsInfoBar(
                text: "Team channels are read-only subscriptions. Your Personal snippets stay separate from shared updates.",
                theme: theme
            )

            VStack(spacing: 10) {
                ForEach(summaries) { summary in
                    let isOpen = summary.id == openID
                    ExpandableSettingsCard(
                        systemImage: summary.channel.kind.settingsSystemImage,
                        name: summary.channel.name,
                        meta: meta(for: summary.channel),
                        subtitle: subtitle(for: summary),
                        status: status(for: summary.channel),
                        isOpen: isOpen,
                        openStamp: openStamp,
                        theme: theme,
                        help: summary.channel.provenanceNote
                    ) {
                        toggle(summary.id, isOpen: isOpen)
                    } details: {
                        channelDetails(summary)
                    }
                }
            }
        }
    }

    private func toggle(_ id: UUID, isOpen: Bool) {
        openStamp = Date()
        expansion = isOpen ? .none : .item(id)
    }

    @ViewBuilder
    private func channelDetails(_ summary: LibraryChannelSummary) -> some View {
        let channel = summary.channel
        let isOwned = channel.editRights == .readWrite
        let reviewCount = store.settingsReviewCount(for: summary)

        SettingsCallout(
            title: isOwned ? "You own this channel" : "Read-only subscription",
            message: isOwned
                ? "Snippets live on this Mac and only leave it if you turn on Sync."
                : "Updates come from the owner. Your edits save to Personal and never overwrite the source.",
            fill: isOwned ? theme.ok.opacity(0.10) : theme.tint,
            theme: theme
        )

        SettingsFactGrid(theme: theme) {
            SettingsFactTile(label: "Trust policy", value: channel.trustPolicy.label, theme: theme)
            SettingsFactTile(label: "Update policy", value: channel.updatePolicy.label, theme: theme)
            SettingsFactTile(label: "Snippets", value: "\(summary.snippetCount)", theme: theme)
            SettingsFactTile(label: "Review required", value: "\(reviewCount)", valueColor: reviewCount > 0 ? theme.warn : nil, theme: theme)
        }

        SettingsCardActions {
            if reviewCount > 0 {
                Button(reviewCount == 1 ? "Review 1 snippet" : "Review \(reviewCount) snippets") {
                    store.selectChannel(channel.id)
                    SettingsOpener.showMainWindow()
                }
                .buttonStyle(SettingsCardPill.primary(theme))
                .help("Show this channel's snippets in the main window")
            } else if isOwned {
                Button("No reviews") {}
                    .buttonStyle(SettingsCardPill.primary(theme))
                    .disabled(true)
            }

            if isOwned {
                Button("Export…") {}
                    .buttonStyle(SettingsCardPill.outline(theme))
                    .disabled(true)
                    .help("Channel export isn't available yet.")
            } else {
                let package = store.library.manifest.packages.first { $0.channelID == channel.id }
                Button("Check for Updates") {
                    if let package {
                        ImportSheetRouter.shared.isHostedInSettings = true
                        store.previewPackageUpdate(package)
                    }
                }
                .buttonStyle(SettingsCardPill.outline(theme))
                .disabled(package == nil || package?.isPinned == true)
                .help(package == nil ? "Team channel updates arrive from the owner." : "Preview the package's latest version before applying it.")
            }
        } trailing: {
            if !isOwned {
                Button("Unsubscribe") {
                    store.unsubscribeChannel(channel.id)
                }
                .buttonStyle(SettingsCardPill.destructive(theme))
                .help("Remove this channel and its snippets from Janus")
            }
        }
    }

    private func meta(for channel: LibraryChannel) -> String {
        channel.kind == .personal ? "Local · This Mac" : "channel: \(channel.settingsSlug)"
    }

    private func subtitle(for summary: LibraryChannelSummary) -> String {
        let snippets = summary.snippetCount == 1 ? "1 snippet" : "\(summary.snippetCount) snippets"
        if summary.channel.kind == .personal {
            let reviewCount = store.settingsReviewCount(for: summary)
            return reviewCount > 0 ? "\(snippets) · \(reviewCount) awaiting review" : snippets
        }
        return [summary.channel.owner.map { SettingsText.cleanedAuthor($0.name) }, snippets]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    private func status(for channel: LibraryChannel) -> SettingsCardStatus {
        channel.editRights == .readWrite
            ? SettingsCardStatus(label: channel.editRights.label, color: theme.ok, fill: theme.ok.opacity(0.14))
            : SettingsCardStatus(label: channel.editRights.label, color: theme.muted, fill: theme.surface)
    }
}

// MARK: - Packages

/// Packages: each installed Espanso package as an expandable card with trust and update actions.
struct PackagesSettingsPage: View {
    @EnvironmentObject private var store: JanusStore
    var theme: JanusTheme
    @State private var expansion = SettingsCardExpansion.automatic
    @State private var openStamp = Date()

    var body: some View {
        let packages = store.library.manifest.packages
        let openID = expansion.openID(first: packages.first?.id)

        VStack(alignment: .leading, spacing: 18) {
            SettingsInfoBar(
                text: "Packages arrive review-required. Shell and dynamic actions stay blocked until you trust the package.",
                theme: theme
            )

            if packages.isEmpty {
                GroupedCard(theme: theme, cornerRadius: 18) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("No packages installed")
                            .janusFont(theme, .l, .emphasized)
                        Text("Import an Espanso package to manage its trust and updates here.")
                            .janusFont(theme, .s)
                            .foregroundStyle(theme.muted)
                    }
                    .padding(.vertical, 16)
                    .padding(.horizontal, 18)
                }
            } else {
                VStack(spacing: 10) {
                    ForEach(packages) { package in
                        let isOpen = package.id == openID
                        ExpandableSettingsCard(
                            systemImage: "shippingbox",
                            name: package.title,
                            meta: versionLabel(for: package),
                            subtitle: subtitle(for: package),
                            status: package.trust == .trusted
                                ? SettingsCardStatus(label: "Trusted", color: theme.ok, fill: theme.ok.opacity(0.14))
                                : SettingsCardStatus(label: "Review required", color: theme.warn, fill: theme.warn.opacity(0.15)),
                            isOpen: isOpen,
                            openStamp: openStamp,
                            theme: theme,
                            help: package.packageDescription.isEmpty ? nil : package.packageDescription
                        ) {
                            openStamp = Date()
                            expansion = isOpen ? .none : .item(package.id)
                        } details: {
                            packageDetails(package)
                        }
                    }
                }
            }

            SettingsGroup(title: "Trust policy", theme: theme) {
                SettingsToggleRow(
                    title: "Require trust for package actions",
                    subtitle: "Shell and dynamic actions from packages stay blocked until you trust the package.",
                    isOn: Binding(
                        get: { store.library.manifest.settings.packageActionsRequireTrust },
                        set: { store.library.manifest.settings.packageActionsRequireTrust = $0 }
                    ),
                    theme: theme
                )
            }
        }
    }

    @ViewBuilder
    private func packageDetails(_ package: PackageRecord) -> some View {
        let isTrusted = package.trust == .trusted
        let snapshots = store.library.manifest.packageRollbackSnapshots
            .filter { $0.package.id == package.id }
            .sorted { $0.capturedAt > $1.capturedAt }
        let reviewCount = reviewCount(for: package)

        SettingsCallout(
            title: isTrusted ? "Package is trusted" : "Review required before actions run",
            message: isTrusted
                ? "Snippets and dynamic actions run without prompting."
                : "Text can expand, but shell or dynamic actions are blocked until you trust it.",
            fill: isTrusted ? theme.ok.opacity(0.10) : theme.warn.opacity(0.10),
            theme: theme
        )

        ForEach(package.warnings, id: \.self) { warning in
            Text("\(Image(systemName: "exclamationmark.triangle")) \(warning)")
                .janusFont(theme, .xs, .semibold)
                .foregroundStyle(theme.warn)
                .fixedSize(horizontal: false, vertical: true)
        }

        SettingsFactGrid(theme: theme) {
            SettingsFactTile(label: "Source", value: sourceLabel(for: package), theme: theme)
            SettingsFactTile(label: "Snippets", value: "\(snippetCount(for: package))", theme: theme)
            SettingsFactTile(label: "Pending reviews", value: "\(reviewCount)", valueColor: reviewCount > 0 ? theme.warn : nil, theme: theme)
            SettingsFactTile(label: "Snapshots", value: "\(snapshots.count)", theme: theme)
        }

        SettingsCardActions {
            if isTrusted {
                Button("Revoke Trust") {
                    store.revokePackageTrust(package.id)
                }
                .buttonStyle(SettingsCardPill.outline(theme))
                .help("Return this package to review-required; its actions stop running until you trust it again.")
            } else {
                Button("Trust Package") {
                    store.trustPackage(package.id)
                }
                .buttonStyle(SettingsCardPill.primary(theme))
                .help("Allow this package's snippets and dynamic actions to run")
            }

            Button("Update") {
                ImportSheetRouter.shared.isHostedInSettings = true
                store.previewPackageUpdate(package)
            }
            .buttonStyle(SettingsCardPill.outline(theme))
            .disabled(package.isPinned)
            .help(package.isPinned ? "Unpin this package before checking for updates." : "Preview package updates before applying them.")

            Button(package.isPinned ? "Unpin" : "Pin Version") {
                store.setPackagePinned(package.id, isPinned: !package.isPinned)
            }
            .buttonStyle(SettingsCardPill.outline(theme))

            if !snapshots.isEmpty {
                Button("Restore Snapshot") {
                    store.rollbackPackage(package.id)
                }
                .buttonStyle(SettingsCardPill.outline(theme))
                .help("Restore the most recent snapshot. Right-click to pick an older one.")
                .contextMenu {
                    ForEach(snapshots) { snapshot in
                        Button("Restore Package from \(snapshot.capturedAt.formatted(date: .abbreviated, time: .shortened))\(snapshot.package.version.map { " (v\($0))" } ?? "")") {
                            store.rollbackPackage(snapshotID: snapshot.id)
                        }
                    }
                }
            }
        } trailing: {
            Button("Uninstall") {
                store.uninstallPackage(package.id)
            }
            .buttonStyle(SettingsCardPill.destructive(theme))
            .help("Remove this package and its snippets. A snapshot is kept so you can restore it.")
        }
    }

    private func reviewCount(for package: PackageRecord) -> Int {
        if let summary = store.channelSummaries.first(where: { $0.id == package.channelID }) {
            return store.settingsReviewCount(for: summary)
        }
        return store.pendingReviewCount(for: package)
    }

    private func snippetCount(for package: PackageRecord) -> Int {
        store.library.snippets.filter { $0.packageProvenance?.packageID == package.id }.count
    }

    private func versionLabel(for package: PackageRecord) -> String {
        guard let version = package.version?.trimmingCharacters(in: .whitespaces), !version.isEmpty else {
            return "no version"
        }
        return version.first?.isNumber == true ? "v\(version)" : version
    }

    private func subtitle(for package: PackageRecord) -> String {
        [package.author.map(SettingsText.cleanedAuthor), sourceKind(for: package)]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private func sourceKind(for package: PackageRecord) -> String {
        switch package.source {
        case .espansoHub: "Espanso Hub"
        case .git: "Git"
        case .local: "Local folder"
        }
    }

    private func sourceLabel(for package: PackageRecord) -> String {
        switch package.source {
        case let .espansoHub(name): "Espanso Hub: \(name)"
        case let .git(url): "Git: \(url)"
        case let .local(path): "Local: \(path)"
        }
    }
}

// MARK: - Card parts

struct SettingsCardStatus {
    var label: String
    var color: Color
    var fill: Color
}

/// A Channels or Packages card: a header row that toggles the card open, and the expanded details.
private struct ExpandableSettingsCard<Details: View>: View {
    var systemImage: String
    var name: String
    var meta: String
    var subtitle: String
    var status: SettingsCardStatus
    var isOpen: Bool
    var openStamp: Date
    var theme: JanusTheme
    var help: String?
    var toggle: () -> Void
    @ViewBuilder var details: Details
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 14) {
                    TintIconTile(
                        systemImage: systemImage,
                        theme: theme,
                        size: theme.s(38),
                        cornerRadius: 10,
                        glyphSize: theme.size(.m) * 0.85
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(name)
                                .janusFont(theme, .l, .emphasized)
                                .lineLimit(1)
                            Text(meta)
                                .janusFont(theme, .xs, mono: true)
                                .foregroundStyle(theme.faint)
                                .lineLimit(1)
                        }
                        Text(subtitle)
                            .janusFont(theme, .s)
                            .foregroundStyle(theme.muted)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    StatusCapsule(
                        label: status.label,
                        color: status.color,
                        theme: theme,
                        textStyle: .xs,
                        weight: .emphasized,
                        horizontalPadding: 11,
                        verticalPadding: 3,
                        fill: status.fill
                    )
                    Text("›")
                        .janusFont(theme, .m)
                        .foregroundStyle(theme.faint)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isOpen)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 18)
                .background(isHovered ? theme.hover : .clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .help(help ?? "")
            .accessibilityLabel("\(name), \(status.label)")
            .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
            .accessibilityHint(isOpen ? "Collapses the details" : "Shows the details and actions")

            if isOpen {
                VStack(alignment: .leading, spacing: 12) {
                    details
                }
                .padding(.top, 4)
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
                .janusEntrance(.disclosure, stamp: openStamp)
            }
        }
        .padding(1)
        .background(theme.group, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(isOpen ? theme.tintLine : theme.line, lineWidth: 1)
                .animation(.easeOut(duration: 0.15), value: isOpen)
        }
    }
}

/// The tinted explanation at the top of an open card: bold title, an em dash, then the message.
private struct SettingsCallout: View {
    var title: String
    var message: String
    var fill: Color
    var theme: JanusTheme

    var body: some View {
        (Text(title).font(theme.font(.s, .bold)) + Text(" — \(message)"))
            .janusFont(theme, .s, lineHeight: 1.5)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 13)
            .padding(.horizontal, 15)
            .background(fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Card action pills; the trailing (destructive) pill is pushed to the far edge.
private struct SettingsCardActions<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                leading
                Spacer(minLength: 0)
                trailing
            }
            FlowLayout(spacing: 8, rowSpacing: 8) {
                leading
                trailing
            }
        }
    }
}

/// The card action pills: 7×15 padding with a 1pt border (transparent on the primary pill).
private enum SettingsCardPill {
    static func primary(_ theme: JanusTheme) -> PillButtonStyle {
        PillButtonStyle(theme: theme, kind: .primary, textStyle: .s, weight: .emphasized, horizontalPadding: 16, verticalPadding: 8)
    }

    static func outline(_ theme: JanusTheme) -> PillButtonStyle {
        PillButtonStyle(theme: theme, kind: .outline, textStyle: .s, weight: .emphasized, horizontalPadding: 15, verticalPadding: 7)
    }

    static func destructive(_ theme: JanusTheme) -> PillButtonStyle {
        PillButtonStyle(theme: theme, kind: .destructive, textStyle: .s, weight: .emphasized, horizontalPadding: 15, verticalPadding: 7)
    }
}

enum SettingsText {
    /// Package authors are often "Name (https://site)"; the cards show just the name.
    static func cleanedAuthor(_ author: String) -> String {
        author
            .replacingOccurrences(of: #"\s*\((https?://|www\.)[^)]*\)"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }
}

private extension LibraryChannelKind {
    var settingsSystemImage: String {
        switch self {
        case .personal: "person.crop.circle"
        case .team: "person.2"
        case .package: "shippingbox"
        }
    }
}

private extension LibraryChannel {
    /// The channel's short id: the package name for package channels, otherwise the name in kebab case.
    var settingsSlug: String {
        switch source {
        case let .espansoHub(name)?:
            return name
        case let .git(url)?:
            return URL(string: url)?.deletingPathExtension().lastPathComponent ?? url
        case let .local(path)?:
            return URL(fileURLWithPath: path).lastPathComponent
        case nil:
            return name
                .lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
                .joined(separator: "-")
        }
    }
}
