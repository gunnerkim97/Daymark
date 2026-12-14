import Foundation
import DaymarkCore

extension Command {
    static var readingQueue: [Command] {
        let target = Field("id", "Reading item UUID from reading list.", required: true)
        let edit = [target, Field("question", "Attach the new Library source to this research question UUID.")]
        let items = Field("items", "1 to 100 distinct unread item UUIDs.", .array, required: true)
        return [
            Command("reading list", "Browse headline and repository excerpts already on this Mac. Never fetches webpages.", .read, [
                Field("view", "Filter independently of the routine's own deduplication. Default all.", options: ReadingQueue.Scope.allCases.map(\.rawValue)),
                Field("provider", "Show feeds or GitHub stars.", options: ReadingQueue.Provider.allCases.map(\.rawValue)),
                Field("routine", "Filter by an available routine UUID."),
                Field("note", "Filter by the originating digest note UUID."), .query
            ] + Field.paging),
            Command("reading show", "Inspect a local excerpt, its origin, Library matches and an unsaved task draft.", .read, [target]),
            Command("reading mark", "Set the read state of one occurrence, leaving saved sources unchanged.", .write, [
                target, Field("read", "True to mark read, false for unread.", .boolean, required: true),
                Field("ifVersion", "Version from reading list or reading show.", required: true)
            ]),
            Command("reading review", "Review the selected unread items before marking them read.", .read, [items]),
            Command("reading apply", "Mark only the reviewed items read, all at once.", .write,
                    [items, Field("digest", "Digest from reading review.", required: true)]),
            Command("reading preview", "Review the exact excerpt to save and the optional research link.", .read, edit),
            Command("reading save", "Create one reviewed source note and optionally attach it to a question.", .write,
                    edit + [Field("digest", "Digest from reading preview.", required: true)])
        ]
    }
}

extension DaymarkAPI {
    private struct ReviewedSource: Encodable {
        let item: ReadingQueue.Item
        let title: String
        let body: String
        let tags: [String]
        let origin: String
        let questionVersion: String?
    }

    func readingQueue(_ command: String, _ input: Parameters) throws -> Object {
        let queue = try ReadingQueue(database: db)
        func summary(_ value: ReadingQueue.Entry) throws -> Object {
            let item = value.item
            var row: Object = [
                "id": item.id.uuidString, "version": try Wire.digest(value), "read": value.isRead,
                "saved": item.isSaved, "title": item.title, "excerpt": item.article.detail,
                "note": item.digestID.uuidString, "digestTitle": item.digestTitle,
                "number": item.position + 1, "provider": item.provider.rawValue,
                "captured": ISO8601DateFormatter().string(from: item.captured),
                "matchingCount": item.matchingNotes.count, "otherReports": item.otherReports
            ]
            row["source"] = item.source
            row["language"] = item.article.language
            row["url"] = item.article.website?.absoluteString
            row["routine"] = item.routineID?.uuidString
            row["routineTitle"] = item.routineTitle
            return row
        }
        if command == "reading list" {
            let scope = ReadingQueue.Scope(rawValue: input.string("view")) ?? .all
            let provider = ReadingQueue.Provider(rawValue: input.string("provider"))
            let values = try queue.filtered(scope, provider: provider, routine: input.optionalID("routine"),
                                            digest: input.optionalID("note"), query: input.string("query"))
            return try input.page(values, transform: summary)
        }
        let service = ReadingQueueService(database: db)
        if command == "reading review" || command == "reading apply" {
            let entries = try input.ids("items").map { id in
                guard let entry = queue.entry(id) else { throw DaymarkError("One reading item is unavailable.") }
                return entry
            }
            let review = try ReadingQueueService.Review(entries)
            let digest = try Wire.digest(review.entries)
            if command == "reading review" {
                return ["digest": digest, "items": try entries.map(summary), "count": entries.count]
            }
            guard input.string("digest") == digest else {
                throw DaymarkError("The selection changed. Review the items before marking them read.")
            }
            try service.markRead(review)
            return ["readCount": entries.count, "items": entries.map { $0.id.uuidString }]
        }
        guard let entry = queue.entry(try input.id()) else { throw DaymarkError("This reading item is unavailable.") }
        if command == "reading show" {
            var result = try summary(entry)
            let task = entry.item.taskDraft
            result["taskDraft"] = ["title": task.title, "notes": task.notes, "tags": task.tags, "duration": task.duration] as Object
            result["matches"] = try entry.item.matchingNotes.prefix(20).map { try Wire.object($0) }
            return result
        }
        if command == "reading mark" {
            try input.checkVersion(entry)
            let state = input.flag("read")
            let changed = try service.mark(entry, read: state) != nil
            return ["id": entry.id.uuidString, "read": state, "changed": changed]
        }

        let question = try input.optionalID("question").map { try fetch(ResearchQuestion.self, $0) }
        let proposal = try ReadingQueueService.preview(entry.item, question: question)
        let receipt = ReviewedSource(item: entry.item, title: proposal.title, body: proposal.body, tags: proposal.tags,
                                     origin: proposal.origin, questionVersion: try question.map { try Wire.digest($0) })
        let digest = try Wire.digest(receipt)
        if command == "reading preview" {
            var result: Object = [
                "id": entry.id.uuidString, "title": proposal.title, "body": proposal.body, "origin": proposal.origin,
                "tags": proposal.tags, "links": [entry.item.digestID.uuidString], "digest": digest
            ]
            result["sourceURL"] = proposal.address
            result["question"] = question?.id.uuidString
            result["questionTitle"] = question?.title
            return result
        }
        guard input.string("digest") == digest else {
            throw DaymarkError("The article or research question changed. Preview it again before saving.")
        }
        return try noteData(service.save(proposal).source)
    }
}
