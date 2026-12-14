import Foundation

public struct ErrandIssue: Sendable, Equatable {
    public enum Kind: Sendable {
        case missingEstimate, closed, waiting, lateReturn, busy, workHours, clockChange
    }
    public let kind: Kind
    public let message: String
    public let stop: UUID?
    public let overBy: Int?

    init(kind: Kind, message: String, stop: UUID? = nil, overBy: Int? = nil) {
        self.kind = kind
        self.message = message
        self.stop = stop
        self.overBy = overBy
    }
}

public struct ErrandReport: Sendable, Equatable {
    public let best: ErrandRoute?
    public let alternate: ErrandRoute?
    public let shorter: ErrandRoute?
    public let feasibleCount: Int
    public let issues: [ErrandIssue]
    public let missingLegs: Int
    /// Earliest known complete return when only the finish deadline
    /// prevents a route. Suggestions are never eligible for reservation.
    public let suggestedFinish: Int?
    public var routes: [ErrandRoute] { [best, alternate, shorter].compactMap { $0 } }
}

extension DispatchPlan {
    /// Evaluate only complete trips with a known estimate for every leg.
    /// Starting earlier in an open window cannot make a later stop worse.
    /// For a fixed order and departure, earliest service also minimizes
    /// total waiting, including a shop that reopens after lunch.
    public func solve(tasks: [WorkItem] = [], calendarBlocks: [WorkItem] = [], hours: WorkHours? = nil,
                      planner: Planner = Planner(), now: Date? = nil,
                      delay: ErrandDelay? = nil, locked: [UUID] = []) throws -> ErrandReport {
        try validate()
        let ids = Set(stops.map(\.id))
        guard Set(locked).count == locked.count, Set(locked).isSubset(of: ids),
              (0...720).contains(delay?.minutes ?? 0), delay?.stop.map(ids.contains) ?? true else {
            throw DaymarkError("Check the visited stops and use a delay of up to 720 minutes.")
        }
        if let delay, !locked.isEmpty, delay.stop == nil || locked.contains(where: { $0 == delay.stop }) {
            throw DaymarkError("Apply a delay to an upcoming stop. Completed visits stay fixed.")
        }
        let departure = leave + (delay?.stop == nil ? (delay?.minutes ?? 0) : 0)
        guard departure < 1440 else { throw DaymarkError("That delay pushes departure past midnight.") }
        let constraints = try ErrandConstraints(self, tasks: tasks, calendarBlocks: calendarBlocks, hours: hours,
                                               planner: planner, now: now, leave: departure)
        var search = ErrandSearch(plan: self, constraints: constraints, leave: departure, delay: delay, locked: locked)
        return try search.report()
    }
}

private struct ErrandSearch {
    let plan: DispatchPlan
    let constraints: ErrandConstraints
    let leave: Int
    let delay: ErrandDelay?
    let locked: [UUID]
    let estimates: [ErrandTravel.Pair: Int]
    var issues = [(depth: Int, issue: ErrandIssue)]()
    var missing = Set<ErrandTravel.Pair>()
    var count = 0
    var earliestLate: Int?
    var routes = [ErrandRoute]()
    var quickest = [Int: ErrandRoute]()

    init(plan: DispatchPlan, constraints: ErrandConstraints, leave: Int, delay: ErrandDelay?, locked: [UUID]) {
        self.plan = plan
        self.constraints = constraints
        self.leave = leave
        self.delay = delay
        self.locked = locked
        estimates = Dictionary(uniqueKeysWithValues: plan.travel.map { ($0.pair, $0.minutes) })
    }

    mutating func report() throws -> ErrandReport {
        if constraints.bound <= leave {
            fail(constraints.limit, depth: 0)
        } else {
            try visit(mask: 0, at: leave, visits: [], waiting: 0)
        }
        let best = routes.first
        let alternate = routes.dropFirst().first
        let shorter = quickest.values.filter {
            $0.visits.count < (best?.visits.count ?? 0) && $0.finish < (best?.finish ?? 0)
        }.min { a, b in
            a.finish == b.finish ? a.visits.count > b.visits.count : a.finish < b.finish
        }
        if best?.visits.count == plan.stops.count { issues.removeAll() }
        if best == nil, let earliestLate, let due = plan.due {
            let more = earliestLate - due
            let note = "The earliest known finish is \(DispatchPlan.clock(earliestLate)), \(more) min after your deadline."
            issues = [(0, .init(kind: .lateReturn, message: note, overBy: more))]
        }
        if best == nil && issues.isEmpty {
            throw DaymarkError("A visited stop cannot precede its prerequisite. Check the locked order.")
        }
        return .init(best: best, alternate: alternate, shorter: shorter,
                     feasibleCount: count, issues: issues.map(\.issue), missingLegs: missing.count,
                     suggestedFinish: best == nil ? earliestLate : nil)
    }

