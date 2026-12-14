import Foundation

/// Pre-compute small masks once. Six stops give at most 720 full orders,
/// and at most 1,956 nonempty prefixes without any pruning.
struct ErrandOrder {
    let stops: [ErrandStop]
    let requires: [Int]
    let required: Int

    init(stops: [ErrandStop], prerequisites: [UUID: Set<UUID>]) {
        self.stops = stops
        let positions = Dictionary(uniqueKeysWithValues: stops.enumerated().map { ($1.id, 1 << $0) })
        requires = stops.map { stop in
            var mask = stop.after.flatMap { positions[$0] } ?? 0
            for id in prerequisites[stop.id] ?? [] { mask |= positions[id] ?? 0 }
            return mask
        }
        required = stops.indices.reduce(0) { stops[$1].optional ? $0 : $0 | (1 << $1) }
    }
    func check() throws {
        var done = 0
        for _ in stops {
            guard let next = stops.indices.first(where: { done & (1 << $0) == 0 && requires[$0] & ~done == 0 }) else {
                throw DaymarkError("The visit order contains a loop. Check stop order and linked prerequisites.")
            }
            done |= 1 << next
        }
    }
}

extension DispatchPlan {
    public static func clock(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }
}

/// Planner has a single lane per civil minute. Avoid authorizing a journey
/// through skipped or repeated minutes. Other journeys on the same day work.
struct ErrandClock {
    let unsafe: Set<Int>
    init(day: Date, planner: Planner) {
        let start = planner.calendar.startOfDay(for: day)
        let end = planner.addingDays(1, to: start)
        if end.timeIntervalSince(start) == 86_400, planner.minute(of: start) == 0 {
            unsafe = []
            return
        }
        var count = [Int](repeating: 0, count: 1440)
        var cursor = start
        while cursor < end {
            let minute = planner.minute(of: cursor)
            if count.indices.contains(minute) { count[minute] += 1 }
            cursor.addTimeInterval(60)
        }
        unsafe = Set(count.indices.filter { count[$0] != 1 })
    }
    func check(_ minute: Int) throws {
        if unsafe.contains(minute) {
            throw DaymarkError("\(DispatchPlan.clock(minute)) is skipped or repeated when the clock changes. Choose an unambiguous time.")
        }
    }
}

/// Only local dates, minute bounds and IDs enter these checks. No Calendar
/// titles, original event IDs or locations enter Dispatch data.
struct ErrandConstraints {
    let order: ErrandOrder
    let stopWindows: [[ErrandWindow]]
    let bound: Int
    let limit: ErrandIssue
    let clock: ErrandClock

    init(_ plan: DispatchPlan, tasks: [WorkItem], calendarBlocks: [WorkItem], hours: WorkHours?,
         planner: Planner, now: Date?, leave: Int) throws {
        guard calendarBlocks.allSatisfy({ CalendarBusySpan.isBlock($0.id) && $0.day != nil && $0.minute != nil }) else {
            throw DaymarkError("Calendar availability is incomplete. Refresh the selected day.")
        }
        let day = planner.calendar.startOfDay(for: plan.day)
        let clock = ErrandClock(day: day, planner: planner)
        try clock.check(leave)
        if let due = plan.due { try clock.check(due) }
        for stop in plan.stops {
            for window in stop.windows {
                if window.opens != 0 { try clock.check(window.opens) }
                if window.closes != 1440 { try clock.check(window.closes) }
            }
        }
        self.clock = clock
        // A missed return deadline can be reviewed. Busy intervals, day
        // boundaries and breaks are hard limits even for that suggestion.
        var latest = 1440
        var limiting = ErrandIssue(kind: .lateReturn, message: "Complete the trip before midnight.")
        if let blocked = clock.unsafe.filter({ $0 > leave }).min(), blocked <= latest {
            latest = blocked - 1
            limiting = .init(kind: .clockChange, message: "This trip crosses a clock change. Leave after the skipped or repeated hour.")
        }
        if let hours, hours.enabled, plan.useWorkHours {
            if let issue = hours.issue { throw DaymarkError(issue) }
            let workDay = hours.hours(on: day, calendar: planner.calendar)
            guard let open = workDay.intervals.first(where: { $0.contains(leave) }) else {
                throw DaymarkError("Departure is outside working hours or during a break. Edit the departure or turn off working hours for this trip.")
            }
            if open.upperBound < latest {
                latest = open.upperBound
                limiting = .init(kind: .workHours, message: "Working time ends or a break begins at \(DispatchPlan.clock(latest)).")
            }
        }
        // The person is away for the whole interval. A meeting inside a
        // waiting period is still a conflict, even if every service fits.
        let blocks = planner.day(day, tasks: tasks + calendarBlocks).blocks
        if let busy = blocks.first(where: { $0.end > leave }), busy.start < latest {
            latest = busy.start
            limiting = .init(kind: .busy,
                             message: "Already booked from \(DispatchPlan.clock(busy.start)) to \(DispatchPlan.clock(busy.end)). Try leaving after that block.")
        }
        bound = latest
        limit = limiting

        let linked = Dictionary(uniqueKeysWithValues: plan.stops.compactMap { row -> (UUID, UUID)? in
            guard let id = row.taskID else { return nil }
            return (id, row.id)
        })
        let graph = linked.isEmpty ? nil : TaskDependencies(tasks)
        var prerequisites = [UUID: Set<UUID>]()
        var windows = [[ErrandWindow]]()
        for stop in plan.stops {
            guard let taskID = stop.taskID, let graph else { windows.append(stop.windows); continue }
            guard let task = graph.items[taskID], !CalendarBusySpan.isBlock(task.id), !task.isDone,
                  task.progress != .hold, task.minute == nil, task.repetition == .never,
                  task.day == nil || task.belongs(to: day, calendar: planner.calendar) else {
                throw DaymarkError("Choose an open, flexible task at \(stop.place) for this day or unlink the current task.")
            }
            guard task.duration == stop.service else {
                throw DaymarkError("The estimate at \(stop.place) changed. Select the task again to use its current duration.")
            }
            if let deadline = task.deadline, planner.calendar.startOfDay(for: deadline) < day {
                throw DaymarkError("The deadline for the task at \(stop.place) falls before this trip.")
            }
            // Prerequisites also on this trip become hard order edges.
            // The remaining links use Planner's existing temporal rules.
            var external = task
            external.waitsFor = task.waitsFor.filter { linked[$0] == nil }
            prerequisites[stop.id] = Set(task.waitsFor.compactMap { linked[$0] })
            let dependency = graph.window(for: external, planner: planner, now: now)
            if dependency.problem != nil {
                throw DaymarkError("Schedule or finish the prerequisites for \(stop.place) first.")
            }
            let valid = stop.windows.compactMap { window -> ErrandWindow? in
                guard let range = dependency.clipped(window.opens..<window.closes, on: day) else { return nil }
                return .init(range.lowerBound, range.upperBound)
            }
            guard !valid.isEmpty else {
                throw DaymarkError("The task dependencies at \(stop.place) leave no time during opening hours.")
            }
            windows.append(valid)
        }
        order = ErrandOrder(stops: plan.stops, prerequisites: prerequisites)
        try order.check()
        stopWindows = windows
    }
}
