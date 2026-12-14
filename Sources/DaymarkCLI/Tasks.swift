import DaymarkCore
import Foundation

extension Command {
    static var tasks: [Command] {
        let fields: [Field] = [
            Field("notes", "Task details."), Field("project", "Project UUID or none to remove."),
            Field("day", "YYYY-MM-DD, today, tomorrow or none to remove the day and time."),
            Field("time", "HH:mm or none to remove the time. A new time on an undated task defaults to today."),
            Field("duration", "Estimated minutes.", .integer, bounds: 1...1440),
            Field("deadline", "Inclusive YYYY-MM-DD deadline, today, tomorrow or none."),
            Field("stage", "Progress of an open task. Completion uses task complete.", options: TaskProgress.allCases.map(\.rawValue)),
            Field("priority", "0 is normal and 3 is highest.", .integer, bounds: 0...3),
            Field("tags", "Replace all tags.", .array),
            Field("prerequisites", "Replace prior task links with these task UUIDs. Pass an empty list to clear.", .array),
            Field("reminder", "Minutes before start. Use -1 to remove.", .integer, bounds: -1...10080)
        ] + repeatFields
        let project: [Field] = [
            Field("tint", "Project color.", options: ["blue", "orange", "green", "purple", "red", "teal"]),
            Field("details", "Project notes.")
        ]
        return [
            Command("task list", "Find tasks by status, assigned date, project, text or tag. Defaults to open tasks.", .read, [
                Field("status", "Task state.", options: ["open", "done", "all", "overdue", "inbox", "ready", "waiting", "repeating", "todo", "doing", "hold"]),
                .day, Field("project", "Project UUID."), Field("tag", "Exact tag."), .query
            ] + Field.paging),
            Command("task show", "Get one task with its notes, checklist, version and schedule warnings.", .read, [.id]),
            Command("task occurrences", "Preview a task’s future repeats, optionally trying new repeat options without saving.",
                    .read, [.id, Field("count", "Maximum future dates. Defaults to 5.", .integer, bounds: 1...52),
                            Field("completion", "Hypothetical completion date, defaults to today."),
                            Field("resume", "Instead preview skipping to the next date or first repeat on or after a local day. Use next, today or YYYY-MM-DD.")] + repeatFields),
            Command("task advance", "Move one open repeat to a reviewed future occurrence without completing it.", .write, [
                .id, Field("resume", "Same next or local date argument as in task occurrences.", required: true),
                Field("digest", "Digest from task occurrences with resume.", required: true)
            ]),
            Command("task add", "Create a task. Title text is literal. Supply scheduling fields separately.", .write,
                    [.title, Field("steps", "Checklist titles in order.", .array)] + fields),
            Command("task update", "Change only the supplied task fields. Use ifVersion to avoid stale edits.", .write,
                    [.id, .version, Field("title", "New title.")] + fields),
            Command("task complete", "Mark a task complete and schedule its next repeat if needed.", .write, [.id, .version]),
            Command("task reopen", "Reopen a completed task.", .write, [.id, .version]),
            Command("task step", "Append a checklist item or change a step by UUID.", .write, [
                .id, .version, Field("step", "Existing checklist step UUID. Omit to append."),
                Field("title", "Checklist title."), Field("done", "Checked state.", .boolean)
            ]),
            Command("project list", "List projects, including archived projects when requested.", .read,
                    [Field("archived", "Include archived projects.", .boolean)] + Field.paging),
            Command("project summary", "Inspect an active project's progress, next dates and scheduling risks.", .read, [.id] + Field.paging),
            Command("project milestone", "Add or edit a project's milestone. Complete it independently of any linked task.", .write, [
                .id, .version, Field("milestone", "Milestone UUID. Omit to add."),
                Field("title", "Milestone title. Required for a new milestone."),
                Field("day", "Target date, today, tomorrow or YYYY-MM-DD. Required for a new milestone."),
                Field("task", "A task UUID from the same project, or none to unlink."),
                Field("done", "Mark an existing milestone complete or reopen it.", .boolean)
            ]),
            Command("project add", "Create a project for grouping tasks.", .write,
                    [Field("name", "Project name.", required: true)] + project),
            Command("project update", "Rename, recolor or archive a project.", .write,
                    [.id, .version, Field("name", "New name."), Field("archived", "Archive this project.", .boolean)] + project)
        ]
    }

