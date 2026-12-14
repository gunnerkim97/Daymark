import Foundation

/// One reversible change across an explicit selection. Stale rows abort the
/// whole operation and undo only deletes unmodified, unreferenced repeats.
public enum TaskMutation: Sendable {
    case plan(Date?)
    case project(UUID?)
    case priority(Int)
    case duration(Int)
    case deadline(Date?)
    case addTags([String])
    case removeTags([String])
    case completed(Bool)
    case progress(TaskProgress)
    case board(BoardLane)

    public enum BoardLane: String, CaseIterable, Sendable { case inbox = "Inbox", planned = "Planned", done = "Done" }
}

extension Triage {
    public struct GroupReceipt: Sendable {
        public let changes: [Receipt]
        public var count: Int { changes.count }
    }

    public func change(_ action: TaskMutation, on items: [WorkItem], now: Date = Date()) throws -> GroupReceipt {
        guard !items.isEmpty, Set(items.map(\.id)).count == items.count else {
            throw DaymarkError("Choose at least one task and include each task only once.")
        }
        return try database.transaction {
            if case .project(let id?) = action { try requireProject(id) }
            var changes = [Receipt]()
            for snapshot in items {
                let original = try checked(snapshot)
                var task = original
                switch action {
                case .plan(let date):
                    task.day = date.map(calendar.startOfDay(for:))
                    task.minute = nil
                case .project(let id): task.projectID = id
                case .priority(let priority): task.priority = priority
                case .duration(let duration): task.duration = duration
                case .deadline(let date): task.deadline = date.map(calendar.startOfDay(for:))
                case .addTags(let tags):
                    var present = Set(task.tags.map { $0.lowercased() })
                    for tag in LibraryDocuments.tags(tags.joined(separator: ",")) where present.insert(tag.lowercased()).inserted {
                        task.tags.append(tag)
                    }
                    guard task.tags.count <= 1_000, task.tags.allSatisfy({ !$0.contains("\0") && $0.utf8.count <= 4_096 })
                    else { throw DaymarkError("Choose fewer, shorter tags.") }
                case .removeTags(let tags):
                    let removed = Set(tags.map { $0.lowercased() })
                    task.tags.removeAll { removed.contains($0.lowercased()) }
                case .completed(let done):
                    if task.isDone == done { continue }
                    task = try database.setCompleted(task.id, done: done, at: now, calendar: calendar)
                case .progress(let stage):
                    if task.isDone {
                        task = try database.setCompleted(task.id, done: false, at: now, calendar: calendar)
                    }
                    task.progress = stage
                case .board(let lane):
                    task = try database.setCompleted(task.id, done: lane == .done, at: now, calendar: calendar)
                    if lane == .inbox { task.day = nil; task.minute = nil }
                    if lane == .planned && task.day == nil { task.day = calendar.startOfDay(for: now) }
                }
                if task == original { continue }
                try database.storeTask(task)
                let spawned = try task.nextID.flatMap { id in
                    original.nextID == nil ? try database.get(WorkItem.self, id: id) : nil
                }
                changes.append(Receipt(before: original, after: task, spawned: spawned))
            }
            return GroupReceipt(changes: changes)
        }
    }

    public func undo(_ group: GroupReceipt) throws {
        try database.transaction {
            var protected = Set<UUID>()
            var spawnedByParent = [UUID: UUID]()
            for receipt in group.changes {
                try checked(receipt.after)
                if let id = receipt.before.projectID, id != receipt.after.projectID, protected.insert(id).inserted {
                    try requireProject(id, allowArchived: true)
                }
                if let spawned = receipt.spawned {
                    try checked(spawned)
                    spawnedByParent[receipt.before.id] = spawned.id
                }
            }
            if !spawnedByParent.isEmpty {
                try ensureUnlinked(Set(spawnedByParent.values), allowedRepeats: spawnedByParent)
                for id in spawnedByParent.values { try database.delete(WorkItem.self, id: id) }
            }
            for receipt in group.changes.reversed() { try database.storeTask(receipt.before) }
        }
    }
}
