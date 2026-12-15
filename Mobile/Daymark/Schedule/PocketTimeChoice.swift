import Foundation

/// Immutable input to the review screen. A refreshed list of tasks must never
/// silently change which task or which starting minute the person is agreeing to.
struct PocketTimeChoice {
    let task: WorkItem
    let project: Project?
    let request: PlannerRequest
    let opening: TimeOptions.Opening
    let zone = TimeZone.current.identifier

    static func eligible(_ task: WorkItem, on day: Date, project: Project?) -> Bool {
        !task.isDone && task.minute == nil && task.progress != .hold &&
            (task.day == nil || task.belongs(to: day)) && project?.archived != true
    }

    func book(in database: Database, minute: Int, now: Date? = nil) throws {
        try database.transaction {
            guard zone == TimeZone.current.identifier, request.days == 1,
                  opening.starts.contains(minute),
                  try database.get(WorkItem.self, id: task.id) == task else {
                throw DaymarkError("This task or its timing changed. Check the latest openings.")
            }

            // A tasks-only peer might not have the project. Preserve that ID,
            // but never book a newly archived or changed project from an old view.
            let currentProject = try task.projectID.flatMap { try database.get(Project.self, id: $0) }
            guard currentProject == project, Self.eligible(task, on: request.day, project: currentProject) else {
                throw DaymarkError("This task or its project changed. Review the task again.")
            }

            let tasks = try database.all(WorkItem.self)
            var fresh = request
            fresh.now = now ?? Date()
            let options = try TimeOptions(task: task, tasks: tasks, request: fresh)
            guard options.days.first?.openings.contains(where: { $0.starts.contains(minute) }) == true else {
                throw DaymarkError(options.problem ?? "This time is no longer available. Choose another opening.")
            }

            let change = PlannerChange(task, day: fresh.day, minute: minute)
            try database.storeTask(change.after)
        }
    }
}

extension PocketStore {
    func reserveTime(_ choice: PocketTimeChoice, minute: Int) throws {
        try choice.book(in: database, minute: minute)
        // The booking has committed. A separate read failure should not invite
        // the person to submit the same reservation twice.
        attempt { try refresh() }
    }
}
