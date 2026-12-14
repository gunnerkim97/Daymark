import Foundation

/// Transient inputs. The comparison can be run on an immutable workspace
/// snapshot, away from the main thread. A booking always rebuilds the inputs.
public struct PlanBInputs: Sendable {
    let tasks: [WorkItem]
    let calendarBlocks: [WorkItem]
    let hours: WorkHours?
    private let projects: [UUID: Project]
    private let protected: Set<UUID>
    private let policy: MemoryPolicy

    public init(tasks: [WorkItem] = [], projects: [Project] = [], focus: [FocusSession] = [],
                policy: MemoryPolicy = MemoryPolicy(), hours: WorkHours? = nil, calendarBlocks: [WorkItem] = [],
                protecting: Set<UUID> = []) {
        self.tasks = tasks
        self.calendarBlocks = calendarBlocks
        self.hours = hours
        self.projects = Dictionary(projects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        protected = protecting.union(focus.filter(\.active).compactMap(\.taskID))
        self.policy = policy
    }

    init(database: Database, calendarBlocks: [WorkItem]) throws {
        self.init(tasks: try database.all(WorkItem.self), projects: try database.all(Project.self),
                  focus: try database.all(FocusSession.self), policy: try MemoryPolicy.current(database),
                  hours: try WorkHours.active(in: database), calendarBlocks: calendarBlocks,
                  protecting: Set(try database.all(ReturnWindow.self).flatMap(\.taskIDs)))
    }

    private func visible(_ task: WorkItem) -> Bool {
        guard !CalendarBusySpan.isBlock(task.id), !BeforeService.privateText(task),
              !policy.exclusions.contains(.init(task)), task.steps.allSatisfy({ MemoryScreen.allowed($0.title) }) else { return false }
        if let id = task.projectID {
            guard let project = projects[id], !project.archived, MemoryScreen.allowed(project.name),
                  !policy.exclusions.contains(.init(project)) else { return false }
        }
        return true
    }

    private func flexible(_ task: WorkItem, day: Date, calendar: Calendar) -> Bool {
        !task.isDone && task.minute == nil && task.progress != .hold && task.repetition == .never
            && task.nextID == nil && (1...1440).contains(task.duration) && !protected.contains(task.id)
            && (task.day == nil || task.belongs(to: day, calendar: calendar))
            && task.deadline.map { calendar.startOfDay(for: $0) >= calendar.startOfDay(for: day) } ?? true
            && visible(task)
    }

    public func candidates(on day: Date, calendar: Calendar = .current) -> [WorkItem] {
        tasks.filter { flexible($0, day: day, calendar: calendar) }.sorted(by: WorkItem.plannedOrder)
    }

    func titles(for plan: PlanB, planner: Planner, now: Date?) throws -> [UUID: String] {
        let index = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result = [UUID: String]()
        for (offset, job) in plan.jobs.enumerated() {
            if let receipt = (plan.reserved + plan.finalBookings).first(where: { $0.slot.id == job.id }) {
                guard let task = index[receipt.taskID], visible(task), task.progress != .hold,
                      task.belongs(to: plan.day, calendar: planner.calendar), task.minute == receipt.slot.start,
                      task.duration == job.minutes else {
                    throw DaymarkError("A reserved task changed or became unavailable. Check its time in Planner.")
                }
                if let now, plan.confirmed == nil, !task.isDone,
                   let start = planner.date(on: plan.day, minute: receipt.slot.start),
                   start.addingTimeInterval(TimeInterval(60 * task.duration)) <= now {
                    throw DaymarkError("A reserved block has ended. Mark the task done or adjust it in Planner before continuing.")
                }
                result[job.id] = task.title
            } else if let id = job.taskID {
                guard let task = index[id], flexible(task, day: plan.day, calendar: planner.calendar),
                      task.duration == job.minutes else {
                    throw DaymarkError("Task \(offset + 1) changed or is unavailable. Choose an open, untimed task for this day.")
                }
                result[job.id] = task.title
            } else {
                result[job.id] = job.title
            }
        }
        return result
    }

    public func compare(_ plan: PlanB, planner: Planner = Planner(), now: Date = Date(),
                        budget: Int = 75_000) throws -> PlanBReport {
        try plan.validate(planner: planner)
        let names = try titles(for: plan, planner: planner, now: now)
        if let event = plan.confirmed {
            let slots = (plan.reserved + plan.finalBookings).map(\.slot)
            let known = PlanBOutcome(event: event, schedule: slots, reason: nil)
            return .init(titles: names, options: [], known: [known], incomplete: false, explored: 0)
        }
        let bounds = try PlanBDomains(plan, self, planner: planner, now: now)
        var search = PlanBSearch(bounds: bounds, names: names, budget: budget)
        return try search.run()
    }
}

struct PlanBDomains {
    struct Entry {
        let slot: PlanB.Slot
        let worlds: Int
    }

