import Compression
import Foundation
import Testing
@testable import JanusCore

@Suite("Import & Migrate")
struct MigrationImporterTests {
    // MARK: TextExpander

    private let textExpanderPlist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
        <key>groupInfo</key>
        <dict><key>groupName</key><string>Work Snippets</string></dict>
        <key>snippetsTE2</key>
        <array>
            <dict>
                <key>abbreviation</key><string>;hi</string>
                <key>label</key><string>Greeting</string>
                <key>plainText</key><string>Hi %filltext:name=Name:default=there%, see you %@+3D%Y-%m-%d.%|</string>
                <key>snippetType</key><integer>0</integer>
            </dict>
            <dict>
                <key>abbreviation</key><string>;size</string>
                <key>label</key><string>Size</string>
                <key>plainText</key><string>Size: %fillpopup:name=Size:Small:default=Medium:Large%</string>
                <key>snippetType</key><integer>0</integer>
            </dict>
            <dict>
                <key>abbreviation</key><string>;sig</string>
                <key>label</key><string>Signature</string>
                <key>plainText</key><string>Best, Jerry</string>
                <key>snippetType</key><integer>0</integer>
            </dict>
            <dict>
                <key>abbreviation</key><string>;reply</string>
                <key>label</key><string>Reply</string>
                <key>plainText</key><string>Thanks!%fillpart:name=Attachment:default=no% I attached %clipboard.%fillpartend% %snippet:;sig%</string>
                <key>snippetType</key><integer>0</integer>
            </dict>
            <dict>
                <key>abbreviation</key><string>;form</string>
                <key>label</key><string>Form</string>
                <key>plainText</key><string>Name%key:tab%Email</string>
                <key>snippetType</key><integer>0</integer>
            </dict>
            <dict>
                <key>abbreviation</key><string>;ip</string>
                <key>label</key><string>IP address</string>
                <key>plainText</key><string>curl -s ifconfig.me</string>
                <key>snippetType</key><integer>3</integer>
            </dict>
            <dict>
                <key>abbreviation</key><string>;off</string>
                <key>label</key><string>Discount</string>
                <key>plainText</key><string>Take 50% off today, 100%sure.</string>
                <key>snippetType</key><integer>0</integer>
            </dict>
        </array>
    </dict>
    </plist>
    """

    @Test("reads a TextExpander plist and converts its macros")
    func textExpander() throws {
        let report = try MigrationImporter.report(source: .textExpander, data: Data(textExpanderPlist.utf8), fileName: "Work Snippets.textexpander")

        #expect(report.items.count == 7)
        #expect(report.summary == "TextExpander export · 7 snippets in 1 group")
        #expect(report.count(.supported) == 2)
        #expect(report.count(.converted) == 3)
        #expect(report.count(.needsReview) == 1)
        #expect(report.count(.unsupported) == 1)

        let greeting = try #require(report.items.first { $0.snippet.title == "Greeting" })
        #expect(greeting.snippet.markdown == "Hi {{field:name|default=there}}, see you {{date+3:yyyy-MM-dd}}.\(CursorHint.marker)")
        #expect(greeting.snippet.triggers.first?.value == ";hi")
        #expect(greeting.snippet.trust == .trusted)
        #expect(greeting.groupName == "Work Snippets")
        #expect(TemplateParser.parse(greeting.snippet.markdown).issues.isEmpty)

        let size = try #require(report.items.first { $0.snippet.title == "Size" })
        let sizeField = try #require(TemplateParser.formFields(in: size.snippet.markdown).first)
        #expect(sizeField.kind == .dropdown)
        #expect(sizeField.options == ["Small", "Medium", "Large"])
        #expect(sizeField.defaultValue == "Medium")

        let reply = try #require(report.items.first { $0.snippet.title == "Reply" })
        #expect(reply.snippet.markdown.contains("{{#optional attachment"))
        #expect(reply.snippet.markdown.contains("{{clipboard}}"))
        #expect(reply.snippet.markdown.hasSuffix("{{snippet:;sig}}"))
        #expect(TemplateParser.parse(reply.snippet.markdown).issues.isEmpty)

        let form = try #require(report.items.first { $0.snippet.title == "Form" })
        #expect(form.status == .unsupported)
        #expect(form.unsupportedFragments == ["%key:tab%"])

        let script = try #require(report.items.first { $0.snippet.title == "IP address" })
        #expect(script.snippet.insertionMode == .action)
        #expect(script.snippet.action?.kind == .shell)
        #expect(script.snippet.trust == .disabled)

        let discount = try #require(report.items.first { $0.snippet.title == "Discount" })
        #expect(discount.snippet.markdown == "Take 50% off today, 100%sure.")
        #expect(discount.status == .supported)

        let rows = Dictionary(uniqueKeysWithValues: report.constructs.map { ($0.id, $0) })
        #expect(rows["te.filltext"]?.equivalent == "Text field {{name}}")
        #expect(rows["te.fillpopup"]?.source == "%fillpopup:…%")
        #expect(rows["te.datemath"]?.source == "%@+3D%Y-%m-%d")
        #expect(rows["te.datemath"]?.equivalent == "Date · +3 days")
        #expect(rows["te.snippet"]?.status == .supported)
        #expect(rows["te.key"]?.equivalent == "Keystroke inside text — no equivalent")
        #expect(rows["te.key"]?.status == .unsupported)
        #expect(rows["script.shell script"]?.equivalent == "Kept as a disabled action for review")
    }

    @Test("commits folders, trust, review records, and suggested conversions without granting anything")
    func commit() throws {
        let report = try MigrationImporter.report(source: .textExpander, data: Data(textExpanderPlist.utf8), fileName: "Work Snippets.textexpander")
        var library = JanusLibrary()
        let form = try #require(report.items.first { $0.status == .unsupported })

        let skipped = MigrationCommitService.commit(report, into: &library)
        #expect(skipped.count == 6)
        #expect(!library.snippets.contains { $0.id == form.id })
        #expect(library.manifest.folders.contains { $0.name == "Work Snippets" })
        #expect(library.manifest.actionPermissionGrants.isEmpty)
        #expect(library.manifest.reviewRecords.count == 1)

        var withConversion = JanusLibrary()
        let conversion = try #require(MigrationConversionService.deterministicConversion(for: form))
        #expect(conversion == "Name\tEmail")
        let ids = MigrationCommitService.commit(report, conversions: [form.id: conversion], into: &withConversion)
        #expect(ids.count == 7)
        let converted = try #require(withConversion.snippets.first { $0.id == form.id })
        #expect(converted.trust == .disabled)
        #expect(converted.markdown == "Name\tEmail")
        #expect(withConversion.manifest.reviewRecords.contains { $0.snippetID == form.id && $0.kind == .importedSnippetReview })
        #expect(withConversion.manifest.actionPermissionGrants.isEmpty)

        let folderCount = withConversion.manifest.folders.count
        _ = MigrationCommitService.commit(report, into: &withConversion)
        #expect(withConversion.manifest.folders.count == folderCount)
    }

    @Test("validates model-proposed conversions")
    func validatesAIConversions() throws {
        let item = MigrationItem(
            snippet: Snippet(title: "Keys", triggers: [], markdown: "Save%key:cmd+s%"),
            status: .unsupported,
            originalText: "Save%key:cmd+s%",
            unsupportedFragments: ["%key:cmd+s%"]
        )
        #expect(MigrationConversionService.deterministicConversion(for: item) == nil)
        #expect(MigrationConversionService.removalConversion(for: item) == "Save")
        #expect(MigrationConversionService.validatedAIConversion("Save {{clipboard}}", for: item) == "Save {{clipboard}}")
        #expect(MigrationConversionService.validatedAIConversion("Save%key:cmd+s%", for: item) == nil)
        #expect(MigrationConversionService.validatedAIConversion("Save {{nope:x}}", for: item) == nil)
        #expect(MigrationConversionService.validatedAIConversion("   ", for: item) == nil)
    }

    @Test("reads a TextExpander CSV export without a header")
    func textExpanderCSV() throws {
        let csv = ";addr,\"12 Market St\nScranton, PA\",Address\n;date,\"%B %e, %Y\",Long date\n"
        let report = try MigrationImporter.report(source: .textExpander, data: Data(csv.utf8), fileName: "Group.csv")
        #expect(report.items.count == 2)
        #expect(report.items[0].snippet.markdown == "12 Market St\nScranton, PA")
        #expect(report.items[0].snippet.title == "Address")
        #expect(report.items[1].snippet.markdown == "{{date:MMMM d, yyyy}}")
        #expect(report.constructs.first?.source == "abbreviation, content, label")
    }

    // MARK: Alfred

    @Test("reads an Alfred snippets archive with keyword affixes and placeholders")
    func alfred() throws {
        let snippet = """
        {"alfredsnippet":{"snippet":"Pasted: {clipboard} on {date +2d:yyyy-MM-dd}{cursor} {snippet:sig} {random:UUID}","uid":"1","name":"Paste","keyword":"paste"}}
        """
        let signature = """
        {"alfredsnippet":{"snippet":"Cheers","uid":"2","name":"Sig","keyword":"sig"}}
        """
        let info = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>snippetkeywordprefix</key><string>!</string><key>snippetkeywordsuffix</key><string></string></dict></plist>
        """
        let archive = ZipFixture.make([
            ("Paste [1].json", Data(snippet.utf8), true),
            ("Sig [2].json", Data(signature.utf8), false),
            ("info.plist", Data(info.utf8), false),
            ("__MACOSX/._Sig [2].json", Data("junk".utf8), false)
        ])

