import Foundation

public extension Database {
    /// Merge edits to unrelated fields and retain newer milestone data.
    @discardableResult
    func updateProject(_ draft: Project, replacing original: Project?) throws -> Project {
        try transaction {
            let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw DaymarkError("Enter a project name.") }
            let stored = try get(Project.self, id: draft.id)
            var result: Project
            if let original {
                guard let stored, draft.id == original.id, try Database.encoder().encode(stored.createdAt) == Database.encoder().encode(original.createdAt) else {
                    throw DaymarkError("This project was removed while you were editing.")
                }
                result = stored
                func merged<T: Equatable>(_ before: T, _ current: T, _ change: T, label: String) throws -> T {
                    if change == before { return current }
                    guard current == before || current == change else {
                        throw DaymarkError("The \(label) changed elsewhere. Reopen the project to review it.")
                    }
                    return change
                }
                result.name = try merged(original.name, stored.name, name, label: "project name")
                result.details = try merged(original.details, stored.details, draft.details, label: "description")
                result.tint = try merged(original.tint, stored.tint, draft.tint, label: "color")
                result.archived = try merged(original.archived, stored.archived, draft.archived, label: "archive setting")
            } else {
                guard stored == nil else { throw DaymarkError("This project has already been created.") }
                result = draft
                result.name = name
            }
            try RoadmapMilestone.validate(result.milestones ?? [])
            try save(result)
            return try get(Project.self, id: result.id) ?? result
        }
    }

    /// Unfile the latest tasks at commit time. Guard project-owned milestones
    /// against being removed after another person or agent has updated them.
    func removeProject(_ original: Project) throws {
        try transaction {
            guard let stored = try get(Project.self, id: original.id),
                  try Database.encoder().encode(stored) == Database.encoder().encode(original) else {
                throw DaymarkError("The project changed. Reopen it to review the latest version before deleting.")
            }
            for var task in try all(WorkItem.self) where task.projectID == original.id {
                task.projectID = nil
                try save(task)
            }
            try delete(Project.self, id: original.id)
        }
    }
}
