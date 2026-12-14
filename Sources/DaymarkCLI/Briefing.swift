import Foundation
import DaymarkCore

extension Command {
    static var briefing: [Command] {
        let day = Field("day", "Civil day, default today.")
        let version = Field("ifVersion", "Briefing version from brief show for this day.", required: true)
        return [
            Command("brief show", "See priorities, suggestions and items needing attention. Reads local records only.", .read, [
                day, Field("offset", "Skip this many pending alerts.", .integer, bounds: 0...1_000_000),
                Field("limit", "How many pending alerts to include.", .integer, bounds: 1...50)
            ]),
            Command("brief set", "Set up to three priorities or an intention without changing the task schedule.", .write, [
                day, version, Field("tasks", "Ordered open task UUIDs. Supply [] to clear.", .array),
                Field("intention", "One short intention up to 240 characters. An empty string clears it.")
            ])
        ]
    }
}

extension DaymarkAPI {
    func brief(_ command: String, _ input: Parameters) throws -> Object {
        let day = try input.day()
        let empty = BriefPlan(day: day)
        let plan = try db.get(BriefPlan.self, id: empty.id) ?? empty
        if command == "brief set" {
            guard input.string("ifVersion") == (try Wire.digest(plan)) else {
                throw DaymarkError("This briefing changed. Read brief show for the same day before saving.")
            }
            guard input.has("tasks") || input.has("intention") else {
                throw DaymarkError("Supply tasks or intention.")
            }
            var proposed = plan
            if input.has("tasks") { proposed.taskIDs = try input.ids("tasks") }
            if input.has("intention") { proposed.intention = input.string("intention") }
            let result = try proposed.save(in: db, replacing: plan)
            return ["day": result.dayKey, "version": try Wire.digest(result),
                    "tasks": result.taskIDs.map(\.uuidString), "intention": result.intention]
        }
        let snapshot = try BriefSnapshot(day: day, plan: plan,
                                         tasks: db.all(WorkItem.self), projects: db.all(Project.self),
                                         agents: db.all(AgentRun.self), routines: db.all(Routine.self),
                                         decisions: DecisionIndex(notes: db.all(Note.self)))
        func task(_ item: WorkItem) -> Object {
            ["id": item.id.uuidString, "title": item.title, "minutes": item.duration, "done": item.isDone]
        }
        let pending = input.page(snapshot.pending) { item -> Object in
            var value: Object = ["reason": item.reason.rawValue, "source": item.source.uuidString,
                                  "title": item.title, "detail": item.detail]
            if let date = item.date {
                switch item.reason {
                case .decisionReview, .milestone, .overdue, .due: value["day"] = AgentUsageReport.dayKey(date, calendar: Calendar(identifier: .gregorian))
                default: value["at"] = ISO8601DateFormatter().string(from: date)
                }
            }
            return value
        }
        return ["day": plan.dayKey, "version": try Wire.digest(plan), "intention": plan.intention,
                "tasks": plan.taskIDs.map(\.uuidString), "priorities": snapshot.priorities.map(task),
                "remainingMinutes": snapshot.minutes, "missing": snapshot.missing, "pending": pending,
                "reviewedCount": snapshot.reviewed.count, "scheduledCount": snapshot.scheduled.count,
                "suggestions": snapshot.suggestions.map(task), "includesAppleCalendar": false]
    }
}