    static var planner: [Command] {
        let fields: [Field] = [
            .day, Field("days", "Number of calendar days. Default 1.", .integer, bounds: 1...31),
            Field("start", "Working day starts at HH:mm. Default 09:00."),
            Field("end", "Working day ends at HH:mm, including 24:00. Default 17:00."),
            Field("gap", "Break between blocks in minutes.", .integer, bounds: 0...1440),
            Field("skipWeekends", "Omit weekend slots.", .boolean),
            Field("includeBacklog", "Include undated tasks. Defaults to true.", .boolean),
            Field("excluded", "Task UUIDs to leave out.", .array)
        ]
        let selection: [Field] = fields.filter { $0.name != "days" } + [
            Field("project", "Limit choices to an active project UUID."),
            Field("maxMinutes", "Maximum task estimate in minutes.", .integer, bounds: 1...1440),
            Field("endingAt", "Select an opening by its end minute, as returned by plan fit.", .integer, bounds: 1...1440),
            Field("shortest", "Prefer shorter tasks.", .boolean)
        ]
        let alternatives: [Field] = [.id, .day, Field("days", "Calendar days. Default 7.", .integer, bounds: 1...31)]
            + Array(fields.dropFirst(2).prefix(4))
        return [
            Command("plan options", "Compare openings for one task. Excludes Apple Calendar.", .read, alternatives + Field.paging),
            Command("plan place", "Book a specific suggested start. Repeat plan options arguments and its opening digest. Excludes Apple Calendar.", .write,
                    alternatives + [Field("digest", "Digest of the suggested start to book.", required: true)]),
            Command("plan fit", "Suggest ready tasks for a free opening. Excludes Apple Calendar.", .read, selection),
            Command("plan reserve", "Book one reviewed plan fit suggestion. Repeat the same options and provide the task UUID and digest.", .write,
                    [.id, Field("digest", "Digest for the chosen fit.", required: true)] + selection),
            Command("plan day", "See a day’s time blocks, overlaps, deadlines and untimed tasks.", .read, [.day]),
            Command("plan forecast", "Project the time left after dated work and deadlines. Try a new duration without changing tasks. Apple Calendar is excluded.", .read,
                    [.day, Field("days", "Days in the horizon. Default 7.", .integer, bounds: 1...31)] +
                    Array(fields.dropFirst(2).prefix(4)) + [
                        Field("minutes", "Look for a continuous opening after projected work.", .integer, bounds: 1...1440),
                        Field("deadline", "Last day to try, inclusive. Requires minutes. Defaults to the last forecast day.")
                    ] + Field.paging),
            Command("plan capacity", "Read open slots before scheduling. Honors saved working hours. Excludes Apple Calendar.", .read, Array(fields.prefix(6))),
            Command("plan preview", "Fit untimed tasks into open slots. Returns a digest to confirm the exact proposal.", .read, fields),
            Command("plan apply", "Apply the previously reviewed proposal. Repeat preview arguments and its digest.", .write,
                    [Field("digest", "Digest returned by plan preview.", required: true)] + fields)
        ]
    }
}

extension DaymarkAPI {
    func taskData(_ task: WorkItem, full: Bool = false) throws -> Object {
        var result = try Wire.object(task)
        result["version"] = try Wire.digest(task)
        result["done"] = task.isDone
        result["stage"] = task.progressKey
        result["localDay"] = task.day.map { AgentUsageReport.dayKey($0, calendar: Calendar(identifier: .gregorian)) }
        result["localDeadline"] = task.deadline.map { AgentUsageReport.dayKey($0, calendar: Calendar(identifier: .gregorian)) }
        result["time"] = task.minute.map { String(format: "%02d:%02d", $0 / 60, $0 % 60) }
        if full {
            let planner = Planner()
            let all = try db.all(WorkItem.self)
            let links = TaskDependencies(all)
            result["waitingOn"] = links.waitingOn(task).map { $0.uuidString }
            result["missingPrerequisites"] = task.waitsFor.filter { links.items[$0] == nil }.map { $0.uuidString }
            result["unlocks"] = links.unlocks(task.id).filter { !$0.isDone }.map { $0.id.uuidString }
            result["blocked"] = links.blocked(task)
            var warnings = planner.warnings(for: task, tasks: all)
            if let warning = try planner.hoursWarning(for: task, workHours: WorkHours.active(in: db)) {
                warnings.append(warning)
            }
            if task.repetition != .never {
                do { result["repeatPreview"] = try repeatRows(task) }
                catch { warnings.append(error.localizedDescription) }
            }
            result["warnings"] = warnings
        } else {
            result["notes"] = nil
            result["steps"] = nil
            result["stepCount"] = task.steps.count
            result["completedSteps"] = task.steps.filter(\.isDone).count
        }
        return result
    }

