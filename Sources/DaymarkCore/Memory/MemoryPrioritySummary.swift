import Foundation

/// Local removal remains possible after deleting a project, excluding it
/// or switching Memory off. A listing reveals no search or source text.
public struct MemoryPrioritySummary: Identifiable, Sendable {
    public let id: UUID
    public let count: Int
    fileprivate let version: UUID
}

extension MemoryService {
    public func priorityProjects() throws -> [MemoryPrioritySummary] {
        try requireDesktop()
        return try database.all(MemoryPriorities.self).map {
            MemoryPrioritySummary(id: $0.id, count: $0.choices.count, version: $0.version)
        }.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    public func erasePriorities(_ summary: MemoryPrioritySummary) throws {
        try requireDesktop()
        try database.transaction {
            guard let current = try database.get(MemoryPriorities.self, id: summary.id),
                  current.version == summary.version else {
                throw DaymarkError("These priorities changed. Check the current choices before deleting them.")
            }
            try Task.checkCancellation()
            try database.delete(MemoryPriorities.self, id: summary.id)
        }
    }
}
