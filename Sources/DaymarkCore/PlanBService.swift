import Foundation

/// A preview cannot authorize work other than the concrete slots shown.
/// The receipt excludes event text, availability, task bodies and reminders.
public struct PlanBReview: Sendable, Equatable {
    public enum Action: Sendable, Equatable {
        case reserve(PlanBOption)
        case confirm(PlanBOutcome)
    }

    public let plan: PlanB
    public let action: Action
    public let slots: [PlanB.Slot]
    public let titles: [UUID: String]
    public let reminders: [UUID: Int]
    public var matchingCalendarTimes: [Int] {
        let times: [Int]
        switch action {
        case .reserve: times = plan.alternatives
        case .confirm(let outcome): times = [outcome.event]
        }
        return times.filter { calendarBusy.contains($0..<($0 + plan.eventDuration)) }
    }
    fileprivate let planSequence: Int64
    fileprivate let tasks: [UUID: Int64]
    fileprivate let zone: TimeZone
    fileprivate let hours: WorkHours?
    fileprivate let busy: [Range<Int>]
    fileprivate let calendarBusy: [Range<Int>]
}

private struct PlanBSwitches: Record {
    static let kind = "preferences"
    let id: UUID
    let disabled: Set<String>
}

public struct PlanBService: Sendable {
    private let database: Database
    public init(database: Database) { self.database = database }

    private var changed: DaymarkError {
        DaymarkError("The plan, task or availability changed. Review the latest comparison.")
    }

    private func access(planning: Bool = false) throws {
        let disabled = try database.all(PlanBSwitches.self, limit: 1).first?.disabled ?? []
        guard !disabled.contains("planB") else { throw DaymarkError("Enable Plan B in Settings.") }
        if planning && (disabled.contains("planner") || disabled.contains("tasks")) {
            throw DaymarkError("Enable Tasks and Planner in Settings to compare or reserve time.")
        }
    }

    private func check(_ original: PlanB) throws {
        guard try database.get(PlanB.self, id: original.id) == original else { throw changed }
    }

    private func write(_ plan: PlanB) throws -> PlanB {
        var value = plan
        value.revision = UUID()
        try database.save(value)
        return value
    }

    @discardableResult
    public func save(_ draft: PlanB, replacing original: PlanB? = nil) throws -> PlanB {
        var plan = draft
        plan.day = Calendar.current.startOfDay(for: plan.day)
        plan.alternatives.sort()
        try plan.validate()
        return try database.transaction {
            try access(planning: true)
            guard !plan.booked, original?.booked != true else {
                throw DaymarkError("Release this reservation in Plan B before editing.")
            }
            if let original {
                guard original.id == plan.id else { throw changed }
                try check(original)
            } else if try database.get(PlanB.self, id: plan.id) != nil { throw changed }
            if plan.jobs.contains(where: { $0.taskID != nil }) {
                let inputs = try PlanBInputs(database: database, calendarBlocks: [])
                _ = try inputs.titles(for: plan, planner: Planner(), now: nil)
            }
            return try write(plan)
        }
    }

    @discardableResult
    public func reflect(_ plan: PlanB, response: PlanB.Reflection, now: Date = Date()) throws -> PlanB {
        try database.transaction {
            try access()
            try check(plan)
            guard plan.followUpDue(now: now) else { throw changed }
            var value = plan
            value.reflection = response
            return try write(value)
        }
    }

    /// Removal deliberately leaves ordinary Planner tasks and edits alone.
    public func remove(_ plan: PlanB) throws {
        try database.transaction {
            try access()
            try check(plan)
            try database.delete(PlanB.self, id: plan.id)
        }
    }

    public func candidates(on day: Date) throws -> [WorkItem] {
        try database.memoryRead {
            try access(planning: true)
            return try PlanBInputs(database: database, calendarBlocks: []).candidates(on: day)
        }
    }

    public func compare(_ plan: PlanB, calendarBlocks: [WorkItem] = [], planner: Planner = Planner(),
                        now: Date = Date()) throws -> PlanBReport {
        let inputs = try database.memoryRead {
            try access(planning: true)
            try check(plan)
            return try PlanBInputs(database: database, calendarBlocks: calendarBlocks)
        }
        return try inputs.compare(plan, planner: planner, now: now)
    }

