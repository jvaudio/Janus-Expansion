import Foundation
import Testing
@testable import JanusCore

@Suite("Snippet organization service")
struct SnippetOrganizationServiceTests {
    @Test("moves selected snippets to an existing folder and only updates changed snippets")
    func movesSelectedSnippets() {
        let sourceFolderID = UUID()
        let targetFolderID = UUID()
        let firstID = UUID()
        let secondID = UUID()
        let thirdID = UUID()
        let oldDate = Date(timeIntervalSince1970: 100)
        let newDate = Date(timeIntervalSince1970: 200)
        var library = JanusLibrary(
            manifest: LibraryManifest(folders: [
                SnippetFolder(id: sourceFolderID, name: "Source"),
                SnippetFolder(id: targetFolderID, name: "Target")
            ]),
            snippets: [
                snippet(id: firstID, title: "First", folderID: sourceFolderID, updatedAt: oldDate),
                snippet(id: secondID, title: "Second", folderID: targetFolderID, updatedAt: oldDate),
                snippet(id: thirdID, title: "Third", updatedAt: oldDate)
            ]
        )

        let changed = SnippetOrganizationService.moveSnippets(
            [firstID, secondID, UUID()],
            toFolder: targetFolderID,
            in: &library,
            now: newDate
        )

        #expect(changed == 1)
        #expect(library.snippets.first { $0.id == firstID }?.folderID == targetFolderID)
        #expect(library.snippets.first { $0.id == firstID }?.updatedAt == newDate)
        #expect(library.snippets.first { $0.id == secondID }?.updatedAt == oldDate)
        #expect(library.snippets.first { $0.id == thirdID }?.folderID == nil)
    }

    @Test("unfiles selected snippets and rejects missing folders")
    func unfilesAndRejectsMissingFolders() {
        let folderID = UUID()
        let firstID = UUID()
        let secondID = UUID()
        let oldDate = Date(timeIntervalSince1970: 100)
        let newDate = Date(timeIntervalSince1970: 200)
        var library = JanusLibrary(
            manifest: LibraryManifest(folders: [SnippetFolder(id: folderID, name: "Saved")]),
            snippets: [
                snippet(id: firstID, title: "First", folderID: folderID, updatedAt: oldDate),
                snippet(id: secondID, title: "Second", folderID: folderID, updatedAt: oldDate)
            ]
        )

        let rejected = SnippetOrganizationService.moveSnippets([firstID], toFolder: UUID(), in: &library, now: newDate)
        let changed = SnippetOrganizationService.moveSnippets([firstID], toFolder: nil, in: &library, now: newDate)

        #expect(rejected == 0)
        #expect(changed == 1)
        #expect(library.snippets.first { $0.id == firstID }?.folderID == nil)
        #expect(library.snippets.first { $0.id == firstID }?.updatedAt == newDate)
        #expect(library.snippets.first { $0.id == secondID }?.folderID == folderID)
        #expect(library.snippets.first { $0.id == secondID }?.updatedAt == oldDate)
    }

    @Test("adds and removes tags idempotently")
    func addsAndRemovesTags() {
        let tagID = UUID()
        let firstID = UUID()
        let secondID = UUID()
        let oldDate = Date(timeIntervalSince1970: 100)
        let addDate = Date(timeIntervalSince1970: 200)
        let removeDate = Date(timeIntervalSince1970: 300)
        var library = JanusLibrary(
            manifest: LibraryManifest(tags: [SnippetTag(id: tagID, name: "Clinic", colorHex: "#2E90FA")]),
            snippets: [
                snippet(id: firstID, title: "First", updatedAt: oldDate),
                snippet(id: secondID, title: "Second", tagIDs: [tagID], updatedAt: oldDate)
            ]
        )

        let added = SnippetOrganizationService.addTag(tagID, to: [firstID, secondID, UUID()], in: &library, now: addDate)
        let removed = SnippetOrganizationService.removeTag(tagID, from: [firstID, secondID], in: &library, now: removeDate)

        #expect(added == 1)
        #expect(removed == 2)
        #expect(library.snippets.first { $0.id == firstID }?.tagIDs.isEmpty == true)
        #expect(library.snippets.first { $0.id == firstID }?.updatedAt == removeDate)
        #expect(library.snippets.first { $0.id == secondID }?.tagIDs.isEmpty == true)
        #expect(library.snippets.first { $0.id == secondID }?.updatedAt == removeDate)
    }

