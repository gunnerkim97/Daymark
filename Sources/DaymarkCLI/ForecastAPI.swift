import Foundation
import DaymarkCore

extension DaymarkAPI {
    func forecast(_ p: Parameters, request: PlannerRequest, tasks: [WorkItem]) throws -> Object {
        guard p.has("minutes") || !p.has("deadline") else {
            throw DaymarkError("Include a duration when trying a deadline.")
        }
        let report = try WorkloadForecast(tasks: tasks, request: request)
        let civil = Calendar(identifier: .gregorian)
        func dayKey(_ day: Date) -> String { AgentUsageReport.dayKey(day, calendar: civil) }
        let rows: [Object] = report.days.map { row in
            [
                "day": dayKey(row.id), "dayOff": row.initial.off, "remainingMinutes": row.initial.remainingMinutes,
                "reservedMinutes": row.committed, "projectedMinutes": row.suggested,
                "openMinutes": row.available, "longestMinutes": row.longest,
                "proposedCount": row.proposals.count, "deadlineCount": row.schedule.due.count,
                "overlapMinutes": row.schedule.conflictMinutes
            ]
        }
        let problems = p.page(report.concerns) { concern -> Object in
            var data: Object = ["id": concern.id.uuidString, "title": String(concern.task.title.prefix(240)),
                                "kind": concern.kind.rawValue, "reason": String(concern.reason.prefix(512))]
            data["deadline"] = concern.task.deadline.map(dayKey)
            data["plannedDay"] = concern.task.day.map(dayKey)
            return data
        }
        var output: Object = [
            "timeZone": civil.timeZone.identifier, "includesAppleCalendar": false, "usesSavedHours": request.workHours != nil,
            "days": rows, "concerns": problems, "excludedInboxCount": report.unscheduledCount,
            "reservedMinutes": report.committedMinutes, "projectedMinutes": report.suggestedMinutes,
            "projectedTasks": report.proposalCount, "openMinutes": report.openMinutes
        ]
        if p.has("minutes"), let last = report.days.last {
            let through = p.has("deadline") ? try p.day("deadline") : last.id
            let trial = try report.trial(minutes: p.integer("minutes"), through: through)
            func slot(_ opening: WorkloadForecast.Opening) -> Object {
                ["day": dayKey(opening.day), "minute": opening.minute]
            }
            var result: Object = ["minutes": trial.minutes, "deadline": dayKey(trial.deadline),
                                  "fits": trial.first != nil, "longestMinutes": trial.longest, "openMinutes": trial.total]
            result["opening"] = trial.first.map(slot)
            result["nextAfterDeadline"] = trial.later.map(slot)
            output["trial"] = result
        }
        return output
    }
}