    public func review(_ plan: PlanB, action: PlanBReview.Action, calendarBlocks: [WorkItem] = [],
                       planner: Planner = Planner(), now: Date = Date()) throws -> PlanBReview {
        try database.memoryRead {
            try access(planning: true)
            try check(plan)
            guard plan.confirmed == nil else { throw changed }
            let inputs = try PlanBInputs(database: database, calendarBlocks: calendarBlocks)
            let report = try inputs.compare(plan, planner: planner, now: now)
            guard !report.incomplete else { throw DaymarkError("Search incomplete. Shorten the day or remove a task.") }
            switch action {
            case .reserve(let option):
                guard plan.reserved.isEmpty, option.shared, !option.prefix.isEmpty,
                      report.options.contains(option) else { throw changed }
            case .confirm(let outcome):
                guard outcome.schedule != nil, report.known.contains(outcome) else { throw changed }
            }
            return try prepare(plan, action, inputs, planner, now)
        }
    }

    private func prepare(_ plan: PlanB, _ action: PlanBReview.Action, _ inputs: PlanBInputs,
                         _ planner: Planner, _ now: Date) throws -> PlanBReview {
        guard let sequence = try database.proposalSequence(PlanB.self, id: plan.id) else { throw changed }
        let titles = try inputs.titles(for: plan, planner: planner, now: now)
        let domain = try PlanBDomains(plan, inputs, planner: planner, now: now)
        let slots: [PlanB.Slot]
        let evidence: [PlanBOutcome]
        switch action {
        case .reserve(let option):
            guard option.outcomes.map(\.event) == domain.events else { throw changed }
            slots = option.prefix
            evidence = option.outcomes
        case .confirm(let outcome):
            slots = Array((outcome.schedule ?? []).dropFirst(plan.reserved.count))
            evidence = [outcome]
        }

        // Replaying at most three complete schedules keeps the write lock
        // independent of the search budget. Every witness must still work.
        for outcome in evidence {
            guard let world = domain.events.firstIndex(of: outcome.event),
                  domain.initiallyPossible & (1 << world) != 0,
                  let schedule = outcome.schedule, schedule.count == plan.jobs.count,
                  schedule.starts(with: domain.fixed) else { throw changed }
            if case .reserve = action {
                guard Array(schedule.prefix { $0.start < plan.decision }) == slots else { throw changed }
            }
            var done = 0, cursor = plan.start
            for slot in schedule.dropFirst(domain.fixed.count) {
                guard let job = domain.jobs.firstIndex(where: { $0.id == slot.id }),
                      done & (1 << job) == 0, domain.requires[job] & ~done == 0, slot.start >= cursor,
                      domain.eligible[job].contains(where: { $0.slot == slot && $0.worlds & (1 << world) != 0 }) else {
                    throw changed
                }
                done |= 1 << job
                cursor = slot.end + plan.gap
            }
        }

        var versions = [UUID: Int64]()
        let linked = plan.jobs.compactMap(\.taskID) + plan.reserved.map(\.taskID)
        for id in Set(linked) {
            guard let seq = try database.proposalSequence(WorkItem.self, id: id) else { throw changed }
            versions[id] = seq
        }
        var reminders = [UUID: Int]()
        for job in plan.jobs {
            if let id = job.taskID { reminders[job.id] = inputs.tasks.first { $0.id == id }?.reminder }
        }
        func times(_ source: [WorkItem]) -> [Range<Int>] {
            planner.day(plan.day, tasks: source).blocks.map { $0.start..<$0.end }
        }
        return .init(plan: plan, action: action, slots: slots, titles: titles, reminders: reminders,
                     planSequence: sequence, tasks: versions, zone: planner.calendar.timeZone,
                     hours: inputs.hours, busy: times(inputs.tasks), calendarBusy: times(inputs.calendarBlocks))
    }

