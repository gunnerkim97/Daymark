import Foundation

/// Keep the identifier fixed for the lifetime of one sheet. A second tap, even
/// after a failed refresh, cannot insert another task or create another project.
struct PocketQuickDraft {
    let task: WorkItem
    let parsed: Bool
    let problem: String?
    let projectName: String?
    let createProject: Bool
    let anchor: Date
    let zone: TimeZone
    private let typedProject: String?

    init(_ line: String, id: UUID, now: Date, projects: [Project], literal: Bool = false,
         today: Bool = false, projectID: UUID? = nil, calendar: Calendar = .current) {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let tooLong = text.utf8.count > 32_768
        let multiple = text.contains(where: \.isNewline)
        let keep = literal || tooLong || multiple
        var capture = TaskCapture(keep ? "" : text, now: now, calendar: calendar)
        if keep { capture.task.title = text }
        capture.task.id = id
        capture.task.createdAt = now
        let day = calendar.startOfDay(for: now)
        if today && capture.task.day == nil && capture.task.deadline == nil { capture.task.day = day }
        capture.assignProject(from: projects, fallback: projectID)
        let selected = capture.task.projectID.flatMap { id in projects.first { $0.id == id } }
        let candidate = capture.projectName
        let creating = candidate != nil && capture.task.projectID == nil && capture.issue == nil
        let issue: String?
        if text.isEmpty { issue = "Enter a task." }
        else if tooLong { issue = "Shorten this line before adding a task." }
        else if multiple { issue = "Enter one task per line. Add each task separately." }
        else if candidate != nil && capture.issue != nil {
            issue = "Several projects match this name. Remove the project shortcut and choose one in the task editor."
        } else if let problem = capture.problem(calendar: calendar) { issue = problem }
        else if capture.task.projectID != nil && selected?.archived != false {
            issue = "This project is unavailable. Clear the filter or choose another project."
        } else if creating, let candidate, Self.hasArchivedMatch(candidate, projects) {
            issue = "A project with this name is archived. Restore it or enter another name."
        } else { issue = nil }

        task = capture.task
        parsed = capture.parsed
        problem = issue
        projectName = selected?.name ?? candidate
        createProject = creating && issue == nil
        typedProject = candidate
        anchor = day
        zone = calendar.timeZone
    }

    private static func hasArchivedMatch(_ name: String, _ projects: [Project]) -> Bool {
        let key = captureComparisonKey(name)
        return projects.contains { $0.archived && captureComparisonKey($0.name) == key }
    }

    /// Check the destination again in the same transaction that inserts the
    /// records. A project arriving over sync cannot silently claim this task.
    fileprivate func commit(in database: Database, approvedProject: String?, now: Date) throws -> WorkItem {
        if let problem { throw DaymarkError(problem) }
        guard zone == Calendar.current.timeZone, anchor == Calendar.current.startOfDay(for: now) else {
            throw DaymarkError("The local date or time zone changed. Check the preview again.")
        }
        return try database.transaction {
            guard try database.get(WorkItem.self, id: task.id) == nil else {
                throw DaymarkError("This task was already added.")
            }
            var item = task
            item.createdAt = now
            let changed = DaymarkError("The matching projects changed. Review the destination again.")
            if let typedProject {
                let projects = try database.all(Project.self)
                var checked = TaskCapture("")
                checked.projectName = typedProject
                checked.assignProject(from: projects, fallback: nil)
                guard checked.issue == nil, checked.task.projectID == task.projectID else { throw changed }
                if createProject {
                    guard approvedProject == typedProject else { throw DaymarkError("Confirm the new project first.") }
                    guard !Self.hasArchivedMatch(typedProject, projects) else { throw changed }
                    let fresh = Project(name: typedProject)
                    try database.save(fresh)
                    item.projectID = fresh.id
                }
            }
            if let id = task.projectID {
                guard let project = try database.get(Project.self, id: id),
                      !project.archived, project.name == projectName else { throw changed }
            }
            try database.storeTask(item)
            return item
        }
    }
}

extension PocketStore {
    func saveQuickTask(_ draft: PocketQuickDraft, approvedProject: String? = nil, now: Date = Date()) throws -> WorkItem {
        let saved = try draft.commit(in: database, approvedProject: approvedProject, now: now)
        // The transaction has committed. A refresh failure must never suggest
        // that the user should save a second time.
        attempt { try refresh() }
        return saved
    }
}