    // Show the most useful failures first. Prefer routes that made it
    // further and, among comparable misses, the smallest overrun.
    mutating func fail(_ issue: ErrandIssue, depth: Int) {
        let candidate = (depth, issue)
        let better: ((Int, ErrandIssue), (Int, ErrandIssue)) -> Bool = { a, b in
            if a.0 != b.0 { return a.0 > b.0 }
            return (a.1.overBy ?? Int.max) < (b.1.overBy ?? Int.max)
        }
        if let duplicate = issues.firstIndex(where: { $0.issue.kind == issue.kind && $0.issue.stop == issue.stop }) {
            if let over = issue.overBy, let previous = issues[duplicate].issue.overBy {
                guard over < previous else { return }
            } else if !better(candidate, issues[duplicate]) { return }
            issues.remove(at: duplicate)
        }
        let position = issues.firstIndex { better(candidate, $0) } ?? issues.endIndex
        if position < 3 {
            issues.insert(candidate, at: position)
            if issues.count > 3 { issues.removeLast() }
        }
    }

    mutating func leg(_ from: UUID?, _ to: UUID?, depth: Int) -> (minutes: Int, usesDefault: Bool)? {
        let pair = ErrandTravel.Pair(from: from, to: to)
        if let exact = estimates[pair] { return (exact, false) }
        if let fallback = plan.defaultTravel { return (fallback, true) }
        let a = from.flatMap(plan.stop)?.place ?? plan.origin
        let b = to.flatMap(plan.stop)?.place ?? plan.finish
        missing.insert(pair)
        fail(.init(kind: .missingEstimate, message: "Add travel time from \(a) to \(b) or set a default.",
                   stop: to), depth: depth)
        return nil
    }

    mutating func rank(_ route: ErrandRoute) {
        count += 1
        let size = route.visits.count
        func earlier(_ a: ErrandRoute, _ b: ErrandRoute) -> Bool {
            if a.finish != b.finish { return a.finish < b.finish }
            if a.travel != b.travel { return a.travel < b.travel }
            return a.defaults < b.defaults
        }
        if let other = quickest[size] {
            if earlier(route, other) { quickest[size] = route }
        } else {
            quickest[size] = route
        }
        if let previous = routes.first {
            if size < previous.visits.count { return }
            if size > previous.visits.count { routes.removeAll() }
        }
        let place = routes.firstIndex { earlier(route, $0) } ?? routes.endIndex
        if place < 2 {
            routes.insert(route, at: place)
            if routes.count > 2 { routes.removeLast() }
        }
    }

    mutating func late(_ finish: Int, depth: Int) {
        let limit = constraints.limit
        if limit.kind == .lateReturn {
            let over = finish - constraints.bound
            fail(.init(kind: .lateReturn, message: "\(limit.message) This order runs at least \(over) min over.",
                       overBy: over), depth: depth)
        } else {
            fail(limit, depth: depth)
        }
    }

    mutating func visit(mask: Int, at minute: Int, visits: [ErrandVisit], waiting: Int) throws {
        try Task.checkCancellation()
        let last = visits.last?.id
        let depth = visits.count
        let order = constraints.order
        // Even a valid return does not end the search. Try all the extra
        // stops a person marked optional, with their own return estimates.
        if depth >= locked.count, order.required & ~mask == 0, let back = leg(last, nil, depth: depth) {
            let finish = minute + back.minutes
            if finish > constraints.bound {
                late(finish, depth: depth)
            } else if let due = plan.due, finish > due {
                earliestLate = min(earliestLate ?? finish, finish)
            } else {
                let skipped = plan.stops.indices.filter { mask & (1 << $0) == 0 }.map { plan.stops[$0].id }
                rank(.init(visits: visits, skipped: skipped, returnTravel: back.minutes, usesDefault: back.usesDefault,
                           leave: leave, finish: finish, margin: plan.due.map { $0 - finish }))
            }
        }
        for i in plan.stops.indices {
            let bit = 1 << i
            guard mask & bit == 0, order.requires[i] & ~mask == 0 else { continue }
            let stop = plan.stops[i]
            if depth < locked.count && locked[depth] != stop.id { continue }
            guard let leg = leg(last, stop.id, depth: depth) else { continue }
            let arrival = minute + leg.minutes
            let length = stop.service + (delay?.stop == stop.id ? (delay?.minutes ?? 0) : 0)
            let windows = constraints.stopWindows[i]
            guard let window = windows.first(where: { max($0.opens, arrival) + length <= $0.closes }) else {
                let missed = windows.map { max($0.opens, arrival) + length - $0.closes }.min() ?? length
                let message = arrival >= 1440 ? "You reach \(stop.place) after midnight."
                    : "\(stop.place) needs \(length) min together. Arriving at \(DispatchPlan.clock(arrival)) leaves a shortfall of \(missed) min."
                fail(.init(kind: .closed, message: message, stop: stop.id, overBy: missed), depth: depth)
                continue
            }
            let start = max(arrival, window.opens)
            let end = start + length
            guard end <= constraints.bound else { late(end, depth: depth); continue }
            let waited = waiting + start - arrival
            if let allowance = plan.waitLimit, waited > allowance {
                fail(.init(kind: .waiting, message: "Waiting at \(stop.place) brings the total to \(waited) min. The limit is \(allowance) min.",
                           stop: stop.id, overBy: waited - allowance), depth: depth)
                continue
            }
            let visit = ErrandVisit(id: stop.id, travel: leg.minutes, usesDefault: leg.usesDefault,
                                    arrival: arrival, start: start, end: end, window: window)
            try self.visit(mask: mask | bit, at: end, visits: visits + [visit], waiting: waited)
        }
    }
}