    @discardableResult
    public func apply(_ review: PlanBReview, calendarBlocks: [WorkItem] = [],
                      planner: Planner = Planner(), now: Date = Date()) throws -> PlanB {
        try database.transaction {
            try access(planning: true)
            try check(review.plan)
            var plan = review.plan
            let inputs = try PlanBInputs(database: database, calendarBlocks: calendarBlocks)
            guard review.zone == planner.calendar.timeZone,
                  try prepare(plan, review.action, inputs, planner, now) == review else { throw changed }

            var edits = [PlannerChange]()
            var rows = [(slot: PlanB.Slot, task: WorkItem, created: Bool, undated: Bool)]()
            for slot in review.slots {
                guard let job = plan.jobs.first(where: { $0.id == slot.id }) else { throw changed }
                if let id = job.taskID {
                    guard let task = inputs.tasks.first(where: { $0.id == id }) else { throw changed }
                    edits.append(PlannerChange(task, day: plan.day, minute: slot.start))
                    rows.append((slot, task, false, task.day == nil))
                } else {
                    var task = WorkItem(title: job.title)
                    task.day = plan.day
                    task.minute = slot.start
                    task.duration = job.minutes
                    task.createdAt = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
                    rows.append((slot, task, true, false))
                }
            }
            // Planner's diagnostics can mention other tasks. Only display
            // a scoped message if its final conflict check fails.
            do { try planner.apply(edits, to: database) } catch { throw changed }
            var receipts = [PlanB.Receipt]()
            for row in rows {
                if row.created { try database.storeTask(row.task) }
                guard let seq = try database.proposalSequence(WorkItem.self, id: row.task.id) else { throw changed }
                receipts.append(.init(taskID: row.task.id, slot: row.slot, created: row.created,
                                      wasUndated: row.undated, sequence: seq))
            }
            switch review.action {
            case .reserve:
                plan.reserved = receipts
            case .confirm(let outcome):
                plan.confirmed = outcome.event
                plan.finalBookings = receipts
            }
            return try write(plan)
        }
    }

    /// Undo the most recent stage only. Any edit, new link, elapsed start
    /// or stale receipt rolls the entire release back, including this plan.
    @discardableResult
    public func release(_ plan: PlanB, planner: Planner = Planner(), now: Date = Date()) throws -> PlanB {
        try database.transaction {
            try access(planning: true)
            try check(plan)
            try plan.validate(planner: planner)
            guard plan.booked else { throw changed }
            var value = plan
            let group = plan.confirmed == nil ? plan.reserved : plan.finalBookings
            if plan.confirmed == nil {
                value.reserved = []
            } else {
                value.confirmed = nil
                value.finalBookings = []
            }
            var generated = Set<UUID>()
            var restore = [WorkItem]()
            for row in group {
                guard let start = planner.date(on: plan.day, minute: row.slot.start), start > now,
                      let job = plan.jobs.first(where: { $0.id == row.slot.id }),
                      var task = try database.get(WorkItem.self, id: row.taskID),
                      try database.proposalSequence(WorkItem.self, id: row.taskID) == row.sequence,
                      task.belongs(to: plan.day, calendar: planner.calendar), task.minute == row.slot.start,
                      task.duration == job.minutes, !task.isDone else {
                    throw DaymarkError("A reserved task changed or started. Keep the booking and adjust its time in Planner.")
                }
                if row.created {
                    guard task.title == job.title, task.projectID == nil, task.waitsFor.isEmpty else { throw changed }
                    generated.insert(row.taskID)
                } else {
                    task.minute = nil
                    if row.wasUndated { task.day = nil }
                    restore.append(task)
                }
            }
            if let last = group.map(\.sequence).max() {
                try database.delete(PlanB.self, id: plan.id)
                do {
                    try database.checkProposalLinks(to: Set(group.map(\.taskID)), after: last)
                    if !generated.isEmpty { try Triage(database: database).ensureUnlinked(generated) }
                } catch {
                    throw DaymarkError("Other work now refers to a reserved task. Check its links in Planner.")
                }
            }
            for task in restore { try database.storeTask(task) }
            for id in generated { try database.delete(WorkItem.self, id: id) }
            return try write(value)
        }
    }
}
