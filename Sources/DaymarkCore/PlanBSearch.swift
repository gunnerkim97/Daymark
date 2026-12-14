import Foundation

/// A state always represents the end of a concrete chronological prefix.
/// The search never combines successes reached through different prefixes.
struct PlanBSearch {
    let bounds: PlanBDomains
    let names: [UUID: String]
    let budget: Int

    private struct State: Hashable {
        var done: Int
        var cursor: Int
        var worlds: Int
    }
    private struct Tail {
        let slots: [PlanB.Slot]?
    }
    private struct Choice {
        var prefix: [PlanB.Slot]
        let end: State
        let count: Int
    }
    private enum Stop: Error { case budget }
    private var tails = [State: Tail]()
    private var choices = [State: Choice]()
    private var explored = 0
    private var finished: Int { (1 << bounds.jobs.count) - 1 }

    init(bounds: PlanBDomains, names: [UUID: String], budget: Int) {
        self.bounds = bounds
        self.names = names
        self.budget = min(150_000, max(0, budget))
    }

    private mutating func visit() throws {
        if explored.isMultiple(of: 64) { try Task.checkCancellation() }
        guard explored < budget else { throw Stop.budget }
        explored += 1
    }

    private func ready(_ job: Int, _ state: State) -> Bool {
        state.done & (1 << job) == 0 && bounds.requires[job] & ~state.done == 0
    }

    private func after(_ index: Int, _ entry: PlanBDomains.Entry, _ state: State) -> State {
        State(done: state.done | (1 << index), cursor: entry.slot.end + bounds.plan.gap,
              worlds: state.worlds & entry.worlds)
    }

    /// Once the outcome is known a single witness is enough. For a fixed
    /// next job the earliest legal start dominates every later one. All
    /// remaining constraints are static domains, order and a minimum gap.
    private mutating func tail(_ state: State) throws -> [PlanB.Slot]? {
        if state.done == finished { return [] }
        if let result = tails[state] { return result.slots }
        try visit()
        for job in bounds.jobs.indices where ready(job, state) {
            guard let entry = bounds.eligible[job].first(where: {
                $0.slot.start >= state.cursor && $0.worlds & state.worlds != 0
            }) else { continue }
            let next = after(job, entry, state)
            if let slots = try tail(next) {
                let result = [entry.slot] + slots
                tails[state] = Tail(slots: result)
                return result
            }
        }
        tails[state] = Tail(slots: nil)
        return nil
    }

    private mutating func ifKnown(_ state: State, _ index: Int, wait: Bool) throws -> [PlanB.Slot]? {
        let world = 1 << index
        guard state.worlds & world != 0 else { return nil }
        let cursor = wait ? max(state.cursor, bounds.plan.decision) : state.cursor
        return try tail(State(done: state.done, cursor: cursor, worlds: world))
    }

    /// Stop committing now, or extend the SAME prefix for all remaining
    /// worlds. An event never starts before the decision, so moving the next
    /// predecision job earlier can only preserve or increase world coverage.
    /// Variable task lengths and a last job spanning the decision are allowed.
    private mutating func best(_ state: State) throws -> Choice {
        if let cached = choices[state] { return cached }
        try visit()
        var count = 0
        for index in bounds.events.indices {
            if try ifKnown(state, index, wait: true) != nil { count += 1 }
        }
        var answer = Choice(prefix: [], end: state, count: count)
        let upper = state.worlds.nonzeroBitCount
        if count < upper && state.cursor < bounds.plan.decision {
            for job in bounds.jobs.indices where ready(job, state) {
                guard let entry = bounds.eligible[job].first(where: { $0.slot.start >= state.cursor }),
                      entry.slot.start < bounds.plan.decision, entry.worlds & state.worlds != 0 else { continue }
                let next = after(job, entry, state)
                var child = try best(next)
                if child.count > answer.count || (child.count == answer.count && child.prefix.count + 1 < answer.prefix.count) {
                    child.prefix.insert(entry.slot, at: 0)
                    answer = child
                    if answer.count == upper && answer.prefix.count == 1 { break }
                }
            }
        }
        choices[state] = answer
        return answer
    }

    private func reason(_ state: State, _ index: Int, _ prefix: [PlanB.Slot], wait: Bool) -> String {
        let bit = 1 << index
        if bounds.initiallyPossible & bit == 0 { return "The event overlaps another booking." }
        if state.worlds & bit == 0 { return "This start runs into the event or its buffer." }
        let cursor = wait ? max(state.cursor, bounds.plan.decision) : state.cursor
        for job in bounds.jobs.indices where state.done & (1 << job) == 0 {
            let task = bounds.jobs[job]
            let name = names[task.id] ?? "This task"
            let times = bounds.entries[job].filter { $0.slot.start >= cursor && $0.worlds & bit != 0 }
            if times.isEmpty { return "No \(task.minutes) min opening for \(name)." }
            let timely = times.filter { $0.slot.end <= task.finishBy }
            if timely.isEmpty { return "\(name) would finish after \(DispatchPlan.clock(task.finishBy))." }
            if timely.allSatisfy({ task.excluded.contains($0.slot.start) }), let first = timely.first {
                return "\(DispatchPlan.clock(first.slot.start)) is excluded for \(name)."
            }
        }
        return prefix.isEmpty ? "The remaining tasks cannot all fit in order." : "These commitments leave too little time for the rest."
    }

    private mutating func witnesses(_ prefix: [PlanB.Slot], _ state: State, wait: Bool) throws -> [PlanBOutcome] {
        var outcomes = [PlanBOutcome]()
        for (index, event) in bounds.events.enumerated() {
            let tail = try ifKnown(state, index, wait: wait)
            let problem = tail == nil ? reason(state, index, prefix, wait: wait) : nil
            outcomes.append(.init(event: event, schedule: tail.map { prefix + $0 }, reason: problem))
        }
        return outcomes
    }

    mutating func run() throws -> PlanBReport {
        var options = [PlanBOption]()
        var known = [PlanBOutcome]()
        var incomplete = false
        do {
            try visit()
            let initial = State(done: 0, cursor: bounds.plan.start, worlds: bounds.initiallyPossible)
            known = try witnesses(bounds.fixed, initial, wait: false)
            let wait = try witnesses(bounds.fixed, initial, wait: true)
            if !bounds.fixed.isEmpty || wait.contains(where: { $0.schedule != nil }) {
                options.append(.init(prefix: bounds.fixed, outcomes: wait))
            }
            if bounds.fixed.isEmpty {
                // Preserve every distinct first task and quarter-hour. Each
                // row has one complete, best-supported prefix and its proof.
                for job in bounds.jobs.indices where ready(job, initial) {
                    for entry in bounds.eligible[job] where entry.slot.start < bounds.plan.decision {
                        let state = after(job, entry, initial)
                        guard state.worlds != 0 else { continue }
                        let choice = try best(state)
                        guard choice.count > 0 else { continue }
                        let prefix = [entry.slot] + choice.prefix
                        let evidence = try witnesses(prefix, choice.end, wait: true)
                        options.append(.init(prefix: prefix, outcomes: evidence))
                    }
                }
            }
        } catch Stop.budget {
            incomplete = true
        }
        options.sort { a, b in
            if a.count != b.count { return a.count > b.count }
            let left = a.prefix.first?.start ?? 1440
            let right = b.prefix.first?.start ?? 1440
            if left != right { return left < right }
            return a.prefix.count < b.prefix.count
        }
        return .init(titles: names, options: options, known: known, incomplete: incomplete, explored: explored)
    }
}
