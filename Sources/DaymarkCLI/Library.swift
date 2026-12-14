import Foundation
import DaymarkCore

extension Command {
    static var library: [Command] {
        let fields = [
            Field("body", "Note text. Unique [[Note titles]] create references."),
            Field("source", "HTTP or HTTPS source URL, or none to remove."),
            Field("task", "Attached task UUID, or none to detach."),
            Field("tags", "Replace all tags.", .array), Field("links", "Replace all explicit note UUID links.", .array)
        ]
        return [
            Command("note list", "Search note titles, tags and body text. Returns short excerpts.", .read, [.query, .task] + Field.paging),
            Command("note show", "Read a complete note and its version.", .read, [.id]),
            Command("note add", "Save a note, optionally linked to a task and other notes.", .write, [.title] + fields),
            Command("note update", "Edit note fields. Use ifVersion to reject stale edits.", .write,
                    [.id, .version, Field("title", "New note title.")] + fields),
            Command("note promote", "Create a task from a note and attach the note to it.", .write, [.id, .title, .version]),
            Command("graph related", "Inspect a note’s links, backlinks and labeled suggestions.", .read,
                    [.id, Field("suggestions", "Include shared tags and tasks. Defaults to true.", .boolean)] + Field.paging),
            Command("graph path", "Explain how two notes are connected through links, with optional labeled suggestions.", .read, [
                Field("from", "Start note UUID.", required: true), Field("to", "End note UUID.", required: true),
                Field("suggestions", "Allow shared tags or tasks if there is no authored path. Default false.", .boolean),
                Field("hops", "Maximum distance. Default 8.", .integer, bounds: 1...12)
            ]),
            Command("graph cluster", "Explore a bounded neighborhood of authored note links and backlinks.", .read, [
                .id, Field("hops", "Maximum distance. Default 4.", .integer, bounds: 1...12),
                Field("limit", "Maximum notes including the root. Default 24.", .integer, bounds: 1...128)
            ]),
            Command("graph context", "Retrieve bounded excerpts with provenance. Supply a note UUID, task UUID or search query.", .read, [
                .note, .task, .query, Field("limit", "Maximum excerpts. Default 6.", .integer, bounds: 1...16),
                Field("characters", "Shared text budget. Default 4000.", .integer, bounds: 1...32000)
            ])
        ] + references
    }
}

extension DaymarkAPI {
    func library(_ name: String, _ p: Parameters) throws -> Object {
        if name == "graph recall" || name == "graph passage" { return try recall(name, p) }
        switch name {
        case "graph audit", "graph review", "graph resolve": return try references(name, p)
        case "note list":
            let task = try p.optionalID("task")
            let index = LibraryIndex(notes: try db.all(Note.self).filter { note in task.map(note.relatedTaskIDs.contains) ?? true })
            let matches = index.search(p.string("query"), limit: index.notes.count)
            return try p.page(matches) { note in
                var record = try noteData(note)
                record["body"] = nil
                record["referenceChoices"] = nil
                record["digest"] = nil
                record["meeting"] = nil
                if let meeting = note.displayMeeting {
                    record["actionCount"] = meeting.actions.count
                    record["linkedActions"] = meeting.actions.filter { $0.taskID != nil }.count
                }
                record["excerpt"] = LibraryIndex.snippet(note.body, query: p.string("query"))
                return record
            }
        case "note show": return try noteData(fetch(Note.self, p.id()))
        case "note add", "note update":
            return try db.transaction {
                let previous = name == "note add" ? nil : try fetch(Note.self, p.id())
                var note = previous ?? Note(title: p.string("title"))
                if previous == nil { note.origin = "Daymark tools" }
                try p.checkVersion(note)
                note.title = p.string("title", note.title)
                if note.meeting != nil, p.string("body", note.body) != note.body {
                    throw DaymarkError("Use meeting update or meeting action to keep task links intact.")
                }
                note.body = p.string("body", note.body)
                if p.has("source") { note.sourceURL = p.string("source") == "none" ? nil : p.string("source") }
                if p.has("task") { note.taskID = try p.optionalID("task", clearable: true) }
                if p.has("tags") { note.tags = LibraryDocuments.tags(p.list("tags").joined(separator: ",")) }
                if p.has("links") {
                    note.links = try p.ids("links")
                    for id in note.links {
                        guard id != note.id else { throw DaymarkError("A note cannot link to itself.") }
                        _ = try fetch(Note.self, id)
                    }
                }
                try LibraryDocuments.save(note, replacing: previous, in: db)
                return try noteData(fetch(Note.self, note.id))
            }
        case "note promote":
            let note = try fetch(Note.self, p.id())
            try p.checkVersion(note)
            return try taskData(LibraryDocuments.createTask(for: note, title: p.string("title"), in: db), full: true)
        case "graph related":
            let index = LibraryIndex(notes: try db.all(Note.self))
            let id = try p.id()
            guard index.note(id) != nil else { throw DaymarkError("No note with that UUID.") }
            return try p.page(index.related(to: id, includeSuggestions: p.flag("suggestions", true))) { try Wire.object($0) }
        case "graph path", "graph cluster":
            let include = name == "graph path" && p.flag("suggestions", false)
            let index = try MemoryPathIndex(library: LibraryIndex(notes: db.all(Note.self)),
                                            tasks: include ? db.all(WorkItem.self) : [])
            if name == "graph cluster" {
                return try Wire.object(index.cluster(around: p.id(), maxHops: p.integer("hops", 4), limit: p.integer("limit", 24)))
            }
            return try Wire.object(index.route(from: p.id("from"), to: p.id("to"), includeSuggestions: include,
                                               maxHops: p.integer("hops", 8)))
        case "graph context":
            let task = try p.optionalID("task")
            let note = try p.optionalID("note")
            let query = p.string("query").trimmingCharacters(in: .whitespacesAndNewlines)
            guard task != nil || note != nil || !query.isEmpty else {
                throw DaymarkError("Supply a note, a task or a query to retrieve context.")
            }
            let index = LibraryIndex(notes: try db.all(Note.self))
            let context = index.context(query: query, taskID: task, noteID: note, limit: p.integer("limit", 6),
                                        characterLimit: p.integer("characters", 4000))
            return ["items": try context.map { try Wire.object($0) }]
        default: throw DaymarkError("Unknown library action.")
        }
    }

    func noteData(_ item: Note) throws -> Object {
        var result = try Wire.object(item)
        result["version"] = try Wire.digest(item)
        return result
    }
}
