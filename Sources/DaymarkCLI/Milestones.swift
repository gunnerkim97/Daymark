import DaymarkCore
import Foundation

extension DaymarkAPI {
    func projectSummary(_ p: Parameters) throws -> Object {
        let project = try fetch(Project.self, p.id())
        let index = try RoadmapIndex(projects: [project], tasks: db.all(WorkItem.self),
                                     sessions: db.all(FocusSession.self))
        guard let report = index.projects.first else {
            throw DaymarkError("This project is archived. Reopen it for a schedule summary.")
        }
        func entry(_ item: RoadmapEntry) -> Object {
            var json: Object = ["title": item.title]
            if let date = item.date {
                json["day"] = AgentUsageReport.dayKey(date, calendar: Calendar(identifier: .gregorian))
            }
            switch item {
            case .milestone(let point):
                json["type"] = "milestone"
                json["id"] = point.id.uuidString
                json["task"] = point.taskID?.uuidString
                json["issue"] = report.issue(for: point)?.rawValue
            case .task(let task), .deadline(let task):
                if case .task = item { json["type"] = "task" }
                else { json["type"] = "deadline" }
                json["id"] = task.id.uuidString
                json["issue"] = report.issue(for: task)?.rawValue
            }
            return json
        }
        return [
            "id": project.id.uuidString, "name": project.name, "version": try Wire.digest(project),
            "total": report.tasks.count, "scheduled": report.scheduled.count,
            "completed": report.completed.count, "overdue": report.overdue.count,
            "unscheduled": report.unscheduled.count, "unscheduledMinutes": report.unscheduledMinutes,
            "remainingMinutes": report.remainingMinutes, "focusMinutes": report.focusMinutes,
            "keyDates": p.page(report.keyDates, transform: entry), "attention": p.page(report.attention, transform: entry)
        ]
    }

    func changeMilestone(_ p: Parameters) throws -> Object {
        try db.transaction {
            var project = try fetch(Project.self, p.id())
            try p.checkVersion(project)
            let service = RoadmapService(database: db)
            let original: RoadmapMilestone?
            var point: RoadmapMilestone
            if let id = try p.optionalID("milestone") {
                guard let record = project.milestones?.first(where: { $0.id == id }) else {
                    throw DaymarkError("Choose a milestone in this project.")
                }
                original = record
                point = record
            } else {
                guard p.has("title"), p.has("day"), !p.has("done") else {
                    throw DaymarkError("Supply a title and date for a new milestone. Complete it in a separate update.")
                }
                original = nil
                point = try RoadmapMilestone(title: p.string("title"), day: p.day())
            }
            if p.has("day") || p.has("title") || p.has("task") {
                if p.has("day") { point.day = try p.day() }
                if p.has("title") { point.title = p.string("title") }
                if p.has("task") { point.taskID = try p.optionalID("task", clearable: true) }
                project = try service.save(point, in: project, replacing: original)
            }
            if p.has("done"), let latest = project.milestones?.first(where: { $0.id == point.id }) {
                project = try service.setCompleted(latest, in: project, done: p.flag("done"))
            }
            return try projectData(project)
        }
    }
}
