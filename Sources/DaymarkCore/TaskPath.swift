import Foundation

/// Dependency order only. This projection contains no calendar assumptions.
/// A completed prerequisite is satisfied even if it has unfinished ancestors.
public struct TaskPath: Sendable {
    public let targetID: UUID
    public let openCount: Int
    public let totalMinutes: Int
    public let missing: Set<UUID>
    public let ready: [UUID]
    public let chain: [UUID]
    public let chainMinutes: Int
    public let stages: [[UUID]]
    public let remaining: Set<UUID>
    public var complete: Bool { missing.isEmpty }

    public init(endingAt target: UUID, graph: TaskDependencies) throws {
        guard graph.items[target] != nil else { throw DaymarkError("This task is unavailable.") }
        targetID = target
        let items = graph.items
        var todo = [target]
        var seen = Set<UUID>()
        var hidden = Set<UUID>()
        var ids = Set<UUID>()
        var successors: [UUID: [UUID]] = [:]
        var needs: [UUID: Int] = [:]
        var sum = 0
        while let id = todo.popLast() {
            guard seen.insert(id).inserted else { continue }
            guard let item = items[id] else { hidden.insert(id); continue }
            if item.isDone { continue }
            guard (1...1440).contains(item.duration) else { throw DaymarkError("Invalid task duration.") }
            sum += item.duration
            ids.insert(id)
            var unique = Set<UUID>()
            for prior in item.waitsFor where unique.insert(prior).inserted {
                guard let dependency = items[prior] else { hidden.insert(prior); continue }
                if dependency.isDone { continue }
                successors[prior, default: []].append(id)
                needs[id, default: 0] += 1
                todo.append(prior)
            }
        }

        func earlier(_ a: UUID, _ b: UUID) -> Bool {
            guard let x = items[a], let y = items[b] else { return a.uuidString < b.uuidString }
            if x.deadline != y.deadline { return (x.deadline ?? .distantFuture) < (y.deadline ?? .distantFuture) }
            if x.priority != y.priority { return x.priority > y.priority }
            if WorkItem.plannedOrder(x, y) { return true }
            if WorkItem.plannedOrder(y, x) { return false }
            return a.uuidString < b.uuidString
        }
        var queue = ids.filter { needs[$0] == nil }.sorted(by: earlier)
        var levels: [UUID: Int] = [:]
        var paths: [UUID: Int] = [:]
        var prior: [UUID: UUID] = [:]
        var tiers = [[UUID]]()
        var head = 0
        // Two independent measures. Count links for stage placement and
        // accumulate minutes for the longest path. Record only the predecessor.
        while head < queue.count {
            let id = queue[head]
            head += 1
            guard let task = items[id] else { continue }
            let level = levels[id] ?? 0
            if tiers.count <= level { tiers.append([]) }
            tiers[level].append(id)
            let cost = (paths[id] ?? 0) + task.duration
            paths[id] = cost
            for next in successors[id] ?? [] {
                let old = paths[next] ?? 0
                if cost > old || (cost == old && prior[next].map { earlier(id, $0) } == true) {
                    prior[next] = id
                    paths[next] = cost
                }
                levels[next] = max(levels[next] ?? 0, level + 1)
                needs[next, default: 0] -= 1
                if needs[next] == 0 { queue.append(next) }
            }
        }
        guard queue.count == ids.count else { throw DaymarkError("These tasks contain a cycle. Remove a prerequisite and try again.") }
        var longest = [UUID]()
        var link: UUID? = ids.contains(target) ? target : nil
        while let id = link {
            longest.append(id)
            link = prior[id]
        }
        self.remaining = ids
        self.openCount = ids.count
        self.totalMinutes = sum
        self.missing = hidden
        self.ready = (tiers.first ?? []).filter { id in items[id].map { !graph.blocked($0) } ?? false }
        self.stages = tiers.map { $0.sorted(by: earlier) }
        self.chain = longest.reversed()
        self.chainMinutes = paths[target] ?? 0
    }
}
