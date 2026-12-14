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
            Command("workspace backup", "Compare tasks, projects, notes, research, focus, task views and routines with the last backup receipt. The desktop has the full inventory. The file is not rechecked.", .read),
            Command("workspace today", "Read today’s tasks, deadlines, focus session and active agent summaries."),
            Command("review days", "Summarize task progress and finished focus sessions through a date.", .read,
                    [.day, Field("days", "Calendar days. Default 7.", .integer, bounds: 1...366)]),
            Command("focus status", "Check the current focus or break timer and remaining seconds."),
            Command("focus history", "List focus sessions with elapsed time.", .read, [.task] + Field.paging),
            Command("focus start", "Start a focus session, optionally linked to a task.", .write,
                    [.task, Field("minutes", "Session length. Default 25.", .integer, bounds: 1...480)]),
            Command("focus break", "Start a pausable break. Finished breaks are discarded.", .write,
                    [Field("minutes", "Break length. Default 5.", .integer, bounds: 1...60)]),
            Command("focus mark", "Save a note about where to continue on an active or finished work session.", .write,
                    [.id, .version, Field("text", "Note, up to 500 characters."), Field("clear", "Remove the note.", .boolean)]),
            Command("focus pause", "Pause the current timer.", .write, [.version]),
            Command("focus resume", "Resume the current timer.", .write, [.version]),
            Command("focus finish", "Finish the current timer.", .write, [.version])
        ] + timeEstimates
    }
}

extension DaymarkAPI {
    func workspace(_ name: String, _ p: Parameters) throws -> Object {
        let now = Date()
        switch name {
        case "review estimates", "focus log", "focus correct": return try timeEstimates(name, p)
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
        case "workspace backup": return try backupStatus()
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
            let items = try db.all(FocusSession.self)
                .filter { !$0.isBreak && (task == nil || $0.taskID == task) }
                .sorted { $0.startedAt > $1.startedAt }
            return try p.page(items) { try sessionData($0, now) }
        case "focus start":
            // The CLI can also log follow-up work against a completed task.
            let session = try FocusService(database: db).start(.work(p.optionalID("task")),
                minutes: p.integer("minutes", 25), requireOpen: false, now: now)
            return try sessionData(session, now)
        case "focus break":
            let session = try FocusService(database: db).start(.rest, minutes: p.integer("minutes", 5), now: now)
            return try sessionData(session, now)
        case "focus mark":
            let text = p.string("text").trimmingCharacters(in: .whitespacesAndNewlines)
            guard p.flag("clear") ? !p.has("text") : !text.isEmpty else {
                throw DaymarkError("Supply a note or use clear to remove it.")
            }
            return try db.transaction {
                let snapshot = try fetch(FocusSession.self, p.id())
                try p.checkVersion(snapshot)
                return try sessionData(FocusService(database: db).mark(snapshot, text: text), now)
            }
        case "focus pause", "focus resume", "focus finish":
            return try db.transaction {
                guard let current = try db.all(FocusSession.self).first(where: \.active) else {
                    throw DaymarkError("No active timer.")
                }
                try p.checkVersion(current)
                let session = try FocusService(database: db).change(current) { session in
                    switch name {
                    case "focus pause": session.pause(at: now)
                    case "focus resume": session.resume(at: now)
                    default: session.finish(at: now)
                    }
                }
                return try sessionData(session, now)
            }
        default: throw DaymarkError("Unknown workspace action.")
        }
    }

    func sessionData(_ session: FocusSession?, _ now: Date) throws -> Object {
        guard let session else { return ["active": false] }
        var result = try Wire.object(session)
        result["version"] = try Wire.digest(session)
        result["isManual"] = session.isManual
        result["entered"] = nil
        result["isBreak"] = session.isBreak
        result["rest"] = nil
        result["active"] = session.active && session.remaining(at: now) > 0
        result["paused"] = session.paused
        result["elapsedSeconds"] = session.elapsed(at: now)
        result["remainingSeconds"] = session.remaining(at: now)
        return result
    }
}
