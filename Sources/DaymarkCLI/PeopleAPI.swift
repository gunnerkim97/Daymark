import Foundation
import DaymarkCore

extension Command {
    static var people: [Command] {
        let edit: [Field] = [.id, Field("ifVersion", "Version from people show or the last successful write.", required: true)]
        let profile: [Field] = [Field("role", "Short role or relationship."),
            Field("context", "Private background. Omit to keep, empty string to clear."),
            Field("cadence", "Days between check-ins. Use zero for no interval.", .integer, bounds: 0...365),
            Field("next", "One-off check-in day or none to resume the regular interval.")]
        let note = Field("note", "Meeting note UUID from this person's links.", required: true)
        let followUp = Field("followUp", "Follow-up UUID.", required: true)
        return [
            Command("people list", "Find people and counts. Excludes context, follow-up titles, conversations and links.", .read, [
                Field("scope", "People with at least one matching item. Due includes overdue items today.",
                      options: PeopleReport.Scope.allCases.map(\.rawValue)),
                Field("on", "Use with scope due. Other dates match that day exactly."), .query
            ] + Field.paging),
            Command("people show", "Read one person's context or a specific private section. History includes conversation text.", .read, [
                .id, Field("section", "Defaults to profile. Sources in links are IDs only.",
                           options: ["profile", "open", "resolved", "history", "links"])
            ] + Field.paging),
            Command("people actions", "Review action titles, owners and due dates in one linked Library meeting.", .read,
                    [.id, note] + Field.paging),
            Command("people collect", "Add one reviewed meeting action to People. Never edits the note or task.", .write,
                    edit + [note, Field("digest", "Digest from people actions.", required: true),
                            Field("action", "Chosen meeting action UUID.", required: true),
                            Field("direction", "Who owes the action.", required: true,
                                  options: PersonRecord.Direction.allCases.map(\.rawValue)),
                            Field("linkTask", "Link the existing task shown in the review if available.", .boolean)]),
            Command("people add", "Create a local person. Sends no messages and reads no contacts.", .write,
                    [Field("name", "Name.", required: true)] + profile),
            Command("people update", "Change the role, context or next check-in.", .write,
                    edit + [Field("name", "New name.")] + profile),
            Command("people log", "Record one conversation on a past or current day. This can advance the check-in date.", .write,
                    edit + [.day, Field("channel", "How you spoke.", required: true,
                                        options: PersonRecord.Channel.allCases.map(\.rawValue)),
                            Field("summary", "Private note up to 2,000 characters.")]),
            Command("people followup", "Record a promise or something you are waiting for. Creates no task.", .write,
                    edit + [.title, Field("direction", "Which side owes an action.", required: true,
                                         options: PersonRecord.Direction.allCases.map(\.rawValue)),
                            Field("due", "Optional due date.")]),
            Command("people resolve", "Resolve or reopen a follow-up without changing its linked task.", .write,
                    edit + [followUp, Field("done", "True to resolve, false to reopen.", .boolean, required: true)]),
            Command("people task", "Create a linked Inbox task from an open follow-up's title and deadline, or attach an existing task.", .write,
                    edit + [followUp, Field("task", "Existing task UUID, none to detach, omit to create an Inbox task."),
                            Field("allowDuplicate", "Create even when an open task has the same title.", .boolean)]),
            Command("people link", "Attach or detach a task or Library note as a reference. Never edits a linked record.", .write,
                    edit + [.task, .note, Field("remove", "Remove the reference.", .boolean)])
        ]
    }
}

extension DaymarkAPI {
    private func personSummary(_ row: PeopleReport.Row, signal: PeopleReport.Signal?) -> Object {
        let person = row.person
        var out: Object = ["id": person.id.uuidString, "name": person.name, "role": person.role,
                           "promised": row.promised, "waiting": row.waiting, "conversations": person.conversations.count]
        let calendar = Calendar(identifier: .gregorian)
        if let last = row.last { out["lastContact"] = AgentUsageReport.dayKey(last, calendar: calendar) }
        if let next = row.contact { out["nextContact"] = AgentUsageReport.dayKey(next, calendar: calendar) }
        if let signal {
            out["attentionDay"] = AgentUsageReport.dayKey(signal.day, calendar: calendar)
            out["reason"] = signal.reason.rawValue
        }
        return out
    }

