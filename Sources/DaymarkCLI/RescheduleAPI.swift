import Foundation
import DaymarkCore

extension Command {
    static var rescheduling: [Command] {
        let fields: [Field] = [
            Field("day", "Source day for disrupted time blocks. Today by default."),
            Field("days", "Search one to seven calendar days from the source day or today, whichever is later.", .integer, bounds: 1...7),
            Field("resume", "Reserve the first search day until HH:mm. Use 24:00 to reserve the entire day."),
            Field("tasks", "Selected affected task UUIDs, up to 96. Omit for automatic selection. Pass [] to keep all times.", .array),
            Field("start", "Start of the simple workday. Default 09:00."),
            Field("end", "End of the simple workday. Default 17:00, up to 24:00."),
            Field("gap", "Minimum gap between blocks, in minutes.", .integer, bounds: 0...1440),
            Field("skipWeekends", "Keep weekends clear.", .boolean)
        ] + Field.paging
        return [
            Command("replan preview", "Review affected time blocks and later openings. No Apple Calendar data. Read all pages before applying.", .read, fields),
            Command("replan apply", "Move only tasks in the approved proposal. Applies all pages. No Apple Calendar data.", .write,
                    fields + [Field("digest", "Digest from replan preview with the same inputs.", required: true)])
        ]
    }
}

extension DaymarkAPI {
    func replan(_ command: String, _ input: Parameters) throws -> Object {
        let saved = try WorkHours.active(in: db)
        if saved != nil && (input.has("start") || input.has("end")) {
            throw DaymarkError("Omit start and end while a saved work week is active.")
        }
        let options = try Reschedule.Options(day: input.day(), days: input.integer("days", 1),
            resume: input.has("resume") ? input.minute("resume", midnight: true) : nil,
            start: input.minute("start", fallback: "09:00"), end: input.minute("end", fallback: "17:00", midnight: true),
            gap: input.integer("gap"), skipWeekends: input.flag("skipWeekends"),
            selection: input.has("tasks") ? input.ids("tasks") : nil)
        let apply = command == "replan apply"
        let proposal: Reschedule
        if apply {
            proposal = try Reschedule.apply(options, digest: input.string("digest"), in: db).proposal
        } else {
            proposal = try Reschedule.preview(options, in: db)
        }
        let civil = Calendar(identifier: .gregorian)
        func day(_ value: Date) -> String { AgentUsageReport.dayKey(value, calendar: civil) }
        func clock(_ value: Int) -> String { String(format: "%02d:%02d", value / 60, value % 60) }
        var result = input.page(proposal.rows) { row -> Object in
            var item: Object = [
                "id": row.id.uuidString, "title": row.original.title, "duration": row.original.duration,
                "originalDay": day(proposal.options.day), "originalTime": clock(row.original.minute ?? 0),
                "causes": row.causes.map(\.rawValue), "selected": row.selected, "state": row.state.rawValue
            ]
            if row.original.isOpenRepeat { item["repetition"] = row.original.repetition.rawValue }
            if let deadline = row.original.deadline { item["deadline"] = day(deadline) }
            if let detail = row.explanation { item["reason"] = detail }
            if let change = row.change, let target = change.after.day, let minute = change.after.minute {
                item["newDay"] = day(target)
                item["newTime"] = clock(minute)
            }
            return item
        }
        result["digest"] = proposal.digest
        result["applied"] = apply
        result["sourceDay"] = day(options.day)
        result["firstDay"] = day(proposal.firstDay)
        result["days"] = options.days
        result["timeZone"] = civil.timeZone.identifier
        result["selected"] = proposal.selectedCount
        result["moves"] = proposal.changes.count
        result["minutesMoved"] = proposal.movedMinutes
        result["deferred"] = proposal.deferredCount
        result["includesAppleCalendar"] = false
        result["usesSavedHours"] = saved != nil
        return result
    }
}