    @Test("skips missing tags without mutating snippets")
    func skipsMissingTags() {
        let firstID = UUID()
        let oldDate = Date(timeIntervalSince1970: 100)
        var library = JanusLibrary(snippets: [
            snippet(id: firstID, title: "First", updatedAt: oldDate)
        ])

        let added = SnippetOrganizationService.addTag(UUID(), to: [firstID], in: &library, now: Date(timeIntervalSince1970: 200))
        let removed = SnippetOrganizationService.removeTag(UUID(), from: [firstID], in: &library, now: Date(timeIntervalSince1970: 300))

        #expect(added == 0)
        #expect(removed == 0)
        #expect(library.snippets.first?.tagIDs.isEmpty == true)
        #expect(library.snippets.first?.updatedAt == oldDate)
    }

    @Test("deletes tags from the manifest and affected snippets")
    func deletesTags() {
        let deletedTagID = UUID()
        let retainedTagID = UUID()
        let affectedID = UUID()
        let unaffectedID = UUID()
        let oldDate = Date(timeIntervalSince1970: 100)
        let newDate = Date(timeIntervalSince1970: 200)
        var library = JanusLibrary(
            manifest: LibraryManifest(tags: [
                SnippetTag(id: deletedTagID, name: "Delete", colorHex: "#D92D20"),
                SnippetTag(id: retainedTagID, name: "Keep", colorHex: "#12B76A")
            ]),
            snippets: [
                snippet(id: affectedID, title: "Affected", tagIDs: [deletedTagID, retainedTagID], updatedAt: oldDate),
                snippet(id: unaffectedID, title: "Unaffected", tagIDs: [retainedTagID], updatedAt: oldDate)
            ]
        )

        let changed = SnippetOrganizationService.deleteTag(deletedTagID, in: &library, now: newDate)

        #expect(changed == 1)
        #expect(!library.manifest.tags.contains { $0.id == deletedTagID })
        #expect(library.snippets.first { $0.id == affectedID }?.tagIDs == [retainedTagID])
        #expect(library.snippets.first { $0.id == affectedID }?.updatedAt == newDate)
        #expect(library.snippets.first { $0.id == unaffectedID }?.tagIDs == [retainedTagID])
        #expect(library.snippets.first { $0.id == unaffectedID }?.updatedAt == oldDate)
    }

    @Test("deletes folders and unfiles snippets in descendants")
    func deletesFoldersAndUnfilesDescendants() {
        let parentID = UUID()
        let childID = UUID()
        let siblingID = UUID()
        let parentSnippetID = UUID()
        let childSnippetID = UUID()
        let siblingSnippetID = UUID()
        let oldDate = Date(timeIntervalSince1970: 100)
        let newDate = Date(timeIntervalSince1970: 200)
        var library = JanusLibrary(
            manifest: LibraryManifest(folders: [
                SnippetFolder(id: parentID, name: "Parent"),
                SnippetFolder(id: childID, name: "Child", parentID: parentID),
                SnippetFolder(id: siblingID, name: "Sibling")
            ]),
            snippets: [
                snippet(id: parentSnippetID, title: "Parent snippet", folderID: parentID, updatedAt: oldDate),
                snippet(id: childSnippetID, title: "Child snippet", folderID: childID, updatedAt: oldDate),
                snippet(id: siblingSnippetID, title: "Sibling snippet", folderID: siblingID, updatedAt: oldDate)
            ]
        )

        let changed = SnippetOrganizationService.deleteFolder(parentID, in: &library, now: newDate)

        #expect(changed == 2)
        #expect(!library.manifest.folders.contains { $0.id == parentID || $0.id == childID })
        #expect(library.manifest.folders.contains { $0.id == siblingID })
        #expect(library.snippets.first { $0.id == parentSnippetID }?.folderID == nil)
        #expect(library.snippets.first { $0.id == childSnippetID }?.folderID == nil)
        #expect(library.snippets.first { $0.id == siblingSnippetID }?.folderID == siblingID)
        #expect(library.snippets.first { $0.id == siblingSnippetID }?.updatedAt == oldDate)
    }

    private func snippet(
        id: UUID,
        title: String,
        folderID: UUID? = nil,
        tagIDs: [UUID] = [],
        updatedAt: Date
    ) -> Snippet {
        Snippet(
            id: id,
            title: title,
            folderID: folderID,
            tagIDs: tagIDs,
            triggers: [SnippetTrigger(kind: .prefix, value: title.lowercased(), usesDefaultPrefix: true)],
            markdown: title,
            updatedAt: updatedAt
        )
    }
}
