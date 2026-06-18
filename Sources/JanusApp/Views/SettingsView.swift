import JanusCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: JanusStore
    @State private var accentHexDraft = ""
    @State private var accentHexInvalid = false

    var body: some View {
        TabView {
            general
                .tabItem { Label("General", systemImage: "gearshape") }

            permissions
                .tabItem { Label("Permissions", systemImage: "hand.raised") }

            sync
                .tabItem { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }

            theme
                .tabItem { Label("Theme", systemImage: "paintpalette") }

            packages
                .tabItem { Label("Packages", systemImage: "shippingbox") }
        }
        .frame(width: 620, height: 420)
        .padding()
        .preferredColorScheme(JanusTheme.preferredColorScheme(for: store.library.manifest.settings.appearanceMode))
        .sheet(isPresented: $store.isImportSheetPresented) {
            EspansoImportSheet()
                .environmentObject(store)
        }
        .onAppear {
            accentHexDraft = store.library.manifest.settings.accentColorHex
        }
    }

    private var general: some View {
        Form {
            TextField("Default prefix", text: Binding(
                get: { store.library.manifest.settings.defaultPrefix },
                set: { store.library.manifest.settings.defaultPrefix = $0 }
            ))

            Toggle("Enable expansion", isOn: Binding(
                get: { store.library.manifest.settings.expansionEnabled },
                set: { store.library.manifest.settings.expansionEnabled = $0 }
            ))

            Toggle("Prefer rich paste when available", isOn: Binding(
                get: { store.library.manifest.settings.richPasteEnabled },
                set: { store.library.manifest.settings.richPasteEnabled = $0 }
            ))
        }
        .padding()
    }

    private var permissions: some View {
        PermissionsPane(expansionService: store.expansionService, activeTriggerSummary: store.activeTriggerSummary) {
            store.refreshExpansionPermission(prompt: true)
        } runManualExpansionTest: {
            store.runManualExpansionTest()
        }
    }

    private var sync: some View {
        Form {
            Section("GitHub Repository") {
                TextField("Remote URL", text: Binding(
                    get: { store.library.manifest.settings.githubRemote ?? "" },
                    set: { store.updateGitHubRemote($0) }
                ))
                .textFieldStyle(.roundedBorder)

                LabeledContent("Status", value: store.syncStatus)
                LabeledContent("Indicator") {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(syncIndicatorColor)
                            .frame(width: 9, height: 9)
                        Text(store.syncState.label)
                    }
                }

                Button {
                    store.startGitHubSync()
                } label: {
                    Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                }
            }

            Section("Setup") {
                Text("1. Create a private GitHub repository for Janus, for example `janus-snippets`.")
                Text("2. Paste the repository clone URL above. SSH URLs work if your SSH key is already added to GitHub. HTTPS URLs work if Git can use a cached GitHub credential or personal access token.")
                Text("3. Before syncing from Janus, verify the URL in Terminal with `git ls-remote <repo-url>`. Janus disables interactive Git prompts, so credentials need to be available first.")
                Text("4. Click Sync Now. Janus stores `library.json` in the repository, pulls remote changes, merges snippets by newest update time, commits, and pushes to `main`.")
                Text("Do not put tokens in the remote URL. Use SSH, Git Credential Manager, or the macOS Git credential helper instead.")
                    .foregroundStyle(.secondary)
                Link("GitHub authentication docs", destination: URL(string: "https://docs.github.com/en/authentication")!)
            }
        }
        .padding()
    }

    private var syncIndicatorColor: Color {
        switch store.syncState {
        case .synced:
            return .green
        case .unsynced:
            return .orange
        case .checking, .syncing:
            return .blue
        case .error:
            return .red
        case .notConfigured:
            return .secondary
        }
    }

    private var theme: some View {
        Form {
            Section("Appearance") {
                Picker("Mode", selection: Binding(
                    get: { store.library.manifest.settings.appearanceMode },
                    set: { store.updateAppearanceMode($0) }
                )) {
                    ForEach(AppearanceMode.allCases, id: \.self) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("Accent Color") {
                TextField("Hex value", text: Binding(
                    get: { accentHexDraft },
                    set: { value in
                        accentHexDraft = value
                        accentHexInvalid = !store.updateAccentColorHex(value)
                    }
                ))
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    if let normalized = ThemeColorValidator.normalizedHex(accentHexDraft) {
                        accentHexDraft = normalized
                        _ = store.updateAccentColorHex(normalized)
                        accentHexInvalid = false
                    }
                }

                if accentHexInvalid {
                    Text("Enter a valid 3 or 6 digit hex color, such as #7C6DFF.")
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                HStack(spacing: 10) {
                    ForEach(accentSwatches, id: \.self) { hex in
                        Button {
                            accentHexDraft = hex
                            _ = store.updateAccentColorHex(hex)
                            accentHexInvalid = false
                        } label: {
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 24, height: 24)
                                .overlay {
                                    Circle()
                                        .stroke(store.library.manifest.settings.accentColorHex == hex ? Color.primary : Color.clear, lineWidth: 2)
                                }
                        }
                        .buttonStyle(.plain)
                        .help(hex)
                    }
                }

                HStack(spacing: 12) {
                    Text("Preview")
                        .foregroundStyle(.secondary)
                    Text(":gm")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(hex: store.library.manifest.settings.accentColorHex))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(hex: store.library.manifest.settings.accentColorHex).opacity(0.18), in: Capsule())
                    Button("Primary Action") {}
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: store.library.manifest.settings.accentColorHex))
                }
            }
        }
        .padding()
    }

    private var accentSwatches: [String] {
        ["#7C6DFF"] + store.library.manifest.tags.map(\.colorHex)
    }

    private var packages: some View {
        Form {
            Toggle("Require trust for package actions", isOn: Binding(
                get: { store.library.manifest.settings.packageActionsRequireTrust },
                set: { store.library.manifest.settings.packageActionsRequireTrust = $0 }
            ))

            if store.library.manifest.packages.isEmpty {
                ContentUnavailableView("No Packages", systemImage: "shippingbox", description: Text("Import an Espanso package to manage trust and updates here."))
            } else {
                ForEach(store.library.manifest.packages) { package in
                    PackageSettingsRow(package: package)
                }
            }
        }
        .padding()
    }
}

