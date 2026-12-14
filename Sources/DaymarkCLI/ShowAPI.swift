import Foundation
import DaymarkCore

extension Command {
    static var shows: [Command] {
        let details = Field("details", "Include speaker names and private cue directions.", .boolean)
        let outline: [Field] = [
            Field("title", "Running order title. Defaults to the chosen meeting title."),
            .day, Field("start", "Local 24-hour HH:mm.", required: true),
            Field("finish", "Optional protected HH:mm finish. Add +1 after midnight."),
            Field("text", "One cue per line. Optional @HH:mm, duration/minimum in minutes or m:ss, title | speaker | notes. Use either text or note."),
            Field("note", "Meeting note UUID. Copy agenda lines only. Defaults to the meeting day."),
            Field("minutes", "Default minutes per untimed cue or agenda line.", .integer, bounds: 1...720),
            Field("ifVersion", "Optional meeting version from show propose. Reject an agenda changed since review.")
        ]
        return [
            Command("show list", "Find running orders by title. Shows start times, draft state and counts.", .read,
                    [.query] + Field.paging),
            Command("show plan", "Read a running order with scheduled times, protected minimums and deadline risk.", .read,
                    [.id, details] + Field.paging),
            Command("show delay", "Test one overrun against the next fixed start or finish in a saved plan. No changes.", .read, [
                .id, Field("cue", "Cue UUID from show plan.", required: true),
                Field("seconds", "Hypothetical overrun in whole seconds.", .integer, required: true,
                      bounds: 0...ShowCue.maximumSeconds),
                Field("protect", "Flexible cue UUIDs to leave uncut in this trial.", .array)
            ] + Field.paging),
            Command("show live", "Read the active show clock, upcoming cues and possible cuts. Cannot advance, hold or apply.", .read,
                    [details] + Field.paging),
            Command("show runs", "List recorded rehearsals and shows for a running order, latest first.", .read,
                    [.id] + Field.paging),
            Command("show report", "Compare each cue’s original, adjusted and actual times for one past run.", .read,
                    [.id, Field("run", "Run UUID from show runs.", required: true), details] + Field.paging),
            Command("show propose", "Preview timed cues from pasted lines or one meeting agenda. Does not save.", .read,
                    outline + [details] + Field.paging),
            Command("show add", "Save a new running order draft for operator review. No approval, live changes or edits to existing plans.",
                    .write, outline)
        ]
    }
}

extension DaymarkAPI {
    private func showClock(_ date: Date) -> String { date.formatted(.iso8601) }
    private func showListItem(_ order: ShowOrder) -> Object {
        [
            "id": order.id.uuidString, "title": order.plan.title, "needsReview": order.needsReview,
            "day": AgentUsageReport.dayKey(order.plan.day, calendar: Calendar(identifier: .gregorian)),
            "startMinute": order.plan.minute, "cues": order.plan.cues.count, "runs": order.history.count
        ]
    }

    private func showRunItem(_ run: ShowRun) -> Object {
        var value: Object = [
            "run": run.id.uuidString, "title": run.schedule.title, "rehearsal": run.rehearsal,
            "plannedStart": showClock(run.schedule.start), "started": showClock(run.first),
            "performed": run.performed, "cues": run.schedule.rows.count, "complete": run.completed
        ]
        if let last = run.last { value["ended"] = showClock(last) }
        if let end = run.schedule.finish { value["finishBy"] = showClock(end) }
        return value
    }

    private func showRows(_ timeline: ShowTimeline, input: Parameters, live: ShowRecovery? = nil, saved: Bool = true, history: Bool = false) -> Object {
        var output = input.page(timeline.slots) { slot in
            let beat = slot.beat
            var value: Object = [
                "number": slot.index + 1, "title": beat.cue.title, "plannedStart": showClock(slot.plannedStart),
                "seconds": beat.cue.seconds, "minimumSeconds": beat.cue.minimum, "targetSeconds": beat.target
            ]
            if saved { value["cue"] = beat.id.uuidString }
            if let fixed = beat.fixedAt { value["fixedAt"] = showClock(fixed) }
            if let actual = beat.started {
                value["started"] = showClock(actual)
                value["heldSeconds"] = beat.held
            } else if !history { value["expectedStart"] = showClock(slot.start) }
            if history { value["performed"] = beat.ended != nil }
            if let actual = beat.actual { value["actualSeconds"] = actual }
            if let ended = beat.ended { value["ended"] = showClock(ended) }
            if input.flag("details") { value["speaker"] = beat.cue.speaker; value["direction"] = beat.cue.direction }
            if let change = live?.changes.first(where: { $0.id == beat.id }) {
                value["possibleCutSeconds"] = change.seconds
            }
            return value
        }
        output["expectedEnd"] = showClock(timeline.end)
        if let deadline = timeline.deadline {
            output["deadline"] = ["number": deadline.index + 1, "title": deadline.title, "finish": deadline.cueID == nil,
                                  "time": showClock(deadline.time), "arrival": showClock(deadline.arrival),
                                  "lateSeconds": deadline.late] as Object
        }
        return output
    }