        let report = try MigrationImporter.report(source: .alfred, data: archive, fileName: "Alfred.alfredsnippets")
        #expect(report.items.count == 2)
        let paste = try #require(report.items.first { $0.snippet.title == "Paste" })
        #expect(paste.snippet.triggers.first?.value == "!paste")
        #expect(paste.snippet.markdown.hasPrefix("Pasted: {{clipboard}} on {{date+2:yyyy-MM-dd}}\(CursorHint.marker) {{snippet:!sig}}"))
        #expect(paste.status == .unsupported)
        #expect(paste.unsupportedFragments == ["{random:UUID}"])
        #expect(report.constructs.contains { $0.id == "alfred.datemath" && $0.equivalent == "Date · +2 days" })
    }

    // MARK: Raycast

    @Test("reads a Raycast export, turning arguments into fields and resolving nested snippets")
    func raycast() throws {
        let json = """
        [
          {"name": "Intro", "text": "Hi {argument name=\\"to\\" default=\\"team\\"}, {date format=\\"MMM d\\"} {snippet name=\\"sig\\"} {clipboard}{cursor}", "keyword": "intro"},
          {"name": "sig", "text": "— Jerry"},
          {"name": "Pick", "text": "Size {argument name=\\"size\\" options=\\"S, M, L\\"} {date offset=\\"+1M\\" format=\\"yyyy\\"} {clipboard | uppercase}"}
        ]
        """
        let report = try MigrationImporter.report(source: .raycast, data: Data(json.utf8), fileName: "raycast-snippets.json")
        #expect(report.items.count == 3)

        let intro = try #require(report.items.first { $0.snippet.title == "Intro" })
        #expect(intro.snippet.markdown == "Hi {{field:to|default=team}}, {{date:MMM d}} — Jerry {{clipboard}}\(CursorHint.marker)")
        #expect(intro.status == .converted)
        #expect(TemplateParser.parse(intro.snippet.markdown).issues.isEmpty)

        let pick = try #require(report.items.first { $0.snippet.title == "Pick" })
        #expect(pick.snippet.markdown.contains("{{choice:size|S,M,L}}"))
        #expect(pick.snippet.markdown.contains("{{date+1month:yyyy}}"))
        #expect(pick.status == .unsupported)

        let rows = report.constructs.map(\.id)
        #expect(rows.contains("raycast.argument"))
        #expect(rows.contains("raycast.snippet.inline"))
        #expect(rows.contains("raycast.modifier"))
    }

    // MARK: CSV, aText, Typinator

    @Test("reads a CSV with a header, tags, folders, and html")
    func csvWithHeader() throws {
        let csv = """
        title,trigger,body,tags,folder,html
        Welcome,:welcome,"Hello, and welcome!",onboarding;email,Work,
        Promo,:promo,,marketing,Marketing,"<p>Save <b>20%</b> today</p>"
        """
        let report = try MigrationImporter.report(source: .csv, data: Data(csv.utf8), fileName: "snippets.csv", defaultPrefix: ":")
        #expect(report.items.count == 2)
        let welcome = report.items[0]
        #expect(welcome.snippet.triggers.first?.usesDefaultPrefix == true)
        #expect(welcome.snippet.triggers.first?.value == "welcome")
        #expect(welcome.tagNames == ["onboarding", "email"])
        #expect(welcome.groupName == "Work")
        #expect(welcome.status == .converted)
        let promo = report.items[1]
        #expect(promo.snippet.markdown == "Save 20% today")
        #expect(promo.status == .needsReview)
        #expect(report.constructs.map(\.id) == ["csv.basic", "csv.tags", "csv.folder", "csv.html"])
        #expect(report.constructs.first?.source == "title, trigger, body")
        #expect(report.groupCount == 2)

        var library = JanusLibrary()
        _ = MigrationCommitService.commit(report, into: &library)
        #expect(library.manifest.tags.contains { $0.name == "onboarding" })
        #expect(library.snippets.first { $0.title == "Promo" }?.trust == .packageReviewRequired)
        #expect(library.snippets.first { $0.title == "Welcome" }?.trust == .trusted)
    }

    @Test("reads aText and Typinator text exports and refuses their native archives")
    func aTextAndTypinator() throws {
        let aText = "ddate,Today is 【date】\nsig,\"Best,\nJerry\"\n"
        let aTextReport = try MigrationImporter.report(source: .aText, data: Data(aText.utf8), fileName: "aText.csv")
        #expect(aTextReport.items.count == 2)
        #expect(aTextReport.items[0].status == .unsupported)
        #expect(aTextReport.items[1].status == .supported)

        let typinator = "tyaddr\t12 Market St\ntydate\t{YYYY}-{MM}-{DD}\n"
        let typinatorReport = try MigrationImporter.report(source: .typinator, data: Data(typinator.utf8), fileName: "Set.txt")
        #expect(typinatorReport.items.count == 2)
        #expect(typinatorReport.items[1].status == .needsReview)
        #expect(typinatorReport.items[1].snippet.trust == .packageReviewRequired)

        #expect(throws: MigrationImportError.self) {
            _ = try MigrationImporter.report(source: .aText, data: Data([0x53, 0x51, 0x4C, 0x00, 0x01, 0x02]), fileName: "Backup.atext")
        }
        #expect(throws: MigrationImportError.empty) {
            _ = try MigrationImporter.report(source: .csv, data: Data("title,trigger,body\n".utf8), fileName: "empty.csv")
        }
    }
}

