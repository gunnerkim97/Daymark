import Foundation

/// The durable receipt contains no task titles and no calendar data.
/// Row versions are checked even if another client restored the same values.
public struct ErrandBooking: Codable, Sendable, Equatable {
    public struct Block: Identifiable, Codable, Sendable, Equatable {
        public let id: UUID
        public let start: Int
        public let end: Int
        public let created: Bool
        let sequence: Int64
        let wasUndated: Bool
    }

    public let route: ErrandRoute
    public let blocks: [Block]
    public internal(set) var visited = 0
    public var next: ErrandVisit? { route.visits.indices.contains(visited) ? route.visits[visited] : nil }

    public func matches(day: Date, tasks: [UUID: WorkItem], calendar: Calendar = .current) -> Bool {
        blocks.allSatisfy { block in
            guard let item = tasks[block.id] else { return false }
            return item.belongs(to: day, calendar: calendar) && item.minute == block.start && item.duration == block.end - block.start
        }
    }
}

public struct ErrandReview: Sendable, Equatable {
    public struct Block: Identifiable, Equatable, Sendable {
        public var id: Int { start }
        public let start: Int
        public let end: Int
        public let existing: WorkItem?
        public var title: String { existing?.title ?? Self.generic }
        static let generic = "Time away"
    }
    public let plan: DispatchPlan
    public let route: ErrandRoute
    public let blocks: [Block]
    let zone: TimeZone
    let planVersion: Int64
    let taskVersions: [UUID: Int64]
    let hours: WorkHours?
    let busy: [ErrandWindow]

    /// Partition one continuous interval. Existing tasks own just their
    /// service minutes. Merge all adjacent unassigned minutes into a single
    /// generic block, including any unlinked stop, waiting and travel.
    static func partition(_ plan: DispatchPlan, route: ErrandRoute, tasks: [UUID: WorkItem]) throws -> [Block] {
        var result = [Block]()
        var cursor = route.leave
        for visit in route.visits {
            guard let stop = plan.stop(visit.id) else { throw DaymarkError("A stop changed. Review the trip again.") }
            if let id = stop.taskID {
                guard let task = tasks[id], task.duration == visit.service, cursor <= visit.start else {
                    throw DaymarkError("A linked task changed. Review the trip again.")
                }
                if cursor < visit.start { result.append(.init(start: cursor, end: visit.start, existing: nil)) }
                result.append(.init(start: visit.start, end: visit.end, existing: task))
                cursor = visit.end
            }
        }
        if cursor < route.finish { result.append(.init(start: cursor, end: route.finish, existing: nil)) }
        guard !result.isEmpty, result.allSatisfy({ $0.start >= 0 && $0.start < $0.end && $0.end <= 1440 }),
              result.reduce(0, { $0 + $1.end - $1.start }) == route.duration else {
            throw DaymarkError("Check the departure and return before reserving this trip.")
        }
        return result
    }
}

private struct ErrandPreferences: Record {
    static let kind = "preferences"
    let id: UUID
    let disabled: Set<String>
}

public struct ErrandService: Sendable {
    private let database: Database
    public init(database: Database) { self.database = database }

    private var changed: DaymarkError {
        DaymarkError("This trip changed. Open the latest version and review it again.")
    }

    private func requireAccess(planning: Bool = false, tasks: Bool = false) throws {
        let disabled = try database.all(ErrandPreferences.self, limit: 1).first?.disabled ?? []
        guard !disabled.contains("dispatch") else { throw DaymarkError("Turn on Dispatch in Settings.") }
        if (tasks || planning) && disabled.contains("tasks") { throw DaymarkError("Enable Tasks to use linked stops.") }
        if planning && disabled.contains("planner") { throw DaymarkError("Enable Planner to reserve the trip.") }
    }

    private func check(_ expected: DispatchPlan) throws {
        guard try database.get(DispatchPlan.self, id: expected.id) == expected else { throw changed }
    }

    private func write(_ value: DispatchPlan) throws -> DispatchPlan {
        var next = value
        next.revision = UUID()
        try database.save(next)
        return next
    }