    private func showDelay(_ order: ShowOrder, _ input: Parameters) throws -> Object {
        let schedule = try order.plan.schedule()
        let protected = Set(try input.ids("protect"))
        let trial = try ShowDelay(schedule: schedule, cueID: input.id("cue"), seconds: input.integer("seconds"),
                                  protecting: protected)
        guard protected.isSubset(of: Set(trial.changes.map(\.id))) else {
            throw DaymarkError("Protect only flexible cues between this cue and the next fixed time.")
        }
        var data = input.page(trial.changes) { change in
            [
                "cue": change.id.uuidString, "title": change.beat.cue.title,
                "seconds": change.beat.target, "minimumSeconds": change.beat.cue.minimum,
                "cutSeconds": change.seconds, "revisedSeconds": change.revised
            ]
        }
        data["id"] = order.id.uuidString
        data["trial"] = true
        data["cueTitle"] = trial.cue.title
        data["cue"] = trial.cue.id.uuidString
        data["overrunSeconds"] = trial.seconds
        data["savedSeconds"] = trial.saved
        data["endWithoutCuts"] = showClock(trial.end)
        if let before = trial.deadline, let after = trial.adjusted {
            data["target"] = before.title
            if let id = before.cueID { data["targetCue"] = id.uuidString }
            data["targetTime"] = showClock(before.time)
            data["arrival"] = showClock(before.arrival)
            data["lateSeconds"] = before.late
            data["afterCuts"] = showClock(after.arrival)
            data["lateAfterCutsSeconds"] = after.late
            data["allowanceSeconds"] = trial.allowance
        }
        return data
    }

    private func showProposal(_ input: Parameters, save: Bool) throws -> Object {
        guard input.has("text") != input.has("note") else { throw DaymarkError("Choose either text or one meeting note.") }
        var note: Note?
        var text = input.string("text")
        if let id = try input.optionalID("note") {
            let value = try fetch(Note.self, id)
            try input.checkVersion(value)
            guard let agenda = value.displayMeeting?.agenda else { throw DaymarkError("Choose a meeting note with an agenda.") }
            note = value
            text = agenda
        } else if input.has("ifVersion") { throw DaymarkError("Use ifVersion with a meeting note.") }
        let day = try input.has("day") ? input.day() : (note?.displayMeeting?.day ?? input.day())
        let cues = try ShowOutline.parse(text, defaultSeconds: input.integer("minutes", 5) * 60, agenda: note != nil)
        let plan = try ShowPlan(title: input.string("title", note?.title ?? ""), day: day, minute: input.minute("start"),
                                finishMinute: input.has("finish") ? ShowOutline.clock(input.string("finish")) : nil, cues: cues)
        let order = ShowOrder(plan: plan, needsReview: true)
        let schedule = try plan.schedule()
        var value = showListItem(order)
        if save {
            try db.transaction {
                if let note, try db.get(Note.self, id: note.id) != note {
                    throw DaymarkError("The meeting changed. Review the agenda again.")
                }
                try ShowService(database: db).save(order, replacing: nil)
            }
        } else {
            value.removeValue(forKey: "id")
            value.merge(showRows(ShowTimeline(plan: schedule), input: input, saved: false)) { _, new in new }
        }
        if let note {
            value["meetingID"] = note.id.uuidString
            value["meetingVersion"] = try Wire.digest(note)
        }
        return value
    }

    func show(_ command: String, _ input: Parameters) throws -> Object {
        switch command {
        case "show add", "show propose": return try showProposal(input, save: command == "show add")
        case "show list":
            let query = input.string("query")
            let orders = try db.all(ShowOrder.self).filter { query.isEmpty || $0.plan.title.localizedCaseInsensitiveContains(query) }
            return input.page(orders, transform: showListItem)
        case "show live":
            guard let live = try db.get(ShowLive.self, id: ShowLive.key) else { return ["live": false] }
            let now = Date()
            let timeline = ShowTimeline(live: live, at: now)
            let preview = ShowRecovery(live: live, at: now)
            var data = showRows(timeline, input: input, live: preview)
            data["id"] = live.orderID.uuidString
            data["run"] = live.run.id.uuidString
            data["live"] = true
            data["title"] = live.run.schedule.title
            data["rehearsal"] = live.run.rehearsal
            data["asOf"] = showClock(now)
            data["currentCue"] = live.current.id.uuidString
            data["currentNumber"] = live.index + 1
            data["remainingSeconds"] = timeline.remaining
            data["held"] = live.heldAt != nil
            if let held = live.heldAt { data["heldSince"] = showClock(held) }
            if let preview { data["lateAfterCutsSeconds"] = preview.residual }
            return data
        default: break
        }
        let order = try fetch(ShowOrder.self, input.id())
        switch command {
        case "show delay": return try showDelay(order, input)
        case "show plan":
            let schedule = try order.plan.schedule()
            var data = showRows(ShowTimeline(plan: schedule), input: input)
            data.merge(showListItem(order)) { _, new in new }
            if let finish = schedule.finish { data["finishBy"] = showClock(finish) }
            return data
        case "show runs": return input.page(order.history, transform: showRunItem)
        case "show report":
            let id = try input.id("run")
            guard let run = order.history.first(where: { $0.id == id }) else { throw DaymarkError("Choose a recorded run from this order.") }
            var data = showRows(ShowTimeline(plan: run.schedule), input: input, history: true)
            data.removeValue(forKey: "expectedEnd")
            data.removeValue(forKey: "deadline")
            data.merge(showRunItem(run)) { _, new in new }
            return data
        default: throw DaymarkError("Unknown show command.")
        }
    }
}