    private func personSection(_ person: PersonRecord, _ input: Parameters) throws -> Object {
        let section = input.string("section", "profile")
        let row = PeopleReport(people: [person]).rows[0]
        var data = personSummary(row, signal: row.first)
        var page: Object = [:]
        switch section {
        case "profile":
            data["context"] = person.context
            data["cadence"] = person.cadence
            if let day = person.nextContact {
                data["explicitNext"] = AgentUsageReport.dayKey(day, calendar: Calendar(identifier: .gregorian))
            }
        case "open":
            page = try input.page(person.unresolved) { try Wire.object($0) }
        case "resolved":
            let closed = person.followUps.filter { $0.resolvedAt != nil }
                .sorted { ($0.resolvedAt ?? .distantPast) > ($1.resolvedAt ?? .distantPast) }
            page = try input.page(closed) { try Wire.object($0) }
        case "history":
            page = try input.page(person.recentFirst) { try Wire.object($0) }
        case "links":
            let links = person.taskIDs.map { ["kind": "task", "id": $0.uuidString] } +
                person.noteIDs.map { ["kind": "note", "id": $0.uuidString] }
            page = input.page(links) { $0 }
        default: throw DaymarkError("Choose a People section.")
        }
        data["section"] = section
        data["version"] = try Wire.digest(person)
        return data.merging(page, uniquingKeysWith: { _, value in value })
    }

    private func meetingActions(_ input: Parameters, collect: Bool) throws -> Object {
        let person = try fetch(PersonRecord.self, input.id())
        if collect { try input.checkVersion(person) }
        let id = try input.id("note")
        guard person.noteIDs.contains(id) else { throw DaymarkError("Choose a linked meeting.") }
        let note = try fetch(Note.self, id)
        let taskIDs = note.displayMeeting?.actions.compactMap(\.taskID) ?? []
        let tasks = try taskIDs.compactMap { try db.get(WorkItem.self, id: $0) }
        let plan = try PeopleMeetingPlan(person: person, note: note, tasks: tasks)
        let digest = try Wire.digest([Wire.digest(note), Wire.digest(tasks)])
        if !collect {
            var output = try input.page(plan.rows) { row in
                var data = try Wire.object(row.action)
                data["status"] = row.status.rawValue
                data["canLinkTask"] = row.mayLink
                if row.mayLink { data["taskTitle"] = row.task?.title }
                return data
            }
            output["digest"] = digest
            output["version"] = try Wire.digest(person)
            return output
        }
        guard digest == input.string("digest"), let direction = PersonRecord.Direction(rawValue: input.string("direction")) else {
            throw DaymarkError("Review the latest meeting actions and choose a direction.")
        }
        let action = try input.id("action")
        let change = try PeopleService(database: db).collect(plan, choices: [action: direction],
                                                            linking: input.flag("linkTask") ? [action] : [])
        guard let after = change.after, let first = after.followUps.first else { throw DaymarkError("No follow-up saved.") }
        return ["id": after.id.uuidString, "version": try Wire.digest(after), "followUp": first.id.uuidString]
    }

