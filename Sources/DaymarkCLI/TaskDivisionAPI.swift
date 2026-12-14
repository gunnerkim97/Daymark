import Foundation
import DaymarkCore

extension Command {
    static var division: [Command] {
        let fields: [Field] = [
            .id, Field("parts", "Number of parts. Defaults to two or the number of open steps.", .integer, bounds: 2...TaskDivision.limit),
            Field("steps", "Assign one unfinished checklist step to each part.", .boolean),
            Field("names", "Optional title per part, in order.", .array),
            Field("schedule", "Find new times for every part. By default preserve the original schedule.", .boolean),
            .day, Field("days", "Days to search. Default 7.", .integer, bounds: 1...31),
            Field("gap", "Minimum minutes between blocks. Default 0.", .integer, bounds: 0...1440),
            Field("skipWeekends", "Omit weekends.", .boolean)
        ]
        return [
            Command("split preview", "Divide an open task into ordered parts. Preserves total minutes and the original task ID on the last part.", .read, fields),
            Command("split apply", "Apply the reviewed parts and links atomically. Repeat the preview options and digest.", .write,
                    fields + [Field("digest", "Reviewed digest from split preview.", required: true)])
        ]
    }
}

extension DaymarkAPI {
    private struct SplitReview: Encodable {
        let original: WorkItem
        let parts: [WorkItem]
    }

    func divide(_ name: String, _ p: Parameters) throws -> Object {
        let item = try fetch(WorkItem.self, p.id())
        let byStep = p.flag("steps")
        let count = p.integer("parts", byStep ? item.steps.filter { !$0.isDone }.count : 2)
        var schedule: PlannerRequest?
        if p.flag("schedule") {
            let start = p.has("day") ? try p.day() : max(item.day ?? Date(), Date())
            schedule = try PlannerRequest(day: start, days: p.integer("days", 7), gap: p.integer("gap"),
                                          skipWeekends: p.flag("skipWeekends"), workHours: WorkHours.active(in: db))
        } else if ["day","days","gap","skipWeekends"].contains(where: p.has) {
            throw DaymarkError("Set schedule to true to find new times for these parts.")
        }
        let request = TaskDivisionRequest(count: count, byStep: byStep, names: p.list("names"), plan: schedule)
        let preview = try TaskDivision.preview(item, request: request, tasks: db.all(WorkItem.self))
        let digest = try Wire.digest(SplitReview(original: item, parts: preview.parts))
        var result: Object = [
            "original": item.id.uuidString, "totalMinutes": item.duration,
            "parts": try preview.parts.map { try taskData($0) },
            "ready": preview.ready, "includesAppleCalendar": false,
            "deferred": preview.deferred.map { ["id": $0.id.uuidString, "reason": $0.reason] }
        ]
        if name == "split apply" {
            guard preview.ready, p.string("digest") == digest else {
                throw DaymarkError("The parts or schedule changed. Review the task split again.")
            }
            try preview.apply(in: db)
            result["applied"] = true
        } else if preview.ready { result["digest"] = digest }
        return result
    }
}
