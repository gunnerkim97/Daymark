import Foundation

public struct ProjectPlanService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    public struct Preview: Sendable {
        public let review: ProjectPlan.Review
        public let source: ProjectPlan.Source?
        fileprivate let draft: ProjectPlan
    }

    public struct Receipt: Sendable {
        public let project: Project
        public let tasks: [WorkItem]
    }

    public func preview(_ draft: ProjectPlan) throws -> Preview {
        let review = try draft.reviewed()
        guard try !database.all(Project.self).contains(where: {
            $0.name.localizedCaseInsensitiveCompare(review.name) == .orderedSame
        }) else { throw DaymarkError("A project already uses that name. Rename the plan before creating a new project.") }
        if let source = draft.source {
            guard let run = try database.get(AgentRun.self, id: source.id),
                  try ProjectPlan.Source(run) == source else {
                throw DaymarkError("The source answer changed or was removed. Open the latest answer and review again.")
            }
        }
        return Preview(review: review, source: draft.source, draft: draft)
    }

    public func apply(_ proposal: Preview, now: Date = Date()) throws -> Receipt {
        try database.transaction {
            let current = try preview(proposal.draft)
            guard try Database.encoder().encode(current.review) == Database.encoder().encode(proposal.review) else {
                throw DaymarkError("The plan changed. Review it again.")
            }
            let review = current.review
            var project = Project(name: review.name)
            project.tint = review.color
            project.createdAt = now
            project.sourceRunID = review.sourceRunID
            var tasks = [WorkItem]()
            var milestones = [RoadmapMilestone]()
            for row in review.rows {
                var task = WorkItem(title: row.title)
                task.createdAt = now
                task.projectID = project.id
                task.duration = row.minutes
                task.waitsFor = row.after.map { tasks[$0 - 1].id }
                try TaskDependencies.validateLinks(of: task)
                if let day = row.milestone {
                    milestones.append(RoadmapMilestone(title: task.title, day: day, taskID: task.id))
                }
                tasks.append(task)
            }
            project.milestones = milestones.isEmpty ? nil : milestones
            try TaskDependencies(tasks).checkForCycles()
            try RoadmapMilestone.validate(milestones)
            // New UUIDs are generated here. A task title cannot bind an
            // existing workspace record, a URL, a command or a person.
            let saved = try database.updateProject(project, replacing: nil)
            for task in tasks.reversed() { try database.save(task) }
            return Receipt(project: saved, tasks: tasks)
        }
    }

    public func undo(_ receipt: Receipt) throws {
        try database.transaction {
            let ids = Set(receipt.tasks.map(\.id))
            func unchanged<T: Record>(_ value: T) throws {
                guard let actual = try database.get(T.self, id: value.id),
                      try Database.encoder().encode(actual) == Database.encoder().encode(value) else {
                    throw DaymarkError("This plan has changed. The project and its tasks were kept.")
                }
            }
            try unchanged(receipt.project)
            for task in receipt.tasks { try unchanged(task) }
            guard try !database.all(WorkItem.self).contains(where: { $0.projectID == receipt.project.id && !ids.contains($0.id) }),
                  try !database.all(TaskViewRule.self).contains(where: { $0.projectID == receipt.project.id }) else {
                throw DaymarkError("New tasks or saved views use this project. Your work was kept.")
            }
            // Detach only this plan's own milestones. A foreign reference
            // rolls back the whole transaction, including this deletion.
            try database.delete(Project.self, id: receipt.project.id)
            try Triage(database: database).ensureUnlinked(ids, createdProject: receipt.project.id)
            for id in ids { try database.delete(WorkItem.self, id: id) }
        }
    }
}
