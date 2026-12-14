import Foundation
import DaymarkCore

enum TaskScope: String, CaseIterable, Identifiable {
    case all = "Open", inbox = "Inbox", today = "Today", upcoming = "Upcoming", overdue = "Overdue", done = "Done"
    var id: String { rawValue }

    /// The built-in list, Today widget and a saved copy use the same civil days.
    var rule: TaskViewRule {
        var rule = TaskViewRule()
        switch self {
        case .all: break
        case .inbox: rule.planned = .unset
        case .today: rule.todayList = true; rule.state = .all
        case .upcoming: rule.planned = .future
        case .overdue: rule.overdue = true
        case .done: rule.state = .done
        }
        return rule
    }
}

/// Keep a single result. Typing in the add field, selecting rows, resizing
/// or advancing one minute shouldn't run a full sort of the workspace.
@MainActor
final class TaskListCache {
    struct Result {
        let items: [WorkItem]
        let remaining: Int
    }

    private struct Key: Equatable {
        let tasks, projects: UUID?
        let calendar: Calendar
        let locale: Locale
        let day: Date
        let project: UUID?
        let view: TaskViewRule?
        let scope: TaskScope?
        let tag: String?
        let search, sort: String
    }

    private var result: (key: Key, value: Result)?
    private var tagList: (version: UUID, tags: [String])?

    func tags(in model: Workspace) -> [String] {
        guard let version = model.stamp(WorkItem.self) else { return [] }
        if let tagList, tagList.version == version { return tagList.tags }
        let tags = Set(model.tasks.flatMap(\.tags)).sorted()
        tagList = (version, tags)
        return tags
    }

    /// A nil scope is the board. It keeps the saved view and temporary
    /// filters, then groups and orders the matching tasks in its own lanes.
    func read(in model: Workspace, scope: TaskScope?, project: UUID? = nil, view: TaskViewRule? = nil,
              tag: String? = nil, search: String = "", sort: String = "Plan") -> Result {
        let calendar = Calendar.current
        let key = Key(tasks: model.stamp(WorkItem.self), projects: model.stamp(Project.self),
                      calendar: calendar, locale: .current, day: calendar.startOfDay(for: model.now),
                      project: project, view: view, scope: scope, tag: tag, search: search, sort: sort)
        if let result, result.key == key { return result.value }
        let rule = view ?? scope?.rule
        var items = rule?.filter(model.tasks, projects: model.projects, now: model.now, calendar: calendar) ?? model.tasks
        if project != nil || tag != nil || !search.isEmpty {
            items = items.filter { task in
                (project == nil || task.projectID == project)
                    && (tag.map { task.tags.contains($0) } ?? true)
                    && (search.isEmpty || ([task.title, task.notes] + task.tags + task.steps.map(\.title))
                        .joined(separator: " ").localizedCaseInsensitiveContains(search))
            }
        }
        // Capture the control values once. A sort can do tens of thousands
        // of comparisons, none of which need to reach back into SwiftUI.
        if scope != nil {
            let completed = rule?.state == .done
            items.sort { a, b in
                if completed { return (a.completedAt ?? .distantPast) > (b.completedAt ?? .distantPast) }
                if sort == "Priority", a.priority != b.priority { return a.priority > b.priority }
                if sort == "Deadline", a.deadline != b.deadline { return a.deadline ?? .distantFuture < b.deadline ?? .distantFuture }
                if sort == "Newest" { return a.createdAt > b.createdAt }
                return WorkItem.plannedOrder(a, b)
            }
        }
        let value = Result(items: items, remaining: items.reduce(0) { $0 + ($1.isDone ? 0 : $1.duration) })
        result = (key, value)
        return value
    }
}
