import Foundation
import DaymarkCore

extension Command {
    static var habits: [Command] {
        let rules: [Field] = [
            Field("target", "Daily goal. Up to 1440 minutes for Focus.", .integer, bounds: 1...Habit.quantityLimit),
            Field("weekdays", "Scheduled weekdays, such as mon,wed,fri. Defaults to every day.", .array)
        ]
        let days = Field("days", "Window ending today. Defaults to 28 local days.", .integer, bounds: 1...366)
        let edit: [Field] = [.id, Field("ifVersion", "Version of the habit you reviewed.", required: true)]
        return [
            Command("habit list", "Read current goals and recent progress. Paused habits are optional.", .read,
                    [days, Field("paused", "Include paused habits.", .boolean)] + Field.paging),
            Command("habit history", "See each local day with its target, amount and state.", .read, [.id, days]),
            Command("habit add", "Create a habit starting today. No automatic reminders.", .write,
                    [.title, Field("measure", "Manual check-ins, finished focus minutes or completed tasks.",
                                   options: Habit.Measure.allCases.map(\.rawValue)),
                     Field("tag", "Restrict a task goal to one tag without #."),
                     Field("unit", "Unit for a manual count such as pages.")] + rules),
            Command("habit log", "Replace a daily count. Set amount to 0 to clear or skipped to true to excuse a day.", .write,
                    edit + [.day, Field("amount", "Absolute count. Manual only, or zero to clear.", .integer, bounds: 0...Habit.quantityLimit),
                            Field("skipped", "Skip a day without breaking a streak. Omit amount.", .boolean)]),
            Command("habit update", "Rename or change the target, days or pause setting from today.", .write,
                    edit + [Field("title", "New name."), Field("paused", "Pause or resume today.", .boolean)] + rules)
        ]
    }
}

extension DaymarkAPI {
    private func habitHistory(_ habits: [Habit], days: Int) throws -> HabitHistory {
        try HabitHistory(habits: habits, days: days,
                         tasks: habits.contains(where: { $0.measure == .tasks }) ? db.all(WorkItem.self) : [],
                         sessions: habits.contains(where: { $0.measure == .focus }) ? db.all(FocusSession.self) : [])
    }

    func habit(_ command: String, _ p: Parameters) throws -> Object {
        let service = HabitService(database: db)
        let now = Date()
        func fields(_ value: Habit) throws -> Object {
            var result: Object = ["id": value.id.uuidString, "title": value.title, "measure": value.measure.rawValue,
                                  "unit": value.unit, "version": try Wire.digest(value), "goal": try Wire.object(value.goal)]
            result["tag"] = value.tag
            return result
        }
        func daily(_ day: HabitHistory.Day) -> Object {
            ["day": AgentUsageReport.dayKey(day.id, calendar: Calendar(identifier: .gregorian)), "amount": day.amount,
             "target": day.target, "state": day.state.rawValue]
        }
        func summary(_ row: HabitHistory.Row) throws -> Object {
            var result = try fields(row.item)
            result["today"] = daily(row.current)
            result["met"] = row.met
            result["scheduled"] = row.opportunities
            result["currentStreak"] = row.streak
            result["bestStreak"] = row.best
            result["windowDays"] = row.days.count
            return result
        }
        func goal(_ old: Habit? = nil) throws -> Habit.Goal {
            let days = try p.has("weekdays") ? p.list("weekdays").map { day in
                guard let value = Recurrence.Weekday(rawValue: day.lowercased()) else {
                    throw DaymarkError("Use mon, tue, wed, thu, fri, sat or sun.")
                }
                return value
            } : old?.goal.days ?? Recurrence.Weekday.allCases
            return Habit.Goal(from: now, target: p.integer("target", old?.goal.target ?? 1),
                              days: days, paused: p.flag("paused", old?.goal.paused ?? false))
        }
        switch command {
        case "habit list":
            let items = try db.all(Habit.self).filter { p.flag("paused") || !$0.goal.paused }
            let rows = try habitHistory(items, days: p.integer("days", 28)).rows
            return try p.page(rows, transform: summary)
        case "habit history":
            let item = try fetch(Habit.self, p.id())
            guard let row = try habitHistory([item], days: p.integer("days", 28)).rows.first else {
                throw DaymarkError("Habit not found.")
            }
            var report = try summary(row)
            report["days"] = row.days.map(daily)
            return report
        case "habit add":
            guard let measure = Habit.Measure(rawValue: p.string("measure", "manual")),
                  !p.has("unit") || measure == .manual, !p.has("tag") || measure == .tasks else {
                throw DaymarkError("Choose a manual unit or a task tag for the matching measure.")
            }
            let value = try Habit(title: p.string("title"), measure: measure, unit: p.string("unit"),
                                  tag: p.has("tag") ? p.string("tag") : nil,
                                  symbol: measure == .tasks ? .tasks : measure == .focus ? .focus : .leaf,
                                  goal: goal())
            try service.replace(nil, with: value)
            return try fields(value)
        case "habit update", "habit log":
            let item = try fetch(Habit.self, p.id())
            try p.checkVersion(item)
            let next: Habit
            if command == "habit log" {
                guard p.has("amount") != p.flag("skipped") else {
                    throw DaymarkError("Specify an amount or skip the day.")
                }
                next = try item.recording(day: p.day(), amount: p.integer("amount"), skipped: p.flag("skipped"))
            } else {
                guard ["weekdays","target","paused","title"].contains(where: p.has) else {
                    throw DaymarkError("Provide a setting to update.")
                }
                next = try item.editing(title: p.string("title", item.title), symbol: item.symbol, tint: item.tint, goal: goal(item))
            }
            try service.replace(item, with: next)
            return try fields(next)
        default: throw DaymarkError("Unknown habit action.")
        }
    }
}