    func task(_ name: String, _ p: Parameters) throws -> Object {
        switch name {
        case "task list":
            let day = p.has("day") ? try p.day() : nil
            let project = try p.optionalID("project")
            let status = p.string("status", "open")
            let tag = p.string("tag").lowercased()
            let query = p.string("query")
            let all = try db.all(WorkItem.self)
            let links = status == "waiting" || status == "ready" ? TaskDependencies(all) : nil
            let items = all.filter { item in
                if let day, !item.belongs(to: day) { return false }
                if let project, item.projectID != project { return false }
                if !tag.isEmpty && !item.tags.contains(where: { $0.lowercased() == tag }) { return false }
                if !query.isEmpty && !([item.title, item.notes] + item.tags + item.steps.map(\.title))
                    .contains(where: { $0.localizedCaseInsensitiveContains(query) }) { return false }
                if let stage = TaskProgress(rawValue: status) { return !item.isDone && item.progress == stage }
                switch status {
                case "repeating": return item.isOpenRepeat
                case "waiting": return links?.blocked(item) == true
                case "ready": return !item.isDone && links?.blocked(item) == false
                case "done": return item.isDone
                case "overdue": return item.isOverdue()
                case "inbox": return item.day == nil && !item.isDone
                case "all": return true
                default: return !item.isDone
                }
            }.sorted(by: WorkItem.plannedOrder)
            return try p.page(items) { try taskData($0) }
        case "task occurrences": return try occurrences(p)
        case "task advance": return try advance(p, apply: true)
        case "task show": return try taskData(fetch(WorkItem.self, p.id()), full: true)
        case "project list":
            let projects = try db.all(Project.self).filter { p.flag("archived") || !$0.archived }
            return try p.page(projects) { try projectData($0) }
        case "project summary": return try projectSummary(p)
        case "project milestone": return try changeMilestone(p)
        case "project update", "project add":
            return try db.transaction {
                var item = name == "project add" ? Project(name: "") : try fetch(Project.self, p.id())
                try p.checkVersion(item)
                item.name = p.string("name", item.name).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !item.name.isEmpty else { throw DaymarkError("Supply a project name.") }
                item.details = p.string("details", item.details)
                item.tint = p.string("tint", item.tint)
                item.archived = p.flag("archived", item.archived)
                try db.save(item)
                return try projectData(item)
            }
        default:
            return try db.transaction {
                var item = name == "task add" ? WorkItem(title: p.string("title")) : try fetch(WorkItem.self, p.id())
                try p.checkVersion(item)
                switch name {
                case "task complete", "task reopen":
                    item = try db.setCompleted(item.id, done: name == "task complete")
                case "task step":
                    if let id = try p.optionalID("step") {
                        guard let index = item.steps.firstIndex(where: { $0.id == id }) else {
                            throw DaymarkError("No matching checklist item.")
                        }
                        if p.has("title") { item.steps[index].title = try stepTitle(p.string("title")) }
                        item.steps[index].isDone = p.flag("done", item.steps[index].isDone)
                    } else {
                        var step = Step(title: try stepTitle(p.string("title")))
                        step.isDone = p.flag("done")
                        item.steps.append(step)
                    }
                    try db.storeTask(item)
                case "task add", "task update":
                    item.title = p.string("title", item.title).trimmingCharacters(in: .whitespacesAndNewlines)
                    item.notes = p.string("notes", item.notes)
                    item.duration = p.integer("duration", item.duration)
                    item.priority = p.integer("priority", item.priority)
                    if let value = TaskProgress(rawValue: p.string("stage")) {
                        guard !item.isDone else { throw DaymarkError("Reopen this task before changing its progress.") }
                        item.progress = value
                    }
                    if p.has("project") {
                        item.projectID = try p.optionalID("project", clearable: true)
                        if let id = item.projectID { _ = try fetch(Project.self, id) }
                    }
                    if p.has("day") {
                        if p.string("day") == "none" { item.day = nil; item.minute = nil }
                        else { item.day = try p.day() }
                    }
                    if p.has("time") {
                        if p.string("time") == "none" { item.minute = nil }
                        else {
                            if p.string("day") == "none" { throw DaymarkError("Choose a day for the start time.") }
                            if item.day == nil { item.day = Calendar.current.startOfDay(for: Date()) }
                            item.minute = try p.minute("time")
                        }
                    }
                    if let day = item.day, let minute = item.minute, Planner().date(on: day, minute: minute) == nil {
                        throw DaymarkError("The clock skips this start time. Choose a different time.")
                    }
                    if p.has("deadline") { item.deadline = p.string("deadline") == "none" ? nil : try p.day("deadline") }
                    if p.has("tags") { item.tags = LibraryDocuments.tags(p.list("tags").joined(separator: ",")) }
                    if p.has("prerequisites") { item.waitsFor = try p.ids("prerequisites") }
                    if p.has("steps") { item.steps = try p.list("steps").map { Step(title: try stepTitle($0)) } }
                    try p.applyRepeat(to: &item)
                    if p.has("reminder") { item.reminder = p.integer("reminder") == -1 ? nil : p.integer("reminder") }
                    try db.storeTask(item)
                default: throw DaymarkError("Unknown task action.")
                }
                return try taskData(item, full: true)
            }
        }
    }