private struct PackageSettingsRow: View {
    @EnvironmentObject private var store: JanusStore
    var package: PackageRecord

    var body: some View {
        Section(package.title) {
            LabeledContent("Name", value: package.name)
            if let version = package.version {
                LabeledContent("Version", value: version)
            }
            if let author = package.author {
                LabeledContent("Author", value: author)
            }
            LabeledContent("Source", value: sourceLabel)
            LabeledContent("Trust", value: package.trust.rawValue)
            LabeledContent("Snippets", value: "\(snippetCount)")

            if !package.packageDescription.isEmpty {
                Text(package.packageDescription)
                    .foregroundStyle(.secondary)
            }

            if !package.warnings.isEmpty {
                DisclosureGroup("Warnings (\(package.warnings.count))") {
                    ForEach(package.warnings, id: \.self) { warning in
                        Text(warning)
                            .foregroundStyle(.orange)
                    }
                }
            }

            HStack {
                Button {
                    store.previewPackageUpdate(package)
                } label: {
                    Label("Update", systemImage: "arrow.triangle.2.circlepath")
                }

                Button {
                    store.trustPackage(package.id)
                } label: {
                    Label("Trust Package", systemImage: "checkmark.shield")
                }
                .disabled(package.trust == .trusted)

                Button(role: .destructive) {
                    store.uninstallPackage(package.id)
                } label: {
                    Label("Uninstall", systemImage: "trash")
                }
            }
        }
    }

    private var snippetCount: Int {
        store.library.snippets.filter { $0.packageProvenance?.packageID == package.id }.count
    }

    private var sourceLabel: String {
        switch package.source {
        case let .espansoHub(name):
            return "Espanso Hub: \(name)"
        case let .git(url):
            return "Git: \(url)"
        case let .local(path):
            return "Local: \(path)"
        }
    }
}

private struct PermissionsPane: View {
    @ObservedObject var expansionService: ExpansionService
    var activeTriggerSummary: String
    var refresh: () -> Void
    var runManualExpansionTest: () -> Void

    var body: some View {
        Form {
            LabeledContent("Accessibility", value: expansionService.isAccessibilityTrusted ? "Granted" : "Required")
            LabeledContent("Input Monitoring", value: expansionService.isInputMonitoringTrusted ? "Granted" : "Required")
            LabeledContent("Post Events", value: expansionService.isPostEventTrusted ? "Granted" : "Required")
            LabeledContent("Expansion Monitor", value: expansionService.isMonitoring ? "Running" : "Stopped")
            LabeledContent("Monitor Source", value: expansionService.monitorSource)
            LabeledContent("Observed Keys", value: "\(expansionService.observedKeyCount)")
            LabeledContent("Last Key", value: expansionService.lastObservedInput)
            LabeledContent("Active Triggers", value: activeTriggerSummary)
            LabeledContent("Last Status", value: expansionService.lastExpansionStatus)

            Button("Refresh Permissions") {
                refresh()
            }

            Button("Test :gm Expansion") {
                runManualExpansionTest()
            }

            Text("Janus needs Input Monitoring to see typed shortcuts, Accessibility/Post Events to delete the trigger and paste the expansion.")
                .foregroundStyle(.secondary)
        }
        .padding()
    }
}