    @discardableResult
    public func save(_ plan: DispatchPlan, replacing original: DispatchPlan? = nil) throws -> DispatchPlan {
        try plan.validate()
        return try database.transaction {
            try requireAccess(tasks: plan.stops.contains { $0.taskID != nil })
            guard plan.booking == nil, original?.booking == nil else {
                throw DaymarkError("Release the reservation before editing the trip.")
            }
            if let original {
                guard original.id == plan.id else { throw changed }
                try check(original)
            } else if try database.get(DispatchPlan.self, id: plan.id) != nil { throw changed }
            for stop in plan.stops {
                guard let id = stop.taskID else { continue }
                guard let task = try database.get(WorkItem.self, id: id),
                      task.minute == nil, task.duration == stop.service, !task.isDone,
                      task.repetition == .never, task.progress != .hold,
                      task.day == nil || task.belongs(to: plan.day) else {
                    throw DaymarkError("Select a current flexible task at \(stop.place) or remove its link.")
                }
            }
            return try write(plan)
        }
    }

    /// Removing a trip never removes WorkItems. Release is a distinct,
    /// version checked operation, with its own review in the desktop app.
    public func remove(_ plan: DispatchPlan) throws {
        try database.transaction {
            try requireAccess()
            try check(plan)
            try database.delete(DispatchPlan.self, id: plan.id)
        }
    }

    @discardableResult
    public func share(_ allow: Bool, plan: DispatchPlan) throws -> DispatchPlan {
        try database.transaction {
            try requireAccess()
            try check(plan)
            var value = plan
            value.shareCounts = allow
            return try write(value)
        }
    }

    public struct Counts: Codable, Sendable, Equatable {
        public let trips: Int
        public let reserved: Int
        public let visitsLeft: Int
    }

    public func counts() throws -> Counts {
        try database.transaction {
            try requireAccess()
            let plans = try database.all(DispatchPlan.self).filter(\.shareCounts)
            let bookings = plans.compactMap(\.booking)
            return Counts(trips: plans.count, reserved: bookings.count,
                          visitsLeft: bookings.reduce(0) { $0 + $1.route.visits.dropFirst(max(0, $1.visited)).count })
        }
    }

    @discardableResult
    public func mark(_ plan: DispatchPlan, visit: UUID, done: Bool) throws -> DispatchPlan {
        try database.transaction {
            try requireAccess()
            try check(plan)
            var value = plan
            guard var booking = plan.booking, (0...booking.route.visits.count).contains(booking.visited) else { throw changed }
            let index = done ? booking.visited : booking.visited - 1
            guard booking.route.visits.indices.contains(index), booking.route.visits[index].id == visit else {
                throw DaymarkError("Update the next stop or undo the most recent visit.")
            }
            booking.visited += done ? 1 : -1
            value.booking = booking
            return try write(value)
        }
    }

    public func review(_ plan: DispatchPlan, route: ErrandRoute, calendarBlocks: [WorkItem] = [],
                       planner: Planner = Planner(), now: Date = Date()) throws -> ErrandReview {
        try database.transaction {
            try inspect(plan, route: route, calendarBlocks: calendarBlocks, planner: planner, now: now)
        }
    }

    private func inspect(_ plan: DispatchPlan, route: ErrandRoute, calendarBlocks: [WorkItem],
                         planner: Planner, now: Date) throws -> ErrandReview {
        try requireAccess(planning: true)
        try check(plan)
        guard plan.booking == nil, let version = try database.proposalSequence(DispatchPlan.self, id: plan.id) else { throw changed }
        guard let start = planner.date(on: plan.day, minute: plan.leave), now <= start else {
            throw DaymarkError("The departure time has passed. Choose a later time.")
        }
        let tasks = try database.all(WorkItem.self)
        let hours = try WorkHours.active(in: database)
        let report = try plan.solve(tasks: tasks, calendarBlocks: calendarBlocks, hours: hours, planner: planner, now: now)
        guard report.routes.contains(route) else { throw changed }
        let linked = Set(plan.stops.compactMap(\.taskID))
        guard !(try database.all(ReturnWindow.self)).contains(where: { !linked.isDisjoint(with: $0.taskIDs) }) else {
            throw DaymarkError("A linked task belongs to a reserved visit. Review its schedule before reserving this trip.")
        }
        let chosen = Dictionary(uniqueKeysWithValues: tasks.filter { linked.contains($0.id) }.map { ($0.id, $0) })
        let blocks = try ErrandReview.partition(plan, route: route, tasks: chosen)
        var versions = [UUID: Int64]()
        for id in linked {
            guard let seq = try database.proposalSequence(WorkItem.self, id: id) else { throw changed }
            versions[id] = seq
        }
        let busy = planner.day(plan.day, tasks: calendarBlocks + tasks).blocks.map { ErrandWindow($0.start, $0.end) }
        return .init(plan: plan, route: route, blocks: blocks, zone: planner.calendar.timeZone,
                     planVersion: version, taskVersions: versions, hours: hours, busy: busy)
    }

