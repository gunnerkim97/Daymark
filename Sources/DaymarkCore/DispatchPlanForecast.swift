import Foundation

extension DispatchPlan {
    /// Rebuild an approved trip in memory for a what-if calculation. Exclude
    /// exactly its own reserved intervals. A moved or missing block cannot
    /// silently free time for an alternative ordering.
    public func simulate(_ delay: ErrandDelay, tasks: [WorkItem], calendarBlocks: [WorkItem] = [],
                         hours: WorkHours? = nil, planner: Planner = Planner(), now: Date? = nil) throws -> ErrandReport {
        guard let booking else {
            return try solve(tasks: tasks, calendarBlocks: calendarBlocks, hours: hours, planner: planner, now: now, delay: delay)
        }
        let byID = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard booking.matches(day: day, tasks: byID, calendar: planner.calendar),
              (0...booking.route.visits.count).contains(booking.visited) else {
            throw DaymarkError("A reserved time changed. Check the trip in Planner before trying a delay.")
        }
        let locked = Array(booking.route.order.prefix(booking.visited))
        let placements = Set(booking.blocks.map(\.id))
        let created = Set(booking.blocks.filter(\.created).map(\.id))
        let restored = tasks.compactMap { row -> WorkItem? in
            if created.contains(row.id) { return nil }
            guard placements.contains(row.id) else { return row }
            var task = row
            task.minute = nil
            return task
        }
        var trial = self
        for index in trial.stops.indices {
            let stop = trial.stops[index]
            if locked.contains(stop.id), let id = stop.taskID, byID[id]?.isDone == true {
                trial.stops[index].taskID = nil
            }
        }
        let preview = try trial.solve(tasks: restored, calendarBlocks: calendarBlocks, hours: hours,
                                      planner: planner, delay: delay, locked: locked)
        let expected = booking.route.visits.prefix(booking.visited)
        guard preview.routes.allSatisfy({ Array($0.visits.prefix(booking.visited)) == Array(expected) }) else {
            throw DaymarkError("An earlier visit changed. Keep the original itinerary and check Planner.")
        }
        return preview
    }

    public func hasNewConflict(tasks: [WorkItem], calendarBlocks: [WorkItem], planner: Planner = Planner()) -> Bool {
        guard let booking, booking.route.finish > booking.route.leave else { return false }
        let reserved = Set(booking.blocks.map(\.id))
        let span = booking.route.leave..<booking.route.finish
        return planner.day(day, tasks: tasks + calendarBlocks).blocks.contains { row in
            !reserved.contains(row.id) && span.overlaps(row.start..<row.end)
        }
    }
}