    private func stepTitle(_ text: String) throws -> String {
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw DaymarkError("Give the checklist item a title.") }
        return title
    }

    func projectData(_ item: Project) throws -> Object {
        var result = try Wire.object(item)
        result["version"] = try Wire.digest(item)
        return result
    }

    func plan(_ name: String, _ p: Parameters) throws -> Object {
        let date = try p.day()
        let planner = Planner()
        let tasks = try db.all(WorkItem.self)
        if name == "plan day" {
            let day = planner.day(date, tasks: tasks)
            let blocks = try day.blocks.map { block -> Object in
                ["task": try taskData(block.item), "start": block.start, "end": block.end,
                 "continuesFromYesterday": block.continuesFromYesterday, "continuesTomorrow": block.continuesTomorrow,
                 "isLate": block.isLate, "hasConflict": block.hasConflict]
            }
            return [
                "localDay": AgentUsageReport.dayKey(day.date, calendar: Calendar(identifier: .gregorian)),
                "timeZone": TimeZone.current.identifier, "blocks": blocks,
                "bookedMinutes": day.bookedMinutes, "conflictMinutes": day.conflictMinutes,
                "flexible": try day.flexible.map { try taskData($0) }, "due": try day.due.map { try taskData($0) }
            ]
        }
        let hours = try WorkHours.active(in: db)
        if hours != nil && (p.has("start") || p.has("end")) {
            throw DaymarkError("A saved work week is active. Omit start and end, or turn it off in Planner.")
        }
        let alternative = name == "plan options" || name == "plan place"
        let request = try PlannerRequest(day: date, days: p.integer("days", alternative || name == "plan forecast" ? 7 : 1),
            start: p.minute("start", fallback: "09:00"), end: p.minute("end", fallback: "17:00", midnight: true),
            gap: p.integer("gap"), skipWeekends: p.flag("skipWeekends"), includeBacklog: p.flag("includeBacklog", true),
            excluded: Set(p.ids("excluded")).union(db.all(ReturnWindow.self).flatMap(\.taskIDs)), workHours: hours)
        guard request.valid else { throw DaymarkError("Use working hours with a start earlier than the end.") }
        if alternative { return try timeOptions(name, p, request: request, tasks: tasks) }
        if name == "plan forecast" { return try forecast(p, request: request, tasks: tasks) }
        if name == "plan fit" || name == "plan reserve" {
            return try fit(name, p, request: request, tasks: tasks)
        }
        let windows = planner.capacities(tasks: tasks, request: request).map { span -> Object in
            let slots = span.slots.map { ["start": $0.lowerBound, "end": $0.upperBound] }
            return [
                "localDay": AgentUsageReport.dayKey(span.date, calendar: Calendar(identifier: .gregorian)),
                "off": span.off, "ended": span.ended, "workingMinutes": span.totalMinutes,
                "breakMinutes": span.breakMinutes, "remainingMinutes": span.remainingMinutes,
                "busyMinutes": span.busyMinutes, "openMinutes": span.openMinutes,
                "longestOpening": span.longestOpening, "slots": slots
            ]
        }
        if name == "plan capacity" {
            return ["days": windows, "timeZone": TimeZone.current.identifier,
                    "usesSavedHours": hours != nil, "includesAppleCalendar": false]
        }
        let preview = planner.preview(tasks: tasks, request: request)
        let digest = try Wire.digest(preview.changes)
        if name == "plan apply" {
            guard p.string("digest") == digest else {
                throw DaymarkError("The proposal has changed. Preview the schedule again before applying it.")
            }
            try planner.applyReviewed(preview.changes, request: request, to: db)
        }
        return [
            "capacityBefore": windows, "usesSavedHours": hours != nil, "includesAppleCalendar": false,
            "applied": name == "plan apply", "digest": digest, "timeZone": TimeZone.current.identifier,
            "changes": try preview.changes.map { try taskData($0.after) },
            "deferred": preview.deferred.map { ["id": $0.id.uuidString, "title": $0.item.title, "reason": $0.reason] }
        ]
    }
}
