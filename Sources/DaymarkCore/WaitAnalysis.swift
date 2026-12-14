import Foundation

public enum WaitState: String, Sendable, Codable, CaseIterable {
    case loop, behind, outside, unknown, ready, later, received
    public var label: String {
        switch self {
        case .loop: "In a loop"
        case .behind: "Behind a loop"
        case .outside: "Outside report"
        case .unknown: "Needs a report"
        case .ready: "Ready now"
        case .later: "Possible later"
        case .received: "Received"
        }
    }
}

public struct WaitAnalysis: Sendable {
    public let board: WaitBoard
    public let current: Set<UUID>
    public let stale: Set<UUID>
    public let loops: [[UUID]]
    public let states: [UUID: WaitState]
    /// Zero means current evidence. One is ready now. Higher values are
    /// earliest rounds under the assumption that all eligible work succeeds.
    public let rounds: [UUID: Int]
    private let values: [UUID: WaitItem]

    public init(_ board: WaitBoard) throws {
        try board.validated()
        self.board = board
        let list = board.items
        let values = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        self.values = values
        // A previous receipt is usable only while its exact transitive inputs
        // are still current. Cyclic receipt references cannot certify themselves.
        var live = Set<UUID>()
        var changed = true
        while changed {
            changed = false
            for row in list where !live.contains(row.id) {
                if let receipt = row.receipt, receipt.inputs.allSatisfy({
                    live.contains($0.id) && values[$0.id]?.receipt?.version == $0.version
                }) {
                    live.insert(row.id)
                    changed = true
                }
            }
        }
        current = live
        stale = Set(list.filter { $0.receipt != nil && !live.contains($0.id) }.map(\.id))
        let proven = Self.waves(list, initial: live)
        rounds = proven
        let assumed = live.union(list.filter { $0.requirement.outside }.map(\.id))
        let optimistic = Self.waves(list, initial: assumed)
        let unavailable = Set(list.map(\.id)).subtracting(optimistic.keys)
        // On the remaining graph, a directed cycle alone is insufficient.
        // Every option on every member must still need another member of its
        // own strongly connected component. A route out prevents a loop label.
        var groups = [[UUID]](), cyclic = Set<UUID>()
        func detect(_ subset: Set<UUID>) {
            guard subset.count >= 2 else { return }
            // The component pass needs only reachability, ignoring the
            // grouping of edges for now. Never follow edges outside subset.
            let keys = list.map(\.id).filter(subset.contains)
            let bits = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($1, UInt64(1) << $0) })
            var reach = [UUID: UInt64]()
            for id in keys {
                var mask = bits[id, default: 0]
                for route in values[id]?.requirement.alternatives ?? [] {
                    for edge in route { mask |= bits[edge, default: 0] }
                }
                reach[id] = mask
            }
            for pivot in keys {
                let flag = bits[pivot, default: 0], via = reach[pivot, default: 0]
                for id in keys where reach[id, default: 0] & flag != 0 {
                    reach[id, default: 0] |= via
                }
            }
            var handled = Set<UUID>()
            for row in list where subset.contains(row.id) && !handled.contains(row.id) {
                let flag = bits[row.id, default: 0], paths = reach[row.id, default: 0]
                let component = Set(keys.filter { other in
                    paths & bits[other, default: 0] != 0 && reach[other, default: 0] & flag != 0
                })
                handled.formUnion(component)
                guard component.count > 1 else { continue }
                let bound = Set(component.filter { id in
                    values[id]?.requirement.alternatives.allSatisfy { !component.isDisjoint(with: $0) } == true
                })
                if bound == component {
                    groups.append(list.map(\.id).filter(component.contains))
                    cyclic.formUnion(component)
                } else {
                    // An incidental back edge can join a real closed loop to
                    // an item that has another way out. Recheck the remainder.
                    detect(bound)
                }
            }
        }
        detect(unavailable)
        loops = groups
        var result = [UUID: WaitState]()
        for row in list {
            let id = row.id
            if live.contains(id) { result[id] = .received }
            else if row.requirement.outside { result[id] = .outside }
            else if let wave = proven[id] { result[id] = wave == 1 ? .ready : .later }
            else if optimistic[id] != nil { result[id] = .unknown }
            else { result[id] = cyclic.contains(id) ? .loop : .behind }
        }
        states = result
    }

    static func waves(_ list: [WaitItem], initial: Set<UUID>) -> [UUID: Int] {
        var times = Dictionary(uniqueKeysWithValues: initial.map { ($0, 0) })
        for step in 1...max(1, list.count) {
            var open = [UUID]()
            for row in list where times[row.id] == nil && !row.requirement.outside {
                let groups = row.requirement.alternatives
                if groups.isEmpty || groups.contains(where: { $0.allSatisfy { times[$0] != nil } }) {
                    open.append(row.id)
                }
            }
            if open.isEmpty { break }
            for id in open { times[id] = step }
        }
        return times
    }

    public func rows(_ state: WaitState) -> [WaitItem] {
        board.items.filter { states[$0.id] == state }
    }

    public func group(_ id: UUID) -> [WaitItem] {
        (loops.first { $0.contains(id) } ?? []).compactMap { values[$0] }
    }

    public func readyOptions(_ id: UUID) -> [[UUID]] {
        guard let item = values[id] else { return [] }
        let routes = item.requirement.alternatives
        if routes.isEmpty { return [[]] }
        return routes.filter { $0.allSatisfy(current.contains) }
    }

    public func bindings(for id: UUID, using preferred: [UUID]? = nil) throws -> [WaitBinding] {
        let options = readyOptions(id)
        if preferred == nil && options.count > 1 {
            throw DaymarkError("Several input options are ready. Select the one actually used on the Mac.")
        }
        guard let choice = preferred ?? options.first, options.contains(choice) else {
            throw DaymarkError("Record every input in one option before accepting this delivery.")
        }
        return try choice.map { key in
            guard let version = values[key]?.receipt?.version else {
                throw DaymarkError("An input changed. Review this delivery again.")
            }
            return WaitBinding(id: key, version: version)
        }
    }

    public func receivable(_ report: WaitReport, for id: UUID) -> Bool {
        guard report.signal == .delivered,
              let inputs = try? bindings(for: id, using: report.inputs.map(\.id)) else { return false }
        return report.inputs == inputs
    }

    /// Compare a single stand-in with the unchanged board. Find the rows
    /// that could newly finish. No item changes state until the operator saves.
    public func released(byAlternativeFor id: UUID) -> [WaitItem] {
        guard let item = values[id], !item.requirement.outside, rounds[id] == nil,
              item.requirement.alternatives.count < WaitBoard.routeLimit, board.items.count < WaitBoard.limit else { return [] }
        let preview = Self.waves(board.items, initial: current.union([id]))
        return board.items.filter { rounds[$0.id] == nil && preview[$0.id] != nil }
    }

    /// Bit i represents a separate scenario in which i has one new approved
    /// sample. A board is capped at 48. Propagating these bits together
    /// compares every possible single intervention in one fixed-point pass.
    /// AND combines jointly required inputs, OR allows independent options.
    public func alternativeCounts() -> [UUID: Int] {
        let rows = board.items
        guard rows.count < WaitBoard.limit, rows.count <= UInt64.bitWidth else { return [:] }
        let positions = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($1.id, $0) })
        var candidates: UInt64 = 0
        var possible = [UInt64](repeating: 0, count: rows.count)
        var pending = [Int]()
        for (i, row) in rows.enumerated() {
            if rounds[row.id] != nil {
                possible[i] = .max
            } else if !row.requirement.outside {
                pending.append(i)
                if row.requirement.alternatives.count < WaitBoard.routeLimit {
                    possible[i] = UInt64(1) << i
                    candidates |= possible[i]
                }
            }
        }
        guard candidates != 0 else { return [:] }
        // Init validated that every input has a position on this board.
        let options = rows.map { row in
            row.requirement.alternatives.map { group in group.compactMap { positions[$0] } }
        }
        var changed = true
        while changed {
            changed = false
            for i in pending where possible[i] != candidates {
                var merged = possible[i]
                for group in options[i] {
                    var shared = candidates
                    for index in group {
                        shared &= possible[index]
                        if shared == 0 { break }
                    }
                    merged |= shared
                    if merged == candidates { break }
                }
                if merged != possible[i] {
                    possible[i] = merged
                    changed = true
                }
            }
        }
        var counts = [UUID: Int]()
        for i in pending {
            var mask = possible[i]
            while mask != 0 {
                counts[rows[mask.trailingZeroBitCount].id, default: 0] += 1
                mask &= mask - 1
            }
        }
        return counts
    }

    public func invalidated(by next: WaitAnalysis) -> [WaitItem] {
        board.items.filter { item in current.contains(item.id) && next.stale.contains(item.id) }
    }
}
