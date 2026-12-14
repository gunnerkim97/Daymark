import Foundation
import DaymarkCore

extension DaymarkAPI {
    private struct TimeProposal: Encodable {
        let version: String
        let day: String
        let minute: Int
        let zone: String
    }

    func timeOptions(_ name: String, _ p: Parameters, request: PlannerRequest, tasks: [WorkItem]) throws -> Object {
        let id = try p.id()
        guard let item = tasks.first(where: { $0.id == id }) else { throw DaymarkError("Task not found.") }
        let calendar = Calendar(identifier: .gregorian)
        let report = try TimeOptions(task: item, tasks: tasks, request: request)
        let version = try Wire.digest(item)
        typealias Row = (day: Date, opening: TimeOptions.Opening)
        let rows: [Row] = report.days.flatMap { day in day.openings.map { (day.id, $0) } }
        func key(_ day: Date) -> String { AgentUsageReport.dayKey(day, calendar: calendar) }
        func signature(_ row: Row) throws -> String {
            // An earlier start becoming free doesn't invalidate a later choice.
            try Wire.digest(TimeProposal(version: version, day: key(row.day), minute: row.opening.suggested,
                                         zone: calendar.timeZone.identifier))
        }
        if name == "plan place" {
            let stamp = p.string("digest")
            guard let chosen = try rows.first(where: { try signature($0) == stamp }) else {
                throw DaymarkError("That start changed. Compare the latest options first.")
            }
            let change = PlannerChange(item, day: chosen.day, minute: chosen.opening.suggested)
            try db.transaction {
                guard try WorkHours.active(in: db) == request.workHours,
                      let latest = try db.get(WorkItem.self, id: id), try Wire.digest(latest) == version else {
                    throw DaymarkError("Task or hours changed. Review the available times again.")
                }
                try Planner().checkOpening(change, tasks: db.all(WorkItem.self), request: request)
                try db.storeTask(change.after)
            }
            return ["id": id.uuidString, "day": key(chosen.day), "minute": chosen.opening.suggested,
                    "duration": item.duration, "placed": true, "includesAppleCalendar": false]
        }
        let summary = report.days.map { day -> Object in
            ["day": key(day.id), "count": day.openings.count, "longest": day.longest, "status": day.status.rawValue]
        }
        let options = try p.page(rows) { row -> Object in
            let value = row.opening
            return ["day": key(row.day), "from": value.interval.lowerBound, "through": value.interval.upperBound,
                    "latestStart": value.starts.upperBound, "suggested": value.suggested,
                    "finish": value.suggested + item.duration, "digest": try signature(row)]
        }
        var output: Object = ["id": id.uuidString, "duration": item.duration, "days": summary, "openings": options,
                              "timeZone": calendar.timeZone.identifier, "includesAppleCalendar": false,
                              "usesSavedHours": request.workHours != nil]
        output["problem"] = report.problem
        return output
    }
}
