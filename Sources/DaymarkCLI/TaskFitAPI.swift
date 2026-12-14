import Foundation
import DaymarkCore

extension DaymarkAPI {
    private struct Selection: Encodable {
        let change: PlannerChange
        let opening: TaskFit.Opening
    }

    func fit(_ name: String, _ p: Parameters, request: PlannerRequest, tasks: [WorkItem]) throws -> Object {
        let options = try TaskFit.Options(request: request, maximum: p.has("maxMinutes") ? p.integer("maxMinutes") : nil,
                                          projectID: p.optionalID("project"), endingAt: p.has("endingAt") ? p.integer("endingAt") : nil,
                                          shortestFirst: p.flag("shortest"))
        let result = try TaskFit.preview(tasks: tasks, projects: db.all(Project.self), options: options)
        func signature(_ suggestion: TaskFit) throws -> String {
            try Wire.digest(Selection(change: suggestion.change, opening: suggestion.opening))
        }
        if name == "plan reserve" {
            let id = try p.id()
            guard let fit = result.suggestions.first(where: { $0.id == id }), try signature(fit) == p.string("digest") else {
                throw DaymarkError("The proposal changed. Review the next opening before reserving it.")
            }
            try fit.reserve(options: options, in: db)
            return ["reserved": true, "task": try taskData(fit.change.after), "includesAppleCalendar": false]
        }
        let choices = try result.suggestions.map { suggestion -> Object in
            let task = try taskData(suggestion.task)
            return ["task": task, "digest": try signature(suggestion),
                    "startsAt": suggestion.opening.start,
                    "endsAt": suggestion.opening.start + suggestion.task.duration,
                    "spareMinutes": suggestion.spareMinutes, "reason": suggestion.reason.rawValue,
                    "unlocks": suggestion.unlocks]
        }
        var object: Object = [
            "localDay": AgentUsageReport.dayKey(result.day, calendar: Calendar(identifier: .gregorian)),
            "openings": try result.openings.map { try Wire.object($0) },
            "total": result.total, "suggestions": choices, "waiting": result.waiting,
            "tooLong": result.tooLong, "missedDeadlines": result.missedDeadlines,
            "off": result.off, "ended": result.ended, "includesAppleCalendar": false
        ]
        if let selected = result.selected { object["selected"] = try Wire.object(selected) }
        return object
    }
}
