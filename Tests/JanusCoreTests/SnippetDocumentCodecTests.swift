import Foundation
import Testing
@testable import JanusCore

@Suite("Snippet document codec")
struct SnippetDocumentCodecTests {
    @Test("round trips Markdown with frontmatter metadata")
    func roundTrip() throws {
        let id = UUID()
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let snippet = Snippet(
            id: id,
            title: "Greeting",
            tagIDs: [UUID(uuidString: "00000000-0000-0000-0000-000000000201")!],
            triggers: [SnippetTrigger(kind: .prefix, value: "gm", usesDefaultPrefix: true)],
            channelID: UUID(uuidString: "00000000-0000-0000-0000-000000000302")!,
            markdown: "Good morning $|$",
            insertionMode: .markdown,
            updatedAt: date
        )

        let encoded = try SnippetDocumentCodec.encode(snippet)
        let decoded = try SnippetDocumentCodec.decode(encoded)

        #expect(decoded == snippet)
        #expect(encoded.hasPrefix("---\n"))
        #expect(encoded.contains("\"title\" : \"Greeting\""))
    }

    @Test("rejects documents without frontmatter")
    func rejectsMissingFrontmatter() throws {
        #expect(throws: SnippetDocumentError.missingFrontmatter) {
            try SnippetDocumentCodec.decode("plain markdown")
        }
    }

    @Test("decodes old settings without theme fields")
    func decodesOldSettingsDefaults() throws {
        let json = """
        {
          "defaultPrefix": ":",
          "expansionEnabled": true,
          "richPasteEnabled": true,
          "packageActionsRequireTrust": true
        }
        """.data(using: .utf8)!

        let settings = try JSONDecoder().decode(JanusSettings.self, from: json)

        #expect(settings.appearanceMode == .system)
        #expect(settings.accentColorHex == "#7C6DFF")
        #expect(settings.usageTrackingEnabled)
        #expect(settings.snippetSuggestionsEnabled)
        #expect(settings.dismissedSuggestionIDs.isEmpty)
        #expect(settings.githubBranch == "main")
        #expect(settings.editorFontFamily == .automatic)
        #expect(settings.editorFontSize == 14)
        #expect(settings.editorFontAffectsPreview)
        #expect(settings.uiFontFamily == .system)
        #expect(settings.uiFontSize == 13)
        #expect(!settings.aiAssistance.isEnabled)
    }

    @Test("decodes old libraries without usage metrics")
    func decodesOldLibraryDefaults() throws {
        let json = """
        {
          "manifest": {
            "settings": {
              "defaultPrefix": ":",
              "expansionEnabled": true
            },
            "folders": [],
            "tags": [],
            "packages": [],
            "appRules": []
          },
          "snippets": []
        }
        """.data(using: .utf8)!

        let library = try JSONDecoder().decode(JanusLibrary.self, from: json)

        #expect(library.usageMetrics.isEmpty)
        #expect(library.manifest.settings.usageTrackingEnabled)
        #expect(library.manifest.aiDrafts.isEmpty)
        #expect(library.manifest.actionPermissionGrants.isEmpty)
    }

    @Test("decodes old actions without key macro fields")
    func decodesOldActionDefaults() throws {
        let json = """
        {
          "kind": "keyMacro",
          "source": "tab",
          "timeoutSeconds": 3
        }
        """.data(using: .utf8)!

        let action = try JSONDecoder().decode(ActionDefinition.self, from: json)

        #expect(action.kind == .keyMacro)
        #expect(action.keyMacro == nil)
        #expect(action.requestedCapabilities.isEmpty)
    }

    @Test("decodes old action grants without high risk review field")
    func decodesOldActionGrantDefaults() throws {
        let snippetID = UUID()
        let json = """
        {
          "snippetID": "\(snippetID.uuidString)",
          "capabilities": ["javaScript"],
          "grantedAt": "2026-01-01T00:00:00Z"
        }
        """.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let grant = try decoder.decode(ActionPermissionGrant.self, from: json)

        #expect(grant.snippetID == snippetID)
        #expect(grant.capabilities == [.javaScript])
        #expect(!grant.allowsReviewedHighRiskKeyMacros)
    }

    @Test("decodes old packages without pin fields")
    func decodesOldPackageDefaults() throws {
        let json = """
        {
          "name": "medical",
          "title": "Medical",
          "source": {
            "espansoHub": {
              "name": "medical"
            }
          },
          "version": "1.0.0"
        }
        """.data(using: .utf8)!

        let package = try JSONDecoder().decode(PackageRecord.self, from: json)

        #expect(!package.isPinned)
        #expect(package.pinnedVersion == nil)
    }

    @Test("validates and normalizes theme hex colors")
    func validatesThemeHex() {
        #expect(ThemeColorValidator.normalizedHex("#7C6DFF") == "#7C6DFF")
        #expect(ThemeColorValidator.normalizedHex("abc") == "#AABBCC")
        #expect(ThemeColorValidator.normalizedHex("#12") == nil)
        #expect(ThemeColorValidator.normalizedHex("nope") == nil)
    }

    @Test("clamps editor font sizes")
    func clampsEditorFontSizes() {
        #expect(EditorFontSizeValidator.clamped(8) == 11)
        #expect(EditorFontSizeValidator.clamped(16) == 16)
        #expect(EditorFontSizeValidator.clamped(42) == 24)
        #expect(UIFontSizeValidator.clamped(8) == 11)
        #expect(UIFontSizeValidator.clamped(15) == 15)
        #expect(UIFontSizeValidator.clamped(42) == 18)
    }

    @Test("round trips accent color through library JSON")
    func roundTripsAccentColor() throws {
        let library = JanusLibrary(
            manifest: LibraryManifest(
                settings: JanusSettings(
                    appearanceMode: .dark,
                    accentColorHex: "#EE46BC",
                    editorFontFamily: .serif,
                    editorFontSize: 18,
                    editorFontAffectsPreview: false,
                    uiFontFamily: .rounded,
                    uiFontSize: 16
                )
            )
        )

        let data = try JSONEncoder().encode(library)
        let decoded = try JSONDecoder().decode(JanusLibrary.self, from: data)

        #expect(decoded.manifest.settings.appearanceMode == .dark)
        #expect(decoded.manifest.settings.accentColorHex == "#EE46BC")
        #expect(decoded.manifest.settings.editorFontFamily == .serif)
        #expect(decoded.manifest.settings.editorFontSize == 18)
        #expect(!decoded.manifest.settings.editorFontAffectsPreview)
        #expect(decoded.manifest.settings.uiFontFamily == .rounded)
        #expect(decoded.manifest.settings.uiFontSize == 16)
    }
}
