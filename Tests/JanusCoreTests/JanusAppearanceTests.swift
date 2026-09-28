import Foundation
import Testing
@testable import JanusCore

@Suite("Janus 27 appearance settings")
struct JanusAppearanceTests {
    @Test("Text scale snaps to the four supported sizes")
    func normalizesTextScale() {
        #expect(UITextScale.normalized(1.0) == 1.0)
        #expect(UITextScale.normalized(1.2) == 1.15)
        #expect(UITextScale.normalized(1.42) == 1.5)
        #expect(UITextScale.normalized(3) == 1.5)
        #expect(UITextScale.normalized(.nan) == UITextScale.defaultValue)
    }

    @Test("Text scale steps stay within the supported range")
    func stepsTextScale() {
        #expect(UITextScale.larger(than: 1.15) == 1.3)
        #expect(UITextScale.larger(than: 1.5) == 1.5)
        #expect(UITextScale.smaller(than: 1.15) == 1.0)
        #expect(UITextScale.smaller(than: 1.0) == 1.0)
        #expect(UITextScale.label(for: 1.3) == "X-Large")
        #expect(UITextScale.percentLabel(for: 1.15) == "115%")
    }

    @Test("Legacy accent hex values map to the nearest named accent")
    func mapsLegacyAccentHex() {
        #expect(JanusAccentName.nearest(toHex: "#7C6DFF") == .iris)
        #expect(JanusAccentName.nearest(toHex: "#007AFF") == .iris)
        #expect(JanusAccentName.nearest(toHex: "#30D158") == .teal)
        #expect(JanusAccentName.nearest(toHex: "#FF9F0A") == .ember)
        #expect(JanusAccentName.nearest(toHex: "#FF3B30") == .ember)
        #expect(JanusAccentName.nearest(toHex: "#8E8E93") == .graphite)
        #expect(JanusAccentName.nearest(toHex: "not a color") == .iris)
    }

    @Test("Settings default to Large text and the Iris accent")
    func defaultsToLargeText() {
        let settings = JanusSettings()
        #expect(settings.uiTextScale == 1.15)
        #expect(settings.accentName == .iris)
    }

    @Test("Manifests without Janus 27 fields migrate from the legacy accent")
    func migratesOlderSettings() throws {
        let json = ##"{"defaultPrefix":":","accentColorHex":"#FF9F0A"}"##
        let settings = try JSONDecoder().decode(JanusSettings.self, from: Data(json.utf8))
        #expect(settings.accentName == .ember)
        #expect(settings.uiTextScale == UITextScale.defaultValue)
    }

    @Test("Janus 27 appearance fields round-trip through the manifest")
    func roundTripsAppearance() throws {
        var settings = JanusSettings()
        settings.accentName = .graphite
        settings.uiTextScale = 1.5
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(JanusSettings.self, from: data)
        #expect(decoded.accentName == .graphite)
        #expect(decoded.uiTextScale == 1.5)
    }
}
