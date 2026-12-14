import DaymarkCore
import Foundation

extension Command {
    static let repeatFields = [
        Field("repeat", "Set a fresh repeat preset. Omit to edit only the supplied repeat options.",
              options: Repetition.allCases.map(\.rawValue)),
        Field("repeatEvery", "Interval in the selected units. Defaults to 1.", .integer, bounds: Recurrence.intervalRange),
        Field("repeatBasis", "Advance from the planned day or actual completion.",
              options: Recurrence.Basis.allCases.map(\.rawValue)),
        Field("repeatDays", "Weekly plan or ordinal month pattern. Use mon, tue, wed, thu, fri, sat or sun. One day for ordinal months.", .array),
        Field("repeatMonth", "Monthly plan. For first, second, third, fourth or last, choose one weekday in repeatDays.",
              options: Recurrence.Month.allCases.map(\.rawValue)),
        Field("repeatUntil", "Last allowed local date, inclusive. Use none to clear. Replaces repeatCount."),
        Field("repeatCount", "Remaining occurrences including this task. Use 0 for no count limit. Replaces repeatUntil.",
              .integer, bounds: 0...Recurrence.countRange.upperBound)
    ]
}

extension Parameters {
    func applyRepeat(to task: inout WorkItem) throws {
        guard Command.repeatFields.contains(where: { has($0.name) }) else { return }
        let frequency = Repetition(rawValue: string("repeat")) ?? task.repetition
        if frequency == .never && Command.repeatFields.dropFirst().contains(where: { has($0.name) }) {
            throw DaymarkError("Choose a repeat preset before setting options.")
        }
        var rule = has("repeat") ? Recurrence() : task.recurrence ?? Recurrence()
        rule.every = integer("repeatEvery", rule.every)
        if let basis = Recurrence.Basis(rawValue: string("repeatBasis")) { rule.basis = basis }
        if let month = Recurrence.Month(rawValue: string("repeatMonth")) { rule.month = month }
        if has("repeatDays") {
            rule.weekdays = try list("repeatDays").map {
                guard let day = Recurrence.Weekday(rawValue: $0.lowercased()) else {
                    throw DaymarkError("Use mon, tue, wed, thu, fri, sat or sun in repeatDays.")
                }
                return day
            }
        }
        if has("repeatUntil") && has("repeatCount") {
            throw DaymarkError("Choose either repeatUntil or repeatCount.")
        }
        if has("repeatUntil") {
            rule.until = string("repeatUntil") == "none" ? nil : try day("repeatUntil")
            if rule.until != nil { rule.remaining = nil }
        }
        if has("repeatCount") {
            rule.remaining = integer("repeatCount") == 0 ? nil : integer("repeatCount")
            if rule.remaining != nil { rule.until = nil }
        }
        try task.setRecurrence(frequency, options: rule)
    }
}

extension DaymarkAPI {
    private func repeatDay(_ date: Date) -> String {
        AgentUsageReport.dayKey(date, calendar: Calendar(identifier: .gregorian))
    }

    func repeatRows(_ item: WorkItem, count: Int = 3, at completion: Date = Date()) throws -> [Object] {
        try item.upcomingRepeats(count: count, ifCompletedAt: completion).map { occurrence in
            var row: Object = ["localDay": repeatDay(occurrence.day),
                               "adjustedDay": occurrence.adjustedDay, "adjustedTime": occurrence.adjustedTime]
            row["time"] = occurrence.minute.map { String(format: "%02d:%02d", $0 / 60, $0 % 60) }
            row["localDeadline"] = occurrence.deadline.map(repeatDay)
            return row
        }
    }

    func occurrences(_ p: Parameters) throws -> Object {
        if p.has("resume") {
            guard !p.has("completion"), !p.has("count"),
                  !Command.repeatFields.contains(where: { p.has($0.name) }) else {
                throw DaymarkError("Preview a skip with only id and resume.")
            }
            return try advance(p, apply: false)
        }
        let source = try fetch(WorkItem.self, p.id())
        var draft = source
        try p.applyRepeat(to: &draft)
        let completion = try p.day("completion")
        let rows = try repeatRows(draft, count: p.integer("count", 5), at: completion)
        var response: Object = [
            "id": draft.id.uuidString, "version": try Wire.digest(source),
            "repetition": draft.repetition.rawValue, "basis": (draft.recurrence?.basis ?? .planned).rawValue,
            "assumingCompletion": repeatDay(completion), "items": rows, "timeZone": TimeZone.current.identifier,
            "previewOnly": true, "done": draft.isDone
        ]
        response["nextID"] = draft.nextID?.uuidString
        response["recurrence"] = try draft.recurrence.map(Wire.object)
        return response
    }

    func advance(_ p: Parameters, apply: Bool) throws -> Object {
        let task = try fetch(WorkItem.self, p.id())
        let day = p.string("resume") == "next" ? nil : try p.day("resume")
        let proposal = try RecurrenceAdvance(task: task, onOrAfter: day)
        let digest = try Wire.digest(proposal)
        guard !apply || p.string("digest") == digest else {
            throw DaymarkError("The repeat changed. Review the proposed move again before applying it.")
        }
        let response: Object = [
            "previewOnly": !apply, "digest": digest, "skipped": proposal.skipped,
            "before": try taskData(proposal.before), "after": try taskData(proposal.after, full: true),
            "timeZone": TimeZone.current.identifier
        ]
        if apply { try proposal.apply(in: db) }
        return response
    }
}
