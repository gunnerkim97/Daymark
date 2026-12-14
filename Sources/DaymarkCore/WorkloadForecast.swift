import Foundation

/// A read-only projection of work already dated, due in the window, or needed
/// to unblock it. Reuse the planner so calendar overlays, civil days, breaks,
/// dependency order and gaps follow exactly the same rules as a real plan.
public struct WorkloadForecast: Sendable {
    public struct Day: Identifiable, Sendable {
        public var id: Date { initial.date }
        public let initial: WorkHoursCapacity
        public let projected: WorkHoursCapacity
        public let schedule: PlannerDay
        public let proposals: [PlannerChange]
        public var committed: Int { initial.busyMinutes }
        public var suggested: Int { max(0, initial.openMinutes - projected.openMinutes) }
        public var available: Int { projected.openMinutes }
        /// A new block must start on a quarter hour, though its end can be exact.
        public var longest: Int {
            projected.slots.reduce(0) { max($0, $1.upperBound - (($1.lowerBound + 14) / 15) * 15) }
        }
    }

    public struct Concern: Identifiable, Sendable {
        public var id: UUID { task.id }
        public let task: WorkItem
        public let kind: Kind
        public let reason: String

        public enum Kind: String, CaseIterable, Sendable {
            case noSlot, held, missed, late, conflict, dependency
            public var label: String {
                switch self {
                case .noSlot: "No slot"
                case .held: "On hold"
                case .missed: "Past plan"
                case .late: "Deadline"
                case .conflict: "Overlap"
                case .dependency: "Waiting"
                }
            }
        }
    }

    public let request: PlannerRequest
    public let days: [Day]
    public let concerns: [Concern]
    public let unscheduledCount: Int
    private let planner: Planner
    public var openMinutes: Int { days.reduce(0) { $0 + $1.available } }
    public var suggestedMinutes: Int { days.reduce(0) { $0 + $1.suggested } }
    public var committedMinutes: Int { days.reduce(0) { $0 + $1.committed } }
    public var proposalCount: Int { days.reduce(0) { $0 + $1.proposals.count } }

