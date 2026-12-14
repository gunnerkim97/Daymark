import Foundation
import DaymarkCore

extension Command {
    static var meetings: [Command] {
        let fields = [
            Field.day, Field("agenda", "Agenda text."), Field("discussion", "Notes from the conversation."),
            Field("decisions", "Decisions already made."), Field("tags", "Meeting tags.", .array),
            Field("task", "Context task UUID or none to detach."), Field("links", "Related note UUIDs.", .array)
        ]
        let target = [Field.id, Field("project", "Project UUID for new tasks.")]
        return [
            Command("meeting prepare", "Draft a timed agenda using chosen local titles only. No calendar, model or save.", .read, [
                Field("question", "One decision question, up to 500 characters.", required: true),
                Field("minutes", "Meeting length in minutes. Defaults to 30.", .integer, bounds: MeetingPrep.duration),
                Field("project", "Active project UUID. Selected tasks must belong to it."),
                Field("tasks", "Up to eight open task UUIDs.", .array),
                Field("links", "Up to eight note or current decision UUIDs.", .array)
            ]),
            Command("meeting add", "Save meeting notes and proposed actions. No tasks are created.", .write,
                    [.title, Field("actions", "Individual action titles.", .array)] + fields),
            Command("meeting update", "Change the meeting fields supplied, preserving action links.", .write,
                    [.id, .version, Field("title", "Meeting title.")] + fields),
            Command("meeting action", "Propose one action, or edit an unlinked action.", .write,
                    [.id, .version, Field("action", "Action UUID. Omit to append."),
                     Field("title", "Action title. Required for new actions."), Field("owner", "Owner label."),
                     Field("deadline", "Local YYYY-MM-DD, today, tomorrow or none.")]),
            Command("meeting preview", "Review proposed actions, duplicate matches and the digest before creating or attaching tasks.", .read, target),
            Command("meeting apply", "Turn explicitly selected action IDs into tasks after a preview.", .write, target + [
                Field("digest", "Digest returned by meeting preview.", required: true),
                Field("create", "Action UUIDs to convert into new tasks.", .array),
                Field("attach", "Action UUIDs to link to their one existing match.", .array)
            ])
        ]
    }
}

extension DaymarkAPI {
    private struct ReviewIdentity: Encodable {
        let note: Note
        let project: Project?
        let candidates: [WorkItem?]
        let matches: [Int]
    }

    func meeting(_ name: String, _ p: Parameters) throws -> Object {
        let service = MeetingService(database: db)
        if name == "meeting prepare" {
            let plan = try service.prepareAgenda(MeetingPrep(
                question: p.string("question"), minutes: p.integer("minutes", 30), projectID: p.optionalID("project"),
                taskIDs: p.ids("tasks"), noteIDs: p.ids("links")
            ))
            func reference(_ id: UUID, _ title: String) -> Object {
                ["id": id.uuidString, "title": String(title.unicodeScalars.prefix(240))]
            }
            let links = plan.notes.map { note -> Object in
                var row = reference(note.id, note.title)
                row["kind"] = note.decision != nil ? "decision" : "note"
                row["version"] = note.decision?.number
                return row
            }
            var output: Object = [
                "agenda": plan.agenda, "minutes": plan.input.minutes, "slots": try plan.slots.map(Wire.object),
                "tasks": plan.tasks.map { reference($0.id, $0.title) }, "links": links
            ]
            if let project = plan.project { output["project"] = reference(project.id, project.name) }
            return output
        }
        var draft: MeetingDraft
        if name == "meeting add" {
            draft = MeetingDraft(day: try p.day())
            draft.meeting.actions = p.list("actions").map { MeetingAction(title: $0) }
        } else {
            let original = try fetch(Note.self, p.id())
            guard original.displayMeeting != nil else { throw DaymarkError("Choose an existing meeting note.") }
            try p.checkVersion(original)
            draft = MeetingDraft(note: original)
        }
        switch name {
        case "meeting preview", "meeting apply":
            guard let note = draft.original else { throw DaymarkError("Save the meeting before reviewing its actions.") }
            let plan = try service.preview(draft, projectID: p.optionalID("project"))
            let digest = try Wire.digest(ReviewIdentity(note: note, project: plan.project,
                                                        candidates: plan.rows.map(\.uniqueMatch), matches: plan.rows.map(\.matches)))
            if name == "meeting preview" {
                let rows = try plan.rows.map { row -> Object in
                    var value = try Wire.object(row.action)
                    value["matches"] = row.matches
                    value["repeated"] = row.repeated
                    value["suggested"] = row.suggested
                    if let task = row.uniqueMatch { value["existing"] = try taskData(task) }
                    return value
                }
                return ["digest": digest, "title": note.title, "actions": rows]
            }
            guard digest == p.string("digest") else { throw DaymarkError("The meeting or matching tasks changed. Review the actions again.") }
            let create = try p.ids("create")
            let attach = try p.ids("attach")
            guard Set(create + attach).count == create.count + attach.count else {
                throw DaymarkError("Choose each action only once.")
            }
            let result = try service.apply(plan, creating: Set(create), attaching: Set(attach))
            return ["note": try noteData(result.note), "created": try result.tasks.map { try taskData($0) }, "attached": result.attached]
        case "meeting action":
            var action: MeetingAction
            if let id = try p.optionalID("action") {
                guard let index = draft.meeting.actions.firstIndex(where: { $0.id == id && $0.taskID == nil }) else {
                    throw DaymarkError("Choose a pending action. Linked actions keep their original description.")
                }
                action = draft.meeting.actions[index]
                action.title = p.string("title", action.title)
                try fillAction(&action, p)
                draft.meeting.actions[index] = action
            } else {
                action = MeetingAction(title: p.string("title"))
                try fillAction(&action, p)
                draft.meeting.actions.append(action)
            }
        case "meeting add", "meeting update":
            draft.title = p.string("title", draft.title)
            if p.has("day") { draft.meeting.day = try p.day() }
            draft.meeting.agenda = p.string("agenda", draft.meeting.agenda)
            draft.meeting.discussion = p.string("discussion", draft.meeting.discussion)
            draft.meeting.decisions = p.string("decisions", draft.meeting.decisions)
            if p.has("task") { draft.taskID = try p.optionalID("task", clearable: true) }
            if p.has("tags") { draft.tags = LibraryDocuments.tags(p.list("tags").joined(separator: ",")) }
            if p.has("links") { draft.links = try p.ids("links") }
        default: throw DaymarkError("Unknown meeting action.")
        }
        return try noteData(service.save(draft))
    }

    private func fillAction(_ action: inout MeetingAction, _ p: Parameters) throws {
        action.owner = p.string("owner", action.owner)
        if p.has("deadline") { action.deadline = p.string("deadline") == "none" ? nil : try p.day("deadline") }
    }
}
