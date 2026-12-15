import Foundation

/// One comparison rule for single tasks, pasted lists and duplicates.
func captureComparisonKey(_ value: String) -> String {
    value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
}

extension TaskCapture {
    public mutating func assignProject(from projects: [Project], fallback: UUID?) {
        guard let projectName else { task.projectID = fallback; return }
        let key = captureComparisonKey(projectName)
        let active = projects.filter { !$0.archived && captureComparisonKey($0.name) == key }
        task.projectID = active.count == 1 ? active.first?.id : nil
        issue = active.count > 1 ? "Several projects have this name. Remove the shortcut and choose a project in Details." : nil
    }

    public func problem(calendar: Calendar = .current) -> String? {
        if let issue { return issue }
        if task.title.count > 8_192 || (projectName?.count ?? 0) > 8_192 {
            return "Keep task and project titles within 8,192 characters."
        }
        if task.title.contains("\0") || projectName?.contains("\0") == true || task.tags.contains(where: { $0.contains("\0") }) {
            return "Remove the null character from the pasted text."
        }
        if let day = task.day, let minute = task.minute, Planner(calendar: calendar).date(on: day, minute: minute) == nil {
            return "The clock skips this time. Choose a different start."
        }
        if task.tags.count > 1_000 || task.tags.contains(where: { $0.utf8.count > 4_096 }) {
            return "Shorten or remove some tags."
        }
        return nil
    }

#if !os(iOS)
    /// A project can appear, disappear or be renamed while the preview is
    /// visible. Never switch the destination or overwrite an existing task.
    public func save(in database: Database) throws -> Triage.Creation {
        if let problem = problem() { throw DaymarkError(problem) }
        return try database.transaction {
            var item = task
            guard try database.get(WorkItem.self, id: item.id) == nil else { throw DaymarkError("This task was already added.") }
            var newProject: Project?
            if let projectName {
                var refreshed = self
                refreshed.assignProject(from: try database.all(Project.self), fallback: nil)
                guard refreshed.issue == nil, refreshed.task.projectID == item.projectID else {
                    throw DaymarkError("The matching projects changed. Review the task again.")
                }
                if item.projectID == nil {
                    let project = Project(name: projectName)
                    newProject = project
                    item.projectID = project.id
                    try database.save(project)
                }
            } else if let id = item.projectID {
                try Triage(database: database).requireProject(id)
            }
            try database.storeTask(item)
            return Triage.Creation(tasks: [item], newProject: newProject)
        }
    }
#endif
}
