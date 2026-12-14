import Foundation
import DaymarkCore

extension Command {
    static var handoff: [Command] {
        let task = Field("task", "Task UUID.", required: true)
        let version = Field("ifVersion", "Version from handoff show for this task.", required: true)
        return [
            Command("handoff list", "Read saved task bookmarks, newest first.", .read, [
                Field("project", "Project UUID."),
                Field("status", "Filter tasks. Default all.", options: ["all", "open", "done", "missing"])
            ] + Field.paging),
            Command("handoff show", "Read one next action, step, changes and link titles. Excludes note bodies and agent replies.", .read, [task]),
            Command("handoff save", "Bookmark an open task without changing it. Keep omitted links or send empty arrays to clear.", .write, [
                task, version, Field("next", "Personal next action, 1 to 360 characters.", required: true),
                Field("step", "Open checklist step UUID or none."),
                Field("notes", "Note UUIDs. Up to four links overall.", .array),
                Field("questions", "Question UUIDs.", .array), Field("runs", "Local agent run UUIDs.", .array)
            ]),
            Command("handoff clear", "Remove a bookmark. Leaves the task and linked records untouched.", .write, [task, version])
        ]
    }
}

extension DaymarkAPI {
    private struct HandoffVersion: Encodable {
        let task: WorkItem?
        let bookmark: TaskHandoff?
    }

    func handoff(_ command: String, _ input: Parameters) throws -> Object {
        let service = HandoffService(database: db)
        func status(_ item: WorkItem?) -> String {
            guard let item else { return "missing" }
            return item.isDone ? "done" : "open"
        }
        func summary(_ bookmark: TaskHandoff, task: WorkItem?) -> Object {
            var data: Object = ["task": bookmark.taskID.uuidString, "status": status(task),
                                "savedAt": ISO8601DateFormatter().string(from: bookmark.savedAt),
                                "next": bookmark.nextAction, "linkCount": bookmark.links.count]
            if let task {
                data["title"] = String(task.title.prefix(320))
                data["changes"] = bookmark.changes(in: task).map(\.rawValue)
                data["stage"] = task.progressKey
                if let project = task.projectID { data["project"] = project.uuidString }
            }
            return data
        }
        if command == "handoff list" {
            let project = try input.optionalID("project")
            let marks = try db.all(TaskHandoff.self).sorted { $0.savedAt > $1.savedAt }
            guard !marks.isEmpty else { return ["items": [Object](), "total": 0] }
            let wanted = input.string("status", "all")
            let filter = Set(marks.map(\.taskID))
            let rows = try db.all(WorkItem.self).filter { filter.contains($0.id) }
            let byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let matching = marks.filter { mark in
                let row = byID[mark.taskID]
                if let project, row?.projectID != project { return false }
                return wanted == "all" || status(row) == wanted
            }
            return input.page(matching) { summary($0, task: byID[$0.taskID]) }
        }
        let id = try input.id("task")
        return try db.transaction {
            let item = try db.get(WorkItem.self, id: id)
            let old = try service.bookmark(for: id)
            guard item != nil || old != nil else { throw DaymarkError("No task or bookmark with this ID.") }
            let state = HandoffVersion(task: item, bookmark: old)
            var current = old
            if command == "handoff clear" {
                try input.checkVersion(state)
                guard let old else { throw DaymarkError("This task has no bookmark.") }
                try service.clear(old)
                return ["task": id.uuidString, "cleared": true]
            }
            if command == "handoff save" {
                try input.checkVersion(state)
                guard let item else { throw DaymarkError("Restore the original task before editing its bookmark.") }
                let step = input.has("step") ? try input.optionalID("step", clearable: true) : old?.stepID
                var targets = old?.links.map(\.target) ?? []
                let fields: [(String, TaskHandoff.Target.Kind)] = [("notes", .note), ("questions", .question), ("runs", .run)]
                for (key, kind) in fields where input.has(key) {
                    targets.removeAll { $0.kind == kind }
                    targets.append(contentsOf: try input.ids(key).map { .init(kind, $0) })
                }
                let change = try service.save(task: item, replacing: old, next: input.string("next"),
                                              step: step, targets: targets)
                current = change.after
            }
            var output: Object = ["task": id.uuidString, "status": status(item)]
            if let mark = current {
                output = summary(mark, task: item)
                output["links"] = try mark.links.map { link -> Object in
                    var result: Object = ["kind": link.target.kind.rawValue, "id": link.id.uuidString]
                    guard let source = try service.resolve(link.target, comparedTo: link) else {
                        result["missing"] = true
                        return result
                    }
                    result["title"] = String(source.title.prefix(320))
                    result["changed"] = source.changed
                    result["status"] = source.status?.rawValue
                    result["worker"] = source.worker.map { String($0.prefix(120)) }
                    return result
                }
                if let stepID = mark.stepID {
                    output["step"] = stepID.uuidString
                    if let step = item?.steps.first(where: { $0.id == stepID }) {
                        output["stepTitle"] = String(step.title.prefix(320))
                        output["stepDone"] = step.isDone
                    }
                }
            } else if let item {
                output["title"] = String(item.title.prefix(320))
            }
            output["bookmarked"] = current != nil
            output["version"] = try Wire.digest(HandoffVersion(task: item, bookmark: current))
            return output
        }
    }
}
