import Foundation

public enum SnippetReviewService {
    public static func pendingRecords(in library: JanusLibrary) -> [SnippetReviewRecord] {
        library.manifest.reviewRecords
            .filter { $0.status == .pending }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    public static func records(for snippetID: UUID, in library: JanusLibrary) -> [SnippetReviewRecord] {
        library.manifest.reviewRecords
            .filter { $0.snippetID == snippetID }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    public static func records(in channelID: UUID, library: JanusLibrary) -> [SnippetReviewRecord] {
        library.manifest.reviewRecords
            .filter { $0.channelID == channelID }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    public static func requestSnippet(
        title: String,
        body: String,
        channelID: UUID?,
        requester: String? = nil,
        now: Date = Date(),
        records: inout [SnippetReviewRecord]
    ) -> SnippetReviewRecord {
        append(
            SnippetReviewRecord(
                kind: .snippetRequest,
                channelID: channelID,
                title: normalizedTitle(title, fallback: "New snippet request"),
                body: body,
                requester: requester,
                createdAt: now,
                updatedAt: now
            ),
            to: &records
        )
    }

    public static func flagOutdated(
        snippet: Snippet,
        channelID: UUID,
        note: String,
        requester: String? = nil,
        now: Date = Date(),
        records: inout [SnippetReviewRecord]
    ) -> SnippetReviewRecord {
        append(
            SnippetReviewRecord(
                kind: .outdatedFlag,
                snippetID: snippet.id,
                channelID: channelID,
                title: "Update \(snippet.title)",
                body: note,
                requester: requester,
                createdAt: now,
                updatedAt: now
            ),
            to: &records
        )
    }

    public static func reviewImportedSnippet(
        snippet: Snippet,
        channelID: UUID,
        note: String = "",
        now: Date = Date(),
        records: inout [SnippetReviewRecord]
    ) -> SnippetReviewRecord {
        append(
            SnippetReviewRecord(
                kind: .importedSnippetReview,
                snippetID: snippet.id,
                channelID: channelID,
                title: "Review \(snippet.title)",
                body: note,
                createdAt: now,
                updatedAt: now
            ),
            to: &records
        )
    }

    public static func requestPromotion(
        snippet: Snippet,
        channelID: UUID,
        note: String,
        requester: String? = nil,
        now: Date = Date(),
        records: inout [SnippetReviewRecord]
    ) -> SnippetReviewRecord {
        append(
            SnippetReviewRecord(
                kind: .promotionRequest,
                snippetID: snippet.id,
                channelID: channelID,
                title: "Promote \(snippet.title)",
                body: note,
                requester: requester,
                createdAt: now,
                updatedAt: now
            ),
            to: &records
        )
    }

    public static func approve(
        _ recordID: UUID,
        reviewer: String? = nil,
        note: String? = nil,
        now: Date = Date(),
        records: inout [SnippetReviewRecord]
    ) {
        resolve(recordID, status: .approved, reviewer: reviewer, note: note, now: now, records: &records)
    }

    public static func reject(
        _ recordID: UUID,
        reviewer: String? = nil,
        note: String? = nil,
        now: Date = Date(),
        records: inout [SnippetReviewRecord]
    ) {
        resolve(recordID, status: .rejected, reviewer: reviewer, note: note, now: now, records: &records)
    }

    public static func addNote(
        _ recordID: UUID,
        note: String,
        author: String = "Local reviewer",
        now: Date = Date(),
        records: inout [SnippetReviewRecord]
    ) {
        let body = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty,
              let index = records.firstIndex(where: { $0.id == recordID })
        else { return }

        records[index].notes.append(SnippetReviewNote(author: author, body: body, createdAt: now))
        records[index].updatedAt = now
    }

    public static func approvalPreservesTrust(snippet: Snippet) -> Bool {
        snippet.action != nil || snippet.insertionMode == .action || snippet.packageProvenance != nil
    }

    @discardableResult
    private static func append(_ record: SnippetReviewRecord, to records: inout [SnippetReviewRecord]) -> SnippetReviewRecord {
        records.append(record)
        return record
    }

    private static func resolve(
        _ recordID: UUID,
        status: SnippetReviewStatus,
        reviewer: String?,
        note: String?,
        now: Date,
        records: inout [SnippetReviewRecord]
    ) {
        guard let index = records.firstIndex(where: { $0.id == recordID }) else { return }
        records[index].status = status
        records[index].reviewer = reviewer
        records[index].updatedAt = now
        records[index].resolvedAt = now
        if let note {
            let body = note.trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty {
                records[index].notes.append(SnippetReviewNote(author: reviewer ?? "Local reviewer", body: body, createdAt: now))
            }
        }
    }

    private static func normalizedTitle(_ title: String, fallback: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }
}
