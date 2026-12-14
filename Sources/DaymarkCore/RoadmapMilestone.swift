import Foundation

/// A checkpoint belonging to a project. Its target is a local calendar day.
/// Completion is explicit and independent of any task attached for context.
public struct RoadmapMilestone: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    @RequiredCivilDay public var day: Date
    public var taskID: UUID?
    public var completedAt: Date?
    public var isDone: Bool { completedAt != nil }

    public init(title: String, day: Date, taskID: UUID? = nil) {
        id = UUID()
        self.title = title
        self.day = Calendar.current.startOfDay(for: day)
        self.taskID = taskID
    }
}

extension RoadmapMilestone {
    /// Shared by the editor, tools, and archive preflight. A missing task is
    /// recoverable (for example, after a task was moved to another project).
    public static func validate(_ milestones: [RoadmapMilestone]) throws {
        guard milestones.count <= 5_000, Set(milestones.map(\.id)).count == milestones.count else {
            throw DaymarkError("Use up to 5,000 distinct milestones in a project.")
        }
        let calendar = Calendar(identifier: .gregorian)
        func valid(_ date: Date) -> Bool {
            calendar.component(.era, from: date) == 1 && (1...9999).contains(calendar.component(.year, from: date))
        }
        for value in milestones {
            guard !value.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !value.title.contains("\0"), value.title.count <= 8192 else {
                throw DaymarkError("Give each milestone a title of up to 8,192 characters.")
            }
            guard valid(value.day), value.completedAt.map(valid) ?? true else {
                throw DaymarkError("Choose a milestone date between years 1 and 9999.")
            }
        }
    }
}

public struct RoadmapService: Sendable {
    private let database: Database
    public init(database: Database) { self.database = database }

    /// Insert or edit a checkpoint. The optional reviewed task protects a
    /// schedule shown in the editor from changes made in another window.
    @discardableResult
    public func save(_ draft: RoadmapMilestone, in project: Project, replacing original: RoadmapMilestone? = nil,
                     reviewedTask: WorkItem? = nil) throws -> Project {
        try change(in: project) { milestones in
            var value = draft
            value.title = value.title.trimmingCharacters(in: .whitespacesAndNewlines)
            value.day = Calendar.current.startOfDay(for: value.day)
            guard value.completedAt == original?.completedAt else {
                throw DaymarkError("Change completion separately from the milestone date.")
            }
            if let id = value.taskID {
                guard let task = try database.get(WorkItem.self, id: id), task.projectID == project.id else {
                    throw DaymarkError("Choose a task in this project or remove the link.")
                }
                if let reviewedTask, try !matches(task, reviewedTask) {
                    throw DaymarkError("The linked task changed. Reopen the milestone to review its new dates.")
                }
            }
            if let original {
                guard value.id == original.id else { throw DaymarkError("Choose the same milestone to edit.") }
                milestones[try position(of: original, in: milestones)] = value
            } else {
                milestones.append(value)
            }
        }
    }

    @discardableResult
    public func setCompleted(_ milestone: RoadmapMilestone, in project: Project, done: Bool, at now: Date = Date()) throws -> Project {
        try change(in: project) { milestones in
            let index = try position(of: milestone, in: milestones)
            if done != milestones[index].isDone {
                milestones[index].completedAt = done ? now : nil
            }
        }
    }

    @discardableResult
    public func remove(_ milestone: RoadmapMilestone, from project: Project) throws -> Project {
        try change(in: project) { milestones in
            milestones.remove(at: try position(of: milestone, in: milestones))
        }
    }

    private func change(in project: Project, _ edit: (inout [RoadmapMilestone]) throws -> Void) throws -> Project {
        try database.transaction {
            guard var latest = try database.get(Project.self, id: project.id), !latest.archived,
                  try matches(latest, project) else {
                throw DaymarkError("This project changed or was archived. Reopen it before editing milestones.")
            }
            var milestones = latest.milestones ?? []
            try edit(&milestones)
            try RoadmapMilestone.validate(milestones)
            latest.milestones = milestones.isEmpty ? nil : milestones
            try database.save(latest)
            return latest
        }
    }

    private func position(of value: RoadmapMilestone, in list: [RoadmapMilestone]) throws -> Int {
        guard let index = list.firstIndex(where: { $0.id == value.id }), try matches(list[index], value) else {
            throw DaymarkError("This milestone changed. Reopen the project to see its current dates.")
        }
        return index
    }

    private func matches<T: Encodable>(_ lhs: T, _ rhs: T) throws -> Bool {
        let encoder = Database.encoder()
        return try encoder.encode(lhs) == encoder.encode(rhs)
    }
}