    func people(_ command: String, _ input: Parameters) throws -> Object {
        if command == "people list" {
            guard let scope = PeopleReport.Scope(rawValue: input.string("scope", "all")) else {
                throw DaymarkError("Choose a People filter.")
            }
            guard scope == .due || !input.has("on") else { throw DaymarkError("Use on with scope due.") }
            let report = try PeopleReport(people: db.all(PersonRecord.self))
            let day = try input.day("on")
            let rows = report.matching(scope, on: day, query: input.string("query"))
            return input.page(rows) { row in
                var value = personSummary(row, signal: row.signal(in: scope, on: day, today: report.today))
                if scope == .due {
                    value["matchingReasons"] = row.signals(on: day, today: report.today).map(\.reason.rawValue)
                }
                return value
            }
        }
        if command == "people actions" || command == "people collect" {
            return try meetingActions(input, collect: command == "people collect")
        }
        if command == "people show" {
            return try personSection(fetch(PersonRecord.self, input.id()), input)
        }
        let service = PeopleService(database: db)
        let before: PersonRecord?
        if command == "people add" { before = nil }
        else {
            let person = try fetch(PersonRecord.self, input.id())
            try input.checkVersion(person)
            before = person
        }
        var value = before ?? PersonRecord(name: input.string("name"))
        var result: Object = [:]
        var saved = false
        switch command {
        case "people add", "people update":
            guard ["name", "role", "context", "cadence", "next"].contains(where: input.has) else {
                throw DaymarkError("Provide a field to change.")
            }
            if input.has("name") { value.name = input.string("name").trimmingCharacters(in: .whitespacesAndNewlines) }
            if input.has("role") { value.role = input.string("role").trimmingCharacters(in: .whitespacesAndNewlines) }
            if input.has("context") { value.context = input.string("context").trimmingCharacters(in: .whitespacesAndNewlines) }
            if input.has("cadence") { value.cadence = input.integer("cadence") == 0 ? nil : input.integer("cadence") }
            if input.has("next") { value.nextContact = input.string("next") == "none" ? nil : try input.day("next") }
        case "people log":
            guard let channel = PersonRecord.Channel(rawValue: input.string("channel")) else {
                throw DaymarkError("Choose a conversation channel.")
            }
            let log = try PersonRecord.Conversation(day: input.day(), channel: channel, text: input.string("summary"))
            try value.log(log)
            result["conversation"] = log.id.uuidString
        case "people followup":
            guard let direction = PersonRecord.Direction(rawValue: input.string("direction")) else {
                throw DaymarkError("Choose waiting or promised.")
            }
            let item = try PersonRecord.FollowUp(input.string("title"), direction: direction,
                                                due: input.has("due") ? input.day("due") : nil)
            value.followUps.insert(item, at: 0)
            result["followUp"] = item.id.uuidString
        case "people resolve", "people task":
            let id = try input.id("followUp")
            guard let index = value.followUps.firstIndex(where: { $0.id == id }) else {
                throw DaymarkError("No follow-up with this ID belongs to this person.")
            }
            if command == "people resolve" {
                guard (value.followUps[index].resolvedAt != nil) != input.flag("done") else {
                    throw DaymarkError("This follow-up already has that state.")
                }
                value.followUps[index].resolve(input.flag("done"))
            } else if input.has("task") {
                guard !input.has("allowDuplicate") else { throw DaymarkError("Use allowDuplicate only to create a task.") }
                value.followUps[index].taskID = try input.optionalID("task", clearable: true)
            } else {
                let change = try service.makeTask(for: id, in: value, allowDuplicate: input.flag("allowDuplicate"))
                guard let updated = change.after, let created = change.createdTask else {
                    throw DaymarkError("Could not create this follow-up's task.")
                }
                saved = true
                value = updated
                result["createdTask"] = created.id.uuidString
            }
        case "people link":
            guard input.has("task") != input.has("note") else { throw DaymarkError("Choose one task or note UUID.") }
            let key = input.has("task") ? "task" : "note"
            let id = try input.id(key)
            var ids = key == "task" ? value.taskIDs : value.noteIDs
            if input.flag("remove") {
                guard ids.contains(id) else { throw DaymarkError("No such reference is attached.") }
                ids.removeAll { $0 == id }
            } else { ids.append(id) }
            if key == "task" { value.taskIDs = ids }
            else if input.flag("remove") { value.unlinkNote(id) }
            else { value.noteIDs = ids }
        default: throw DaymarkError("Unknown People command.")
        }
        if !saved { try service.save(value, replacing: before) }
        result["id"] = value.id.uuidString
        result["version"] = try Wire.digest(value)
        return result
    }
}
