import Foundation
import DaymarkCore

extension Command {
    static var goals: [Command] {
        let number = 0...OutcomeGoal.limit
        let measure: [Field] = [
            Field("name", "What this measure represents.", required: true),
            Field("source", "Value is manual. Other sources count activity in the goal period.",
                  options: OutcomeGoal.Target.Source.allCases.map(\.rawValue)),
            Field("baseline", "Initial manual reading. Defaults to zero.", .integer, bounds: number),
            Field("target", "Desired reading. May be lower than a manual baseline.", .integer, required: true, bounds: number),
            Field("unit", "Optional label for a manual measure."),
            Field("tag", "Required tag on completed tasks, without #."),
            Field("project", "Optional project UUID for completed tasks or Focus."),
            Field("habit", "For habit days, the habit UUID.")
        ]
        let edit = [Field.id, Field("ifVersion", "Latest reviewed goal version.", required: true)]
        return [
            Command("goal list", "Read outcomes and actual pace. Excludes personal notes and titles of source records.", .read,
                    [Field("archived", "Include archived goals.", .boolean)] + Field.paging),
            Command("goal show", "Inspect a goal and the value behind each measure. Personal notes are opt-in.", .read,
                    [.id, Field("notes", "Include the reason and latest 20 check-ins with notes.", .boolean)]),
            Command("goal add", "Create a dated goal with its first measure. Start defaults to today.", .write,
                    [.title, Field("start", "First local day."), Field("end", "Last local day, inclusive.", required: true),
                     Field("why", "Optional reason.")] + measure),
            Command("goal measure", "Add another measure. All measures count equally.", .write, edit + measure),
            Command("goal checkin", "Record a manual value, confidence or note on a local day.", .write,
                    edit + [.day, Field("measure", "Manual measure UUID."), Field("amount", "Current absolute value.", .integer, bounds: number),
                            Field("outlook", "Current confidence.", options: OutcomeGoal.CheckIn.Outlook.allCases.map(\.rawValue)),
                            Field("note", "Private note about progress or an obstacle.")]),
            Command("goal update", "Rename a goal, move its end date or change the archive flag.", .write,
                    edit + [Field("title", "New goal title."), Field("end", "New inclusive end date."),
                            Field("archived", "Archive or restore.", .boolean)])
        ]
    }
}

extension DaymarkAPI {
    func goals(_ command: String, _ p: Parameters) throws -> Object {
        let service = GoalService(database: db)
        func measure() throws -> OutcomeGoal.Target {
            guard let source = OutcomeGoal.Target.Source(rawValue: p.string("source", "value")) else {
                throw DaymarkError("Unknown measure.")
            }
            let project = try p.optionalID("project"), habit = try p.optionalID("habit")
            if let project { _ = try fetch(Project.self, project) }
            if let habit { _ = try fetch(Habit.self, habit) }
            return OutcomeGoal.Target(name: p.string("name"), source: source, from: p.integer("baseline"),
                                      to: p.integer("target"), unit: p.string("unit"), projectID: project,
                                      tag: p.has("tag") ? p.string("tag") : nil, habitID: habit)
        }
        func basic(_ goal: OutcomeGoal) throws -> Object {
            let calendar = Calendar(identifier: .gregorian)
            return ["id": goal.id.uuidString, "title": goal.title, "start": AgentUsageReport.dayKey(goal.start, calendar: calendar),
                    "end": AgentUsageReport.dayKey(goal.end, calendar: calendar), "archived": goal.archived,
                    "version": try Wire.digest(goal)]
        }
        func response(_ list: [OutcomeGoal], detail: Bool) throws -> [Object] {
            let measures = list.flatMap(\.targets)
            let habits = try measures.contains { $0.source == .habit } ? db.all(Habit.self) : []
            let filter = habits.filter { habit in measures.contains { $0.habitID == habit.id } }
            let projects = try measures.contains { $0.projectID != nil } ? db.all(Project.self) : []
            let tasks = try measures.contains { $0.source == .tasks || $0.projectID != nil } || filter.contains { $0.measure == .tasks }
                ? db.all(WorkItem.self) : []
            let sessions = try measures.contains { $0.source == .focus } || filter.contains { $0.measure == .focus }
                ? db.all(FocusSession.self) : []
            return try list.map { goal in
                let progress = GoalProgress(goal, tasks: tasks, sessions: sessions, projects: projects, habits: filter)
                var fields = try basic(goal)
                fields["state"] = progress.state.rawValue
                fields["progress"] = progress.ratio
                fields["daysLeft"] = progress.daysLeft
                fields["pace"] = progress.pace
                fields["reached"] = progress.reached
                fields["measures"] = goal.targets.count
                if detail {
                    fields["readings"] = try progress.readings.map { item -> Object in
                        var value = try Wire.object(item.target)
                        if let issue = item.issue { value["issue"] = issue }
                        else {
                            value["actual"] = item.current
                            value["progress"] = item.fraction
                            value["remaining"] = item.remaining
                        }
                        return value
                    }
                    if p.flag("notes") {
                        fields["why"] = goal.why
                        fields["checkIns"] = try goal.checkIns.suffix(20).map(Wire.object)
                    }
                }
                return fields
            }
        }
        switch command {
        case "goal list":
            let list = try db.all(OutcomeGoal.self).filter { p.flag("archived") || !$0.archived }
            let offset = p.integer("offset")
            let page = list.dropFirst(offset).prefix(p.integer("limit", 50))
            var result: Object = ["items": try response(Array(page), detail: false), "total": list.count]
            if offset + page.count < list.count { result["nextOffset"] = offset + page.count }
            return result
        case "goal show":
            return try response([fetch(OutcomeGoal.self, p.id())], detail: true)[0]
        case "goal add":
            let value = try OutcomeGoal(title: p.string("title"), why: p.string("why"), start: p.day("start"), end: p.day("end"),
                                        targets: [measure()])
            try service.replace(nil, with: value)
            var result = try basic(value)
            result["measure"] = value.targets.first?.id.uuidString
            return result
        case "goal measure", "goal checkin", "goal update":
            let original = try fetch(OutcomeGoal.self, p.id())
            try p.checkVersion(original)
            var edited = original
            if command == "goal measure" {
                edited.targets.append(try measure())
            } else if command == "goal checkin" {
                guard p.has("measure") == p.has("amount") else {
                    throw DaymarkError("Use a measure and amount together.")
                }
                let readings = try p.has("measure") ? [OutcomeGoal.CheckIn.Value(p.id("measure"), p.integer("amount"))] : []
                let note = try OutcomeGoal.CheckIn(day: p.day(), note: p.string("note"),
                                                   outlook: OutcomeGoal.CheckIn.Outlook(rawValue: p.string("outlook")),
                                                   readings: readings)
                edited = try original.checkingIn(note)
            } else {
                guard ["archived", "end", "title"].contains(where: p.has) else { throw DaymarkError("Provide a goal change.") }
                if p.has("end") { edited.end = try p.day("end") }
                edited.title = p.string("title", edited.title)
                edited.archived = p.flag("archived", edited.archived)
            }
            try service.replace(original, with: edited)
            var result = try basic(edited)
            if command == "goal measure" { result["measure"] = edited.targets.last?.id.uuidString }
            return result
        default: throw DaymarkError("Unknown goal action.")
        }
    }
}
