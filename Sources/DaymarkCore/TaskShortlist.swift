import Foundation

/// An in-memory question about a fixed pool. A comparison never changes the
/// underlying tasks, their priorities, or the order of the supplied IDs.
public struct TaskShortlist: Equatable, Sendable {
    public enum Status: Equatable, Sendable { case guaranteed, possible, out }

    public struct Row: Identifiable, Equatable, Sendable {
        public let id: UUID
        /// Inclusive, one-based bounds across all orders consistent with the answers.
        public let earliest: Int
        public let latest: Int
        public let status: Status
    }

    public struct Pair: Equatable, Sendable {
        public let left: UUID
        public let right: UUID
    }

    public enum Failure: LocalizedError, Equatable, Sendable {
        case poolSize, duplicateID, invalidTarget, unknownID, sameID
        /// The proposed edge followed by the existing path back to the first ID.
        case cycle([UUID])

        public var errorDescription: String? {
            switch self {
            case .poolSize: return "Choose between 2 and 16 tasks."
            case .duplicateID: return "Include each task only once."
            case .invalidTarget: return "Choose at least one place and no more than the number of tasks."
            case .unknownID: return "Choose two tasks from this pool."
            case .sameID: return "Choose two different tasks."
            case .cycle: return "An earlier choice puts these tasks in the opposite order. Undo it first."
            }
        }
    }

    public let ids: [UUID]
    public let target: Int
    public private(set) var rows: [Row] = []
    public private(set) var next: Pair?
    public private(set) var comparisonCount = 0
    /// Only skipped pairs that can still affect the selection.
    public private(set) var skippedCount = 0
    public var guaranteed: [UUID] { rows.filter { $0.status == .guaranteed }.map(\.id) }
    public var possible: [UUID] { rows.filter { $0.status == .possible }.map(\.id) }
    public var out: [UUID] { rows.filter { $0.status == .out }.map(\.id) }
    public var isSettled: Bool { !rows.contains { $0.status == .possible } }
    public var canUndo: Bool { !history.isEmpty }

    private enum Step: Equatable, Sendable {
        case prefer(Int, Int), skip(Int), resume
    }
    private var history: [Step] = []

    public init(ids: [UUID], target: Int) throws {
        guard (2...16).contains(ids.count) else { throw Failure.poolSize }
        guard Set(ids).count == ids.count else { throw Failure.duplicateID }
        guard (1...ids.count).contains(target) else { throw Failure.invalidTarget }
        self.ids = ids
        self.target = target
        refresh()
    }

    /// Implied choices are idempotent. Reject contradictions without changing
    /// the current comparison or undo history.
    public mutating func prefer(_ id: UUID, over other: UUID) throws {
        guard let winner = ids.firstIndex(of: id), let loser = ids.firstIndex(of: other) else {
            throw Failure.unknownID
        }
        guard winner != loser else { throw Failure.sameID }
        if let path = path(from: loser, to: winner) {
            throw Failure.cycle([id] + path.map { ids[$0] })
        }
        guard path(from: winner, to: loser) == nil else { return }
        history.append(.prefer(winner, loser))
        refresh()
    }

    public mutating func skip() {
        guard let next, let a = ids.firstIndex(of: next.left), let b = ids.firstIndex(of: next.right) else { return }
        history.append(.skip((1 << a) | (1 << b)))
        refresh()
    }

    /// A nil next pair with an unsettled result means all remaining pairs
    /// were skipped. Resuming leaves the explicit preferences intact.
    public mutating func resumeSkipped() {
        guard skippedCount > 0 else { return }
        history.append(.resume)
        refresh()
    }

    public mutating func undo() {
        guard history.popLast() != nil else { return }
        refresh()
    }

    private func path(from start: Int, to end: Int) -> [Int]? {
        var pending = [[start]]
        var seen: Set<Int> = [start]
        while let route = pending.popLast(), let tip = route.last {
            for case let .prefer(a, b) in history where a == tip {
                if b == end { return route + [b] }
                if seen.insert(b).inserted { pending.append(route + [b]) }
            }
        }
        return nil
    }

    /// Each bit denotes a pool index. Inserting a preference puts the winner
    /// and all its predecessors ahead of the loser and all its successors.
    private struct Order {
        var before: [Int]
        var after: [Int]

        init(count: Int) {
            before = Array(repeating: 0, count: count)
            after = before
        }

        mutating func insert(_ winner: Int, _ loser: Int) {
            let earlier = before[winner] | (1 << winner)
            let later = after[loser] | (1 << loser)
            for i in before.indices {
                if earlier & (1 << i) != 0 { after[i] |= later }
                if later & (1 << i) != 0 { before[i] |= earlier }
            }
        }

        func earliest(_ i: Int) -> Int { 1 + before[i].nonzeroBitCount }
        func latest(_ i: Int) -> Int { after.count - after[i].nonzeroBitCount }

        func uncertainty(_ winner: Int, _ loser: Int, target: Int) -> (count: Int, width: Int) {
            var trial = self
            trial.insert(winner, loser)
            var count = 0, width = 0
            for i in before.indices {
                let first = trial.earliest(i), last = trial.latest(i)
                if first <= target && last > target {
                    count += 1
                    width += last - first
                }
            }
            return (count, width)
        }
    }

    private mutating func refresh() {
        var order = Order(count: ids.count)
        var skipped = Set<Int>()
        comparisonCount = 0
        for step in history {
            switch step {
            case let .prefer(a, b): order.insert(a, b); comparisonCount += 1
            case let .skip(key): skipped.insert(key)
            case .resume: skipped.removeAll()
            }
        }
        rows = ids.indices.map { i in
            let first = order.earliest(i), last = order.latest(i)
            let status: Status = last <= target ? .guaranteed : (first > target ? .out : .possible)
            return Row(id: ids[i], earliest: first, latest: last, status: status)
        }

        // Minimize the number of uncertain places in the worse outcome. Break
        // ties by both outcomes, then rank widths, then stable pool order.
        var best: (Int, Int, Int, Int)?
        next = nil
        skippedCount = 0
        for i in ids.indices where rows[i].status == .possible {
            for j in (i + 1)..<ids.count where rows[j].status == .possible {
                if (order.before[i] | order.after[i]) & (1 << j) != 0 { continue }
                if skipped.contains((1 << i) | (1 << j)) { skippedCount += 1; continue }
                let a = order.uncertainty(i, j, target: target)
                let b = order.uncertainty(j, i, target: target)
                let score = (max(a.count, b.count), a.count + b.count, max(a.width, b.width), a.width + b.width)
                if let best, score >= best { continue }
                best = score
                next = Pair(left: ids[i], right: ids[j])
            }
        }
    }
}
