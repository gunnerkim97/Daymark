import DaymarkCore
import Foundation

extension Command {
    static var workspace: [Command] {
        [
            Command("workspace search", "Search tasks, projects, milestones, notes, questions, run summaries, routines and saved task views.", .read, [
                Field("query", "All terms must match. Prefix a tag with #.", required: true),
                Field("kind", "Only return results of this type.", options: WorkspaceSearch.Kind.allCases.map(\.rawValue)),
                Field("limit", "Maximum results. Defaults to 25.", .integer, bounds: 1...200)
            ]),
            Command("workspace today", "Read today’s tasks, deadlines, focus session and active agent summaries."),
            Command("review days", "Summarize task progress and finished focus sessions through a date.", .read,
                    [.day, Field("days", "Calendar days. Default 7.", .integer, bounds: 1...366)]),
            Command("focus status", "Check the current focus session and remaining seconds."),
            Command("focus history", "List focus sessions with elapsed time.", .read, [.task] + Field.paging),
            Command("focus start", "Start a focus session, optionally linked to a task.", .write,
                    [.task, Field("minutes", "Session length. Default 25.", .integer, bounds: 1...480)]),
            Command("focus pause", "Pause the current focus session.", .write),
            Command("focus resume", "Resume the current focus session.", .write),
            Command("focus finish", "Finish the current focus session.", .write)
        ]
    }
}

extension DaymarkAPI {
    func workspace(_ name: String, _ p: Parameters) throws -> Object {
        let now = Date()
        switch name {
        case "workspace search":
            let kind = WorkspaceSearch.Kind(rawValue: p.string("kind"))
            let search = try WorkspaceSearch(
                tasks: kind == nil || kind == .task ? db.all(WorkItem.self) : [],
                notes: kind == nil || kind == .note ? db.all(Note.self) : [],
                projects: kind == nil || kind == .task || kind == .project || kind == .milestone ? db.all(Project.self) : [],
                questions: kind == nil || kind == .question ? db.all(ResearchQuestion.self) : [],
                routines: kind == nil || kind == .routine ? db.all(Routine.self) : [],
                runs: kind == nil || kind == .run ? db.all(AgentRun.self) : [],
                views: kind == nil || kind == .view ? db.all(TaskViewRule.self) + TaskViewRule.starters : []
            )
            let hits = search.matches(p.string("query"), only: kind, limit: p.integer("limit", 25))
            return ["items": try hits.map(Wire.object), "count": hits.count]
        case "workspace today":
            let items = try db.all(WorkItem.self)
            let runs = try db.all(AgentRun.self).filter { !$0.status.isTerminal }
            let agenda = Planner().day(now, tasks: items)
            let current = try db.all(FocusSession.self).first(where: \.active)
            let planned = items.filter { $0.belongs(to: now) }.sorted(by: WorkItem.plannedOrder)
            let overdue = items.filter { $0.isOverdue(asOf: now) }.sorted(by: Planner.order)
            return [
                "localDay": AgentUsageReport.dayKey(now, calendar: Calendar(identifier: .gregorian)),
                "timeZone": TimeZone.current.identifier,
                "planned": try planned.prefix(50).map { try taskData($0) }, "plannedCount": planned.count,
                "bookedMinutes": agenda.bookedMinutes, "conflictMinutes": agenda.conflictMinutes,
                "due": try agenda.due.prefix(50).map { try taskData($0) }, "dueCount": agenda.due.count,
                "overdue": try overdue.prefix(50).map { try taskData($0) }, "overdueCount": overdue.count,
                "inboxCount": items.filter { $0.day == nil && !$0.isDone }.count,
                "agents": try runs.prefix(20).map { try agentData($0) }, "activeAgents": runs.count,
                "focus": try sessionData(current, now)
            ]
        case "review days":
            let days = try DailyActivity.series(through: p.day(), days: p.integer("days", 7),
                                                tasks: db.all(WorkItem.self), sessions: db.all(FocusSession.self))
            let summary: [Object] = days.map { day in
                ["localDay": AgentUsageReport.dayKey(day.day, calendar: Calendar(identifier: .gregorian)),
                 "planned": day.planned.count, "completed": day.completed.count,
                 "remaining": day.remaining.count, "focusMinutes": day.minutes]
            }
            return ["items": summary]
        case "focus status": return try sessionData(db.all(FocusSession.self).first(where: \.active), now)
        case "focus history":
            let task = try p.optionalID("task")
            let items = try db.all(FocusSession.self).filter { task == nil || $0.taskID == task }
            return try p.page(items) { try sessionData($0, now) }
        default:
            return try db.transaction {
                var current = try db.all(FocusSession.self).first(where: \.active)
                if name == "focus start" {
                    if var previous = current {
                        guard previous.remaining(at: now) == 0 else { throw DaymarkError("Finish the current session first.") }
                        previous.finish(at: now)
                        try db.save(previous)
                    }
                    let item = try p.optionalID("task").map { try fetch(WorkItem.self, $0) }
                    current = FocusSession(task: item, minutes: p.integer("minutes", 25), now: now)
                }
                guard var session = current else { throw DaymarkError("No active focus session.") }
                switch name {
                case "focus start": break
                case "focus pause": session.pause(at: now)
                case "focus resume": session.resume(at: now)
                case "focus finish": session.finish(at: now)
                default: throw DaymarkError("Unknown focus action.")
                }
                try db.save(session)
                return try sessionData(session, now)
            }
        }
    }

    private func sessionData(_ session: FocusSession?, _ now: Date) throws -> Object {
        guard let session else { return ["active": false] }
        var result = try Wire.object(session)
        result["active"] = session.active && session.remaining(at: now) > 0
        result["paused"] = session.paused
        result["elapsedSeconds"] = session.elapsed(at: now)
        result["remainingSeconds"] = session.remaining(at: now)
        return result
    }
}
