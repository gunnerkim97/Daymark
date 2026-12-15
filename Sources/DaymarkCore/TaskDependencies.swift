import Foundation

/// A link is stored once, on the waiting task. Deleted records remain visible as
/// unresolved links so deleting a prerequisite never signals that the work is done.
public struct TaskDependencies: Sendable {
    public static let limit = 64
    public let items: [UUID: WorkItem]
    private let following: [UUID: [UUID]]

    public init(_ tasks: [WorkItem]) {
        var items = [UUID: WorkItem]()
        var following = [UUID: [UUID]]()
        items.reserveCapacity(tasks.count)
        for task in tasks {
            items[task.id] = task
            for id in task.waitsFor { following[id, default: []].append(task.id) }
        }
        self.items = items
        self.following = following
    }

    public func waitingOn(_ task: WorkItem) -> [UUID] {
        task.waitsFor.filter { items[$0]?.isDone != true }
    }

    public func blocked(_ task: WorkItem) -> Bool {
        !task.isDone && task.waitsFor.contains { items[$0]?.isDone != true }
    }

    public func hasDependents(_ id: UUID) -> Bool {
        following[id]?.isEmpty == false
    }

    public func unlocks(_ id: UUID) -> [WorkItem] {
        (following[id] ?? []).compactMap { items[$0] }.sorted(by: WorkItem.plannedOrder)
    }

    /// Anything that already waits on this task is ineligible, even indirectly.
    public func downstream(of id: UUID) -> Set<UUID> {
        var stack = [id], seen = Set<UUID>()
        while let next = stack.popLast() {
            guard seen.insert(next).inserted else { continue }
            stack.append(contentsOf: following[next] ?? [])
        }
        seen.remove(id)
        return seen
    }

    public static func validateLinks(of task: WorkItem) throws {
        guard task.waitsFor.count <= limit else { throw DaymarkError("Choose up to \(limit) prerequisites.") }
        guard !task.waitsFor.contains(task.id) else { throw DaymarkError("A task cannot wait for itself.") }
        guard Set(task.waitsFor).count == task.waitsFor.count else { throw DaymarkError("This task is already linked.") }
    }

    public func validate(change: WorkItem) throws {
        try Self.validateLinks(of: change)
        let previous = Set(items[change.id]?.waitsFor ?? [])
        let invalid = downstream(of: change.id)
        for id in change.waitsFor {
            if invalid.contains(id) { throw DaymarkError("That link would create a cycle. The other task already waits on this one.") }
            if !previous.contains(id), items[id] == nil {
                throw DaymarkError("A selected prerequisite no longer exists. Choose a different task.")
            }
        }
    }

    /// Linear, iterative validation for imported workspaces, including long chains.
    public func firstCycle() -> [WorkItem] {
        guard !following.isEmpty else { return [] }
        var degrees = [UUID: Int]()
        var ready = [UUID]()
        for task in items.values {
            let count = task.waitsFor.reduce(0) { $0 + (items[$1] == nil ? 0 : 1) }
            if count == 0 { ready.append(task.id) }
            else { degrees[task.id] = count }
        }
        while let id = ready.popLast() {
            for next in following[id] ?? [] {
                guard let remaining = degrees[next] else { continue }
                if remaining == 1 {
                    degrees[next] = nil
                    ready.append(next)
                } else { degrees[next] = remaining - 1 }
            }
        }
        // The remainder can also contain tasks downstream of a cycle.
        // Follow unresolved prerequisites until we reach a repeated member.
        var index = [UUID: Int]()
        var path = [WorkItem]()
        var cursor = degrees.keys.min { $0.uuidString < $1.uuidString }
        while let id = cursor, let task = items[id] {
            if let start = index[id] { return Array(path[start...]) }
            index[id] = path.count
            path.append(task)
            cursor = task.waitsFor.first { degrees[$0] != nil }
        }
        return []
    }

    public func checkForCycles() throws {
        if !firstCycle().isEmpty { throw DaymarkError("These tasks contain a dependency cycle. Remove a link and try again.") }
    }

    /// Bring each eligible prerequisite immediately ahead of the first task
    /// that needs it. Keep all unrelated tasks in the planner's priority order.
    public static func planningOrder(_ candidates: [WorkItem]) -> [WorkItem] {
        guard candidates.contains(where: { !$0.waitsFor.isEmpty }) else { return candidates }
        let choices = Dictionary(candidates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var visited = Set<UUID>(), result = [WorkItem]()
        for item in candidates where !visited.contains(item.id) {
            var stack = [(item.id, false)]
            while let (id, closing) = stack.popLast() {
                guard let current = choices[id] else { continue }
                if closing { result.append(current); continue }
                guard visited.insert(id).inserted else { continue }
                stack.append((id, true))
                for other in current.waitsFor.reversed() { stack.append((other, false)) }
            }
        }
        return result
    }
}
