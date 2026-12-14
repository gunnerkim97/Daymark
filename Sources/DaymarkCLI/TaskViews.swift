import DaymarkCore
import Foundation

extension Command {
    static var taskViews: [Command] {
        let criteria: [Field] = [
            Field("state", "Task status. Defaults to open.", options: TaskViewState.allCases.map(\.rawValue)),
            Field("planned", "Match the planned day.", options: TaskViewDate.allCases.map(\.rawValue)),
            Field("due", "Match the deadline.", options: TaskViewDate.allCases.map(\.rawValue)),
            Field("overdue", "Require a missed plan or deadline.", .boolean),
            Field("todayList", "Match the Tasks Today scope, including items due today.", .boolean),
            Field("project", "Project UUID, unassigned, or any."),
            Field("text", "Search title, notes, tags and steps."),
            Field("tags", "Tags to match or exclude.", .array),
            Field("tagMode", "Tag matching behavior.", options: TaskViewTagMode.allCases.map(\.rawValue)),
            Field("maxMinutes", "Longest estimate to include. Use 0 to clear.", .integer, bounds: 0...1440),
            Field("minPriority", "Minimum priority.", .integer, bounds: 0...3)
        ]
        let pinned = Field("pinned", "Show in the sidebar.", .boolean)
        return [
            Command("view list", "List saved task views and built-in starter views, with live counts.", .read, Field.paging),
            Command("view tasks", "Read matching tasks from a task view by UUID.", .read, [.id] + Field.paging),
            Command("view preview", "Preview a set of task filters without saving.", .read, criteria + Field.paging),
            Command("view add", "Create a named live view without modifying the tasks.", .write,
                    [Field("name", "Unique view name.", required: true), pinned] + criteria),
            Command("view update", "Update the supplied fields of a saved task view.", .write,
                    [.id, .version, Field("name", "New view name."), pinned] + criteria)
        ]
    }
}

extension DaymarkAPI {
    func view(_ name: String, _ p: Parameters) throws -> Object {
        let groups = try db.all(Project.self)
        let tasks = try db.all(WorkItem.self)
        let now = Date()
        func details(_ rule: TaskViewRule) throws -> Object {
            var object = try Wire.object(rule)
            object["version"] = try Wire.digest(rule)
            object["starter"] = rule.isStarter
            object["count"] = rule.count(tasks, projects: groups, now: now)
            object["issue"] = rule.issue(projects: groups)
            return object
        }
        if name == "view list" {
            let views = try db.all(TaskViewRule.self) + TaskViewRule.starters
            return try p.page(views, transform: details)
        }
        var rule = TaskViewRule()
        if p.has("id") {
            let id = try p.id()
            if let starter = TaskViewRule.starters.first(where: { $0.id == id }) { rule = starter }
            else { rule = try fetch(TaskViewRule.self, id) }
        }
        let original = rule
        try p.checkVersion(original)
        rule.name = p.string("name", rule.name)
        rule.pinned = p.flag("pinned", rule.pinned)
        rule.text = p.string("text", rule.text)
        rule.state = TaskViewState(rawValue: p.string("state")) ?? rule.state
        rule.due = TaskViewDate(rawValue: p.string("due")) ?? rule.due
        rule.planned = TaskViewDate(rawValue: p.string("planned")) ?? rule.planned
        rule.overdue = p.flag("overdue", rule.overdue)
        rule.todayList = p.flag("todayList", rule.todayList)
        if p.has("project") {
            let project = p.string("project")
            rule.unassigned = project == "unassigned"
            rule.projectID = rule.unassigned || project == "any" ? nil : try p.id("project")
        }
        if p.has("tags") { rule.tags = p.list("tags") }
        rule.tagMode = TaskViewTagMode(rawValue: p.string("tagMode")) ?? rule.tagMode
        if p.has("maxMinutes") {
            let duration = p.integer("maxMinutes")
            rule.maxMinutes = duration == 0 ? nil : duration
        }
        rule.minPriority = p.integer("minPriority", rule.minPriority)
        if let issue = rule.issue(projects: groups) { throw DaymarkError(issue) }
        if name == "view preview" || name == "view tasks" {
            let matches = rule.filter(tasks, projects: groups, now: now).sorted(by: WorkItem.plannedOrder)
            var result = try p.page(matches) { try taskData($0) }
            result["remainingMinutes"] = matches.reduce(0) { $0 + ($1.isDone ? 0 : $1.duration) }
            return result
        }
        let store = TaskViewStore(database: db)
        return try details(store.save(rule, replacing: name == "view update" ? original : nil))
    }
}
