import Foundation
import DaymarkCore

extension Command {
    static var decisions: [Command] {
        let draft: [Field] = [
            Field("topic", "Short, stable name for the decision.", required: true), .title,
            Field("rationale", "The reasons for this choice.", required: true),
            Field("previous", "UUID of the latest revision to replace or retire."),
            Field("retire", "End a previous decision without replacing it with an active choice.", .boolean),
            Field("sources", "Library note UUIDs checked against this preview at save.", .array),
            Field("review", "Review on YYYY-MM-DD, today or tomorrow."),
            Field("task", "Task UUID or none. Inherits the earlier revision's task when omitted.")
        ]
        return [
            Command("decision list", "Find current decisions or filter by state and review date.", .read,
                    [.query, .task, Field("view", "Defaults to current.", options: ["current", "due", "retired", "unresolved", "all"])] + Field.paging),
            Command("decision show", "Read one revision, verify cited notes and page through the topic’s history.", .read, [.id] + Field.paging),
            Command("decision preview", "Review a new decision or a proposed revision. Does not save.", .read, draft),
            Command("decision record", "Save a reviewed decision. Reuse the preview inputs, ID and digest.", .write,
                    draft + [Field("id", "Reserved decision ID from preview.", required: true),
                             Field("digest", "Digest returned by decision preview.", required: true)])
        ]
    }
}

extension DaymarkAPI {
    func decision(_ name: String, _ p: Parameters) throws -> Object {
        if name == "decision list" || name == "decision show" {
            let index = DecisionIndex(notes: try db.all(Note.self))
            func summary(_ note: Note) throws -> Object {
                var row = try Wire.object(note)
                row["body"] = nil
                row["state"] = index.state(of: note).rawValue
                row["due"] = index.due(note)
                return row
            }
            if name == "decision show" {
                guard let note = index.byID[try p.id()], let record = note.decision else {
                    throw DaymarkError("No decision found with this ID.")
                }
                var result = try summary(note)
                result["body"] = note.body
                result["history"] = try p.page(index.history(of: note), transform: summary)
                result["evidence"] = record.sources.map { source -> Object in
                    guard let linked = index.byID[source.id] else { return ["id": source.id.uuidString, "status": "missing"] }
                    return ["id": source.id.uuidString, "title": linked.title, "status": source.matches(linked) ? "unchanged" : "changed"]
                }
                return result
            }
            let view = p.string("view", "current")
            let query = p.string("query")
            let task = try p.optionalID("task")
            let rows = index.entries.filter { note in
                guard task == nil || note.taskID == task,
                      query.isEmpty || [note.decision?.topic ?? "", note.title, note.body].contains(where: { $0.localizedStandardContains(query) }) else { return false }
                if view == "due" { return index.due(note) }
                return view == "all" || index.state(of: note).rawValue == view
            }
            return try p.page(rows, transform: summary)
        }

        let prior = try p.optionalID("previous").map { try fetch(Note.self, $0) }
        let evidence = try p.ids("sources").map { try fetch(Note.self, $0) }
        var draft = DecisionDraft(replacing: prior, evidence: evidence)
        draft.topic = p.string("topic")
        draft.title = p.string("title")
        draft.rationale = p.string("rationale")
        draft.retired = p.flag("retire")
        if p.has("task") { draft.taskID = try p.optionalID("task", clearable: true) }
        if p.has("review") { draft.reviewOn = try p.day("review") }
        if name == "decision record" { draft.id = try p.id() }
        let service = DecisionService(database: db)
        let review = try service.preview(draft)
        let digest = try Wire.digest(review)
        if name == "decision preview" {
            var result = try Wire.object(review)
            result["digest"] = digest
            result["id"] = draft.id.uuidString
            return result
        }
        guard digest == p.string("digest") else {
            throw DaymarkError("The decision or its evidence changed. Review it again before recording.")
        }
        return try noteData(service.apply(review).note)
    }
}