    let plan: PlanB
    let fixed: [PlanB.Slot]
    let jobs: [PlanB.Job]
    let requires: [Int]
    let entries: [[Entry]]
    let eligible: [[Entry]]
    let events: [Int]
    let all: Int
    let initiallyPossible: Int

    init(_ plan: PlanB, _ inputs: PlanBInputs, planner: Planner, now: Date) throws {
        guard inputs.calendarBlocks.allSatisfy({ CalendarBusySpan.isBlock($0.id) && $0.day != nil && $0.minute != nil }) else {
            throw DaymarkError("Refresh Calendar availability for this day.")
        }
        let day = planner.calendar.startOfDay(for: plan.day)
        let request = PlannerRequest(day: day, now: now, start: plan.start, end: plan.end, gap: plan.gap, workHours: inputs.hours)
        let tasks = inputs.tasks + inputs.calendarBlocks
        guard let capacity = planner.capacities(tasks: tasks, request: request).first else {
            throw DaymarkError("Review your working hours in Planner.")
        }
        let blocks = planner.day(day, tasks: tasks).blocks
        let fixed = plan.reserved.map(\.slot)
        for receipt in plan.reserved {
            guard let block = blocks.first(where: { $0.id == receipt.taskID }), !block.hasConflict,
                  planner.hoursWarning(for: block.item, workHours: inputs.hours) == nil else {
                throw DaymarkError("A reserved time now conflicts with Planner. Check that block before continuing.")
            }
        }

        let events = plan.alternatives.sorted()
        let all = (1 << events.count) - 1
        var possible = all
        for (index, event) in events.enumerated() {
            // The confirmed appointment may already exist in Calendar. An
            // exact match still protects the interval without a second copy.
            let end = event + plan.eventDuration
            if blocks.contains(where: {
                $0.start < end && $0.end > event &&
                    (!CalendarBusySpan.isBlock($0.id) || $0.start != event || $0.end != end)
            }) || plan.busy.contains(where: { $0.start < end && $0.end > event }) {
                possible &= ~(1 << index)
            }
        }

        let clock = ErrandClock(day: day, planner: planner)
        let graph = TaskDependencies(inputs.tasks)
        let jobs = plan.jobs.filter { job in !fixed.contains(where: { $0.id == job.id }) }
        var bits = [UUID: Int]()
        for (index, job) in jobs.enumerated() {
            if let id = job.taskID { bits[id] = 1 << index }
        }
        var requires = [Int]()
        var entries = [[Entry]]()
        var eligible = [[Entry]]()
        for (index, job) in jobs.enumerated() {
            var windows = capacity.slots
            var mask = 0
            if let id = job.taskID, var task = graph.items[id] {
                for prerequisite in task.waitsFor { mask |= bits[prerequisite] ?? 0 }
                task.waitsFor.removeAll { bits[$0] != nil }
                let window = graph.window(for: task, planner: planner, now: now)
                guard window.problem == nil else {
                    throw DaymarkError("Schedule or complete the prerequisites for task \(index + 1) first.")
                }
                windows = windows.compactMap { window.clipped($0, on: day) }
            }
            requires.append(mask)
            var domain = [Entry]()
            let lower = max(plan.start, (fixed.last?.end).map { $0 + plan.gap } ?? 0)
            for start in stride(from: (lower + 14) / 15 * 15, to: plan.end, by: 15) {
                let end = start + job.minutes
                guard end <= plan.end,
                      windows.contains(where: { $0.contains(start) && end <= $0.upperBound }),
                      !clock.unsafe.contains(where: { (start...end).contains($0) }),
                      !plan.busy.contains(where: { $0.start < end + plan.gap && $0.end + plan.gap > start }) else { continue }
                var worlds = all
                for (index, event) in events.enumerated() where event < end + plan.gap && event + plan.eventDuration + plan.gap > start {
                    worlds &= ~(1 << index)
                }
                domain.append(.init(slot: .init(id: job.id, start: start, end: end), worlds: worlds))
            }
            entries.append(domain)
            eligible.append(domain.filter { $0.slot.end <= job.finishBy && !job.excluded.contains($0.slot.start) })
        }

        self.plan = plan
        self.jobs = jobs
        self.fixed = fixed
        self.requires = requires
        self.entries = entries
        self.eligible = eligible
        self.events = events
        self.all = all
        self.initiallyPossible = possible
    }
}