    public init(tasks: [WorkItem], request source: PlannerRequest, planner: Planner = Planner()) throws {
        guard source.valid else { throw DaymarkError("Choose a valid forecast period and working hours.") }
        let first = planner.calendar.startOfDay(for: source.day)
        let last = planner.addingDays(source.days, to: first)
        let graph = TaskDependencies(tasks)
        guard graph.items.count == tasks.count else { throw DaymarkError("Some tasks were supplied twice.") }

        // A blank inbox task stays out of the forecast unless it is required by
        // a commitment. Pull in those prerequisites, including indirect ones.
        var included = Set<UUID>()
        var stack = tasks.filter { task in
            guard !task.isDone, !CalendarBusySpan.isBlock(task.id) else { return false }
            let assigned = task.day.map { $0 >= first && $0 < last } ?? false
            return assigned || (task.deadline.map { $0 < last } ?? false)
        }
        while let task = stack.popLast() {
            guard !task.isDone, included.insert(task.id).inserted else { continue }
            stack.append(contentsOf: task.waitsFor.compactMap { graph.items[$0] })
        }
        var request = source
        request.day = first
        request.includeBacklog = true
        request.excluded = Set(tasks.lazy.filter { !included.contains($0.id) && $0.day == nil }.map(\.id))
        unscheduledCount = tasks.reduce(0) {
            $0 + (!$1.isDone && $1.day == nil && $1.deadline == nil && !included.contains($1.id) ? 1 : 0)
        }
        try Task.checkCancellation()
        let plan = planner.preview(tasks: tasks, request: request)
        let original = planner.capacities(tasks: tasks, request: request)
        let simulated = Dictionary(uniqueKeysWithValues: plan.changes.map { ($0.id, $0.after) })
        let after = simulated.isEmpty ? original :
            planner.capacities(tasks: tasks.map { simulated[$0.id] ?? $0 }, request: request)
        let booked = planner.days(starting: first, count: source.days, tasks: tasks)
        let placements = Dictionary(grouping: plan.changes) { $0.after.day ?? first }
        try Task.checkCancellation()
        guard original.count == source.days, after.count == original.count else {
            throw DaymarkError("Check the dates and working hours.")
        }
        days = original.indices.map { i in
            Day(initial: original[i], projected: after[i], schedule: booked[i],
                proposals: placements[original[i].date] ?? [])
        }
        let skipped = Dictionary(uniqueKeysWithValues: plan.deferred.map { ($0.id, $0.reason) })
        let overlaps = Set(booked.flatMap { $0.blocks.filter(\.hasConflict).map(\.id) })
        let today = planner.calendar.startOfDay(for: request.now)
        func alreadyEnded(_ task: WorkItem) -> Bool {
            guard let day = task.day, let start = task.minute else { return false }
            let end = start + max(1, min(1440, task.duration))
            let date = planner.addingDays(end / 1440, to: day)
            return date < today || (date == today && end % 1440 <= planner.minute(of: request.now))
        }
        var problems = [Concern]()
        for task in tasks where !task.isDone && !CalendarBusySpan.isBlock(task.id) &&
            (included.contains(task.id) || overlaps.contains(task.id)) {
            func warn(_ kind: Concern.Kind, _ why: String) {
                problems.append(.init(task: task, kind: kind, reason: why))
            }
            if let deadline = task.deadline, deadline < today {
                warn(.late, "The deadline has passed.")
            } else if planner.isLate(task) {
                warn(.late, "The plan finishes after the deadline.")
            } else if task.progress == .hold {
                warn(.held, task.minute == nil ? "Automatic planning skips work on hold." : "The time block is still reserved.")
            } else if let reason = skipped[task.id] {
                warn(graph.blocked(task) ? .dependency : .noSlot, reason)
            } else if overlaps.contains(task.id) {
                warn(.conflict, "The time block overlaps another booking.")
            } else if let day = task.day, day < today, task.minute == nil {
                warn(.missed, "This unfinished work was assigned to an earlier day.")
            } else if alreadyEnded(task) {
                warn(.missed, "Its scheduled block ended with the task still open.")
            } else if task.minute != nil, graph.blocked(task) {
                let bounds = graph.window(for: task, planner: planner, assignments: simulated, now: request.now)
                if let reason = bounds.problem ?? bounds.conflict { warn(.dependency, reason) }
            }
        }
        concerns = problems.sorted { Planner.order($0.task, $1.task) }
        self.request = request
        self.planner = planner
    }

    public struct Opening: Equatable, Sendable {
        public let day: Date
        public let minute: Int
    }
    public struct Trial: Sendable {
        public let minutes: Int
        public let deadline: Date
        public let first: Opening?
        public let later: Opening?
        public let longest: Int
        public let total: Int
    }

    /// Keep all existing and hypothetical placements in place. Do not turn an
    /// aggregate number of available minutes into a promise of a continuous slot.
    public func trial(minutes: Int, through deadline: Date) throws -> Trial {
        guard (1...1440).contains(minutes) else { throw DaymarkError("Choose a duration between 1 minute and 24 hours.") }
        let limit = planner.calendar.startOfDay(for: deadline)
        guard days.contains(where: { $0.id == limit }) else { throw DaymarkError("Choose a deadline inside the forecast.") }
        var first: Opening?
        var later: Opening?
        var total = 0, longest = 0
        for day in days {
            if day.id <= limit {
                total += day.available
                longest = max(longest, day.longest)
            }
            guard let minute = day.projected.firstOpening(duration: minutes) else { continue }
            let slot = Opening(day: day.id, minute: minute)
            if day.id <= limit {
                if first == nil { first = slot }
            } else if later == nil && first == nil { later = slot }
        }
        return Trial(minutes: minutes, deadline: limit, first: first, later: later, longest: longest, total: total)
    }
}