    @discardableResult
    public func reserve(_ review: ErrandReview, calendarBlocks: [WorkItem] = [],
                        planner: Planner = Planner(), now: Date = Date()) throws -> DispatchPlan {
        try database.transaction {
            let fresh = try inspect(review.plan, route: review.route, calendarBlocks: calendarBlocks, planner: planner, now: now)
            guard fresh == review else { throw DaymarkError("Availability or tasks changed. Review the trip again.") }
            let day = review.plan.day
            let edits = review.blocks.compactMap { block in
                block.existing.map { PlannerChange($0, day: day, minute: block.start) }
            }
            try planner.apply(edits, to: database)
            var receipts = [ErrandBooking.Block]()
            for block in review.blocks {
                let id: UUID
                if let task = block.existing {
                    id = task.id
                } else {
                    var item = WorkItem(title: ErrandReview.Block.generic)
                    item.tags = ["dispatch"]
                    item.day = day
                    item.minute = block.start
                    item.duration = block.end - block.start
                    item.createdAt = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
                    try database.storeTask(item)
                    id = item.id
                }
                guard let sequence = try database.proposalSequence(WorkItem.self, id: id) else { throw changed }
                receipts.append(.init(id: id, start: block.start, end: block.end, created: block.existing == nil,
                                      sequence: sequence, wasUndated: block.existing?.day == nil))
            }
            var plan = review.plan
            plan.booking = .init(route: review.route, blocks: receipts)
            return try write(plan)
        }
    }

    /// A row replacement, a deleted task or an additional reference defeats
    /// release. The trip and all appointments survive a failed transaction.
    @discardableResult
    public func release(_ plan: DispatchPlan) throws -> DispatchPlan {
        try database.transaction {
            try requireAccess(planning: true)
            try check(plan)
            guard let booking = plan.booking, booking.visited == 0, !booking.blocks.isEmpty else {
                throw DaymarkError("Undo visited stops before releasing the reservation.")
            }
            var draft = plan
            draft.booking = nil
            var generated = Set<UUID>()
            var linked = [WorkItem]()
            for block in booking.blocks {
                guard let item = try database.get(WorkItem.self, id: block.id),
                      try database.proposalSequence(WorkItem.self, id: block.id) == block.sequence,
                      item.minute == block.start, item.duration == block.end - block.start,
                      item.belongs(to: plan.day), !item.isDone else {
                    throw DaymarkError("A reserved task changed. Keep your edits and adjust the times in Planner.")
                }
                if block.created {
                    guard item.title == ErrandReview.Block.generic, item.tags == ["dispatch"],
                          !plan.stops.contains(where: { $0.taskID == block.id }) else { throw changed }
                    generated.insert(item.id)
                } else {
                    guard plan.stops.contains(where: { $0.taskID == block.id }) else { throw changed }
                    var flexible = item
                    flexible.minute = nil
                    if block.wasUndated { flexible.day = nil }
                    linked.append(flexible)
                }
            }
            // Exclude the booking's own reference from the check. A rollback
            // restores this exact row if we find a new reference or edit.
            try database.delete(DispatchPlan.self, id: plan.id)
            if let last = booking.blocks.map(\.sequence).max() {
                do {
                    // Tasks were written together. Earlier rows contain each
                    // task's own ID. A new external link must follow all of them.
                    try database.checkProposalLinks(to: Set(booking.blocks.map(\.id)), after: last)
                    if !generated.isEmpty { try Triage(database: database).ensureUnlinked(generated) }
                } catch {
                    throw DaymarkError("Other records may now depend on a reserved task. Check its links in Planner.")
                }
            }
            for item in linked { try database.storeTask(item) }
            for id in generated { try database.delete(WorkItem.self, id: id) }
            return try write(draft)
        }
    }
}
