import Foundation

/// A fixed group of revisions, kept only for the lifetime of the sheet.
/// A checklist update is a different input, even if the title stays the same.
struct PocketShortlistRound {
    let originals: [UUID: WorkItem]
    var plan: TaskShortlist

    init(tasks: [WorkItem], target: Int) throws {
        plan = try TaskShortlist(ids: tasks.map(\.id), target: target)
        originals = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
    }

    static func ready(_ task: WorkItem, graph: TaskDependencies) -> Bool {
        !task.isDone && !graph.blocked(task)
    }

    func current(in graph: TaskDependencies, visible: Set<UUID>?) -> Bool {
        plan.ids.allSatisfy { id in
            guard visible?.contains(id) != false, let task = graph.items[id] else { return false }
            return task == originals[id] && Self.ready(task, graph: graph)
        }
    }

    /// The screen may still hold an old workspace snapshot between a sync
    /// commit and the next refresh. Verify the whole comparison, including
    /// tasks already excluded, in one read before handing off a result.
    func verifiedTask(_ id: UUID, in database: Database, visible: Set<UUID>?) throws -> WorkItem {
        guard plan.isSettled, plan.guaranteed.contains(id), let task = originals[id] else {
            throw DaymarkError("Finish choosing before opening a confirmed task.")
        }
        return try database.transaction {
            let changed = DaymarkError("A task or prerequisite changed. Start again with the latest list.")
            var checked = Set<UUID>()
            let encoder = Database.encoder()
            for candidate in plan.ids {
                guard visible?.contains(candidate) != false, let original = originals[candidate],
                      let latest = try database.get(WorkItem.self, id: candidate), !latest.isDone,
                      try encoder.encode(latest) == encoder.encode(original) else { throw changed }
                for prerequisite in latest.waitsFor where checked.insert(prerequisite).inserted {
                    guard try database.get(WorkItem.self, id: prerequisite)?.isDone == true else { throw changed }
                }
            }
            return task
        }
    }
}
