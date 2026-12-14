import Foundation
import DaymarkCore

extension Command {
    static var timeEstimates: [Command] {
        let timing = [
            Field("minutes", "Work minutes excluding breaks.", .integer, required: true, bounds: 1...480),
            Field("endedAt", "Past ISO 8601 timestamp with seconds and zone, e.g. 2026-10-05T12:25:00+09:00.", required: true)
        ]
        return [
            Command("review estimates", "Compare current estimates with recorded work for completed tasks, or list work entries by local end date.", .read, [
                .day, Field("days", "Calendar days through day. Default 7.", .integer, bounds: 1...366),
                Field("view", "Page of data. Defaults to compared.", options: ["compared", "missing", "entries", "projects"]),
                Field("project", "Current project UUID, unassigned, openFocus or missingTask. Omit for all groups.")
            ] + Field.paging),
            Command("focus log", "Add a finished manual work entry for a task. Leaves the live timer and estimate unchanged.", .write,
                    [Field("task", "Task UUID, including completed tasks.", required: true)] + timing),
            Command("focus correct", "Correct the end time and duration of a manual entry. Preserves task and note.", .write,
                    [.id, Field("ifVersion", "Version of the manual entry from focus history or review estimates.", required: true)] + timing)
        ]
    }
}

extension DaymarkAPI {
    func timeEstimates(_ name: String, _ p: Parameters) throws -> Object {
        if name == "review estimates" { return try estimates(p) }
        let service = TimeEstimateLog(database: db)
        let end = try TimeEstimateLog.parseEnd(p.string("endedAt"))
        let minutes = p.integer("minutes")
        let change: TimeEstimateLog.Change
        if name == "focus log" {
            change = try service.add(taskID: p.id("task"), minutes: minutes, endedAt: end)
        } else {
            let row = try fetch(FocusSession.self, p.id())
            try p.checkVersion(row)
            change = try service.correct(row, minutes: minutes, endedAt: end)
        }
        return try sessionData(change.session, Date())
    }

    private func estimates(_ p: Parameters) throws -> Object {
        let selection: ReviewGroup?
        switch p.string("project") {
        case "unassigned": selection = .unassigned
        case "openFocus": selection = .openFocus
        case "missingTask": selection = .missingTask
        default: selection = try p.optionalID("project").map(ReviewGroup.project)
        }
        let calendar = Calendar(identifier: .gregorian)
        let through = try p.day()
        guard through <= Date() else { throw DaymarkError("Choose today or an earlier date.") }
        let days = p.integer("days", 7)
        let tasks = try db.all(WorkItem.self)
        let report = try TimeEstimateReport(through: through, days: days, tasks: tasks, sessions: db.all(FocusSession.self),
                                            group: selection, calendar: calendar)
        func key(_ group: ReviewGroup) -> String {
            switch group {
            case .project(let id): return id.uuidString
            case .unassigned: return "unassigned"
            case .openFocus: return "openFocus"
            case .missingTask: return "missingTask"
            }
        }
        func summary(_ value: TimeEstimateTotals) -> Object {
            ["completed": value.completed, "compared": value.compared, "missing": value.missing,
             "pairedEstimateSeconds": value.estimatedSeconds, "pairedRecordedSeconds": value.recordedSeconds,
             "pairedBeforePeriodSeconds": value.earlierSeconds, "entryCount": value.entries,
             "periodSeconds": value.periodSeconds, "periodManualSeconds": value.manualSeconds, "periodTimerSeconds": value.timerSeconds]
        }
        let view = p.string("view", "compared")
        let iso = ISO8601DateFormatter()
        var result: Object
        switch view {
        case "projects":
            let names = try Dictionary(uniqueKeysWithValues: db.all(Project.self).map { ($0.id, $0.name) })
            let keys = report.groups.keys.filter { selection == nil || selection == $0 }.sorted { key($0) < key($1) }
            result = p.page(keys) { group in
                var row: Object = ["project": key(group)]
                if case .project(let id) = group { row["name"] = names[id] }
                row["totals"] = report.groups[group].map(summary)
                return row
            }
        case "entries":
            let byID = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
            result = try p.page(report.entries) { entry in
                let group = entry.taskID.map { id -> ReviewGroup in
                    guard let task = byID[id] else { return .missingTask }
                    return task.projectID.map(ReviewGroup.project) ?? .unassigned
                } ?? .openFocus
                var row: Object = ["id": entry.id.uuidString, "title": entry.title, "version": try Wire.digest(entry),
                                   "project": key(group), "isManual": entry.isManual, "seconds": entry.accumulated,
                                   "startedAt": iso.string(from: entry.startedAt)]
                row["endedAt"] = entry.endedAt.map(iso.string)
                row["taskID"] = entry.taskID?.uuidString
                return row
            }
        default:
            result = p.page(view == "missing" ? report.missing : report.compared) { item in
                var row: Object = ["taskID": item.id.uuidString, "title": item.task.title,
                                   "project": item.task.projectID?.uuidString ?? "unassigned",
                                   "estimateMinutes": item.task.duration, "sessions": item.sessions.count,
                                   "recordedSeconds": item.recordedSeconds, "beforePeriodSeconds": item.earlierSeconds]
                row["completedAt"] = item.task.completedAt.map(iso.string)
                row["differenceSeconds"] = item.differenceSeconds
                row["draftMinutes"] = item.draftMinutes
                return row
            }
        }
        result["view"] = view
        result["start"] = AgentUsageReport.dayKey(report.start, calendar: calendar)
        result["through"] = AgentUsageReport.dayKey(report.through, calendar: calendar)
        result["timeZone"] = calendar.timeZone.identifier
        result["totals"] = summary(report.totals)
        result["basis"] = "Compare current estimates only for tasks completed in the period with positive recorded time through its end. Period entries include all finished work in the period. Tracking may be partial."
        return result
    }
}