/// Builds small zip archives: stored entries, and deflated ones through the Compression framework.
enum ZipFixture {
    static func make(_ files: [(name: String, data: Data, deflate: Bool)]) -> Data {
        var archive = Data()
        var central = Data()
        for file in files {
            let name = Data(file.name.utf8)
            let payload = file.deflate ? deflate(file.data) : file.data
            let offset = UInt32(archive.count)
            let crc = crc32(file.data)
            var local = Data()
            local.append(le32(0x0403_4B50))
            local.append(le16(20)); local.append(le16(0)); local.append(le16(file.deflate ? 8 : 0))
            local.append(le16(0)); local.append(le16(0))
            local.append(le32(crc)); local.append(le32(UInt32(payload.count))); local.append(le32(UInt32(file.data.count)))
            local.append(le16(UInt16(name.count))); local.append(le16(0))
            local.append(name)
            archive.append(local)
            archive.append(payload)

            central.append(le32(0x0201_4B50))
            central.append(le16(20)); central.append(le16(20)); central.append(le16(0)); central.append(le16(file.deflate ? 8 : 0))
            central.append(le16(0)); central.append(le16(0))
            central.append(le32(crc)); central.append(le32(UInt32(payload.count))); central.append(le32(UInt32(file.data.count)))
            central.append(le16(UInt16(name.count))); central.append(le16(0)); central.append(le16(0))
            central.append(le16(0)); central.append(le16(0)); central.append(le32(0))
            central.append(le32(offset))
            central.append(name)
        }
        let centralOffset = UInt32(archive.count)
        archive.append(central)
        archive.append(le32(0x0605_4B50))
        archive.append(le16(0)); archive.append(le16(0))
        archive.append(le16(UInt16(files.count))); archive.append(le16(UInt16(files.count)))
        archive.append(le32(UInt32(central.count))); archive.append(le32(centralOffset))
        archive.append(le16(0))
        return archive
    }

    private static func deflate(_ data: Data) -> Data {
        let source = [UInt8](data)
        var destination = [UInt8](repeating: 0, count: source.count + 1_024)
        let size = compression_encode_buffer(&destination, destination.count, source, source.count, nil, COMPRESSION_ZLIB)
        return Data(destination.prefix(size))
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ (0xEDB8_8320 & (0 &- (crc & 1))) }
        }
        return ~crc
    }

    private static func le16(_ value: UInt16) -> Data { Data([UInt8(value & 0xFF), UInt8(value >> 8)]) }
    private static func le32(_ value: UInt32) -> Data { Data((0..<4).map { UInt8((value >> ($0 * 8)) & 0xFF) }) }
}
