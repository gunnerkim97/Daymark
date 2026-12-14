import Foundation

private struct TogetherPreferences: Record {
    static let kind = "preferences"
    let id: UUID
    let disabled: Set<String>
}

/// Deliberately no date, identifier, label, schedule, or participant attributes.
public struct TogetherCounts: Codable, Sendable, Equatable {
    public let plans, pins, preferred: Int
}

public struct TogetherService {
    let db: Database
    let planner: Planner
    public init(_ database: Database, planner: Planner = Planner()) {
        db = database
        self.planner = planner
    }

    private func checkAccess(work: Bool = false) throws {
        let disabled = try db.all(TogetherPreferences.self, limit: 1).first?.disabled ?? []
        guard !disabled.contains("days") else { throw DaymarkError("Days together is disabled.") }
        guard !work || disabled.isDisjoint(with: ["tasks", "planner"]) else {
            throw DaymarkError("Enable Tasks and Planner to review work.")
        }
    }

    public func sharedCounts() throws -> TogetherCounts {
        try db.memoryRead {
            try checkAccess()
            let plans = try db.all(TogetherPlan.self).filter { $0.shareCounts && $0.issue(calendar: planner.calendar) == nil }
            let pins = plans.flatMap(\.pins)
            return .init(plans: plans.count, pins: pins.count, preferred: pins.filter(\.preferred).count)
        }
    }

    private var stale: DaymarkError { DaymarkError("The plan or schedule changed. Review the latest dates and try again.") }

    @discardableResult
    public func save(_ draft: TogetherPlan, replacing original: TogetherPlan?) throws -> TogetherPlan {
        if let issue = draft.issue(calendar: planner.calendar) { throw DaymarkError(issue) }
        return try db.transaction {
            try checkAccess()
            guard original == nil || original?.id == draft.id, try db.get(TogetherPlan.self, id: draft.id) == original else {
                throw stale
            }
            if let original, original.length != draft.length, original.pins.contains(where: { old in draft.pins.contains { $0.start == old.start } }) {
                throw DaymarkError("Unpin your dates before changing the length.")
            }
            var saved = draft
            saved.revision = UUID()
            try db.save(saved)
            return saved
        }
    }

    public func remove(_ plan: TogetherPlan) throws {
        try db.transaction {
            try checkAccess()
            guard try db.get(TogetherPlan.self, id: plan.id) == plan else { throw stale }
            try db.delete(TogetherPlan.self, id: plan.id)
        }
    }

    public struct Removal: Sendable {
        fileprivate let plans: [TogetherPlan]
    }

    public func removeAll(_ expected: [TogetherPlan]) throws -> Removal {
        try db.transaction {
            try checkAccess()
            guard !expected.isEmpty, try db.all(TogetherPlan.self) == expected else { throw stale }
            for plan in expected { try db.delete(TogetherPlan.self, id: plan.id) }
            return Removal(plans: expected)
        }
    }

    public func undo(_ removal: Removal) throws {
        try db.transaction {
            try checkAccess()
            guard try db.all(TogetherPlan.self).isEmpty else { throw stale }
            for var plan in removal.plans.reversed() {
                plan.revision = UUID()
                try db.save(plan)
            }
        }
    }

    /// Conservative by design. Editing a schedule input, even if the original
    /// text is restored, invalidates the confirmation and Undo receipts.
    fileprivate struct Stamp: Equatable, Sendable {
        let zone: String
        let sources: [String: MemoryStamp]
        let tasks: [UUID: Int64]
    }

    private func stamp(for changes: [PlannerChange]) throws -> Stamp {
        var rows = [UUID: Int64]()
        for change in changes {
            guard let seq = try db.proposalSequence(WorkItem.self, id: change.id) else { throw stale }
            rows[change.id] = seq
        }
        let kinds = [WorkItem.kind, WorkHours.kind, FocusSession.kind, Project.kind, DispatchPlan.kind, TogetherPlan.kind, ReturnWindow.kind]
        return .init(zone: planner.calendar.timeZone.identifier, sources: try db.memoryCounts(kinds), tasks: rows)
    }

    public struct Review: Equatable, Sendable {
        public let plan: TogetherPlan
        public let start: Date
        public let moves: TogetherMoves
        fileprivate let context: TogetherContext
        fileprivate let stamp: Stamp
    }

    private func snapshot(_ plan: TogetherPlan, context: TogetherContext, now: Date) throws -> TogetherBoard {
        try checkAccess(work: true)
        guard try db.get(TogetherPlan.self, id: plan.id) == plan,
              context.busy.allSatisfy({ CalendarBusySpan.isBlock($0.id) && $0.day != nil && $0.minute != nil }) else {
            throw stale
        }
        let schedule = try TogetherSchedule(now: now, planner: planner, tasks: db.all(WorkItem.self),
            projects: db.all(Project.self), sessions: db.all(FocusSession.self), dispatch: db.all(DispatchPlan.self),
            hours: WorkHours.active(in: db), context: context, returnWindows: db.all(ReturnWindow.self))
        guard let board = TogetherBoard(plan: plan, schedule: schedule) else { throw stale }
        return board
    }

    public func review(_ plan: TogetherPlan, start: Date, context: TogetherContext, now: Date = Date()) throws -> Review {
        try db.memoryRead {
            let board = try snapshot(plan, context: context, now: now)
            let moves = board.preview(start: start)
            guard moves.canReview else {
                throw DaymarkError(moves.warning ?? "A complete move is unavailable. Review each task again.")
            }
            return .init(plan: plan, start: start, moves: moves, context: context, stamp: try stamp(for: moves.changes))
        }
    }

    public struct Receipt: Sendable {
        public let review: Review
        fileprivate let stamp: Stamp
    }

    /// Recompute outside the write lock. Revalidate versions, originals and
    /// the final task graph inside the same transaction as Planner's writes.
    /// The app must supply the live overlay and run Calendar's conflict check.
    public func apply(_ reviewed: Review, context: TogetherContext, now: Date? = nil) throws -> Receipt {
        guard try review(reviewed.plan, start: reviewed.start, context: context, now: now ?? Date()) == reviewed else {
            throw stale
        }
        return try db.transaction {
            try checkAccess(work: true)
            let changes = reviewed.moves.changes
            let latest = now ?? Date()
            guard try stamp(for: changes) == reviewed.stamp, changes.allSatisfy({ change in
                guard let day = change.after.day, let minute = change.after.minute,
                      let start = planner.date(on: day, minute: minute) else { return false }
                return start >= latest
            }) else { throw stale }
            try planner.apply(changes, to: db)
            return Receipt(review: reviewed, stamp: try stamp(for: changes))
        }
    }

    public func undo(_ receipt: Receipt, context: TogetherContext) throws {
        try db.transaction {
            try checkAccess(work: true)
            let changes = receipt.review.moves.changes
            guard context == receipt.review.context, try stamp(for: changes) == receipt.stamp else { throw stale }
            // Restore only the original overlaps. No changed reservations,
            // event blocks, task revisions, working hours or timers can pass.
            try planner.apply(changes.map(\.reversed), to: db, allowConflicts: true)
        }
    }
}

extension TogetherBoard {
    /// Only the owner's existing working dates can change. Weekly rules and
    /// the clock details of each dated exception are preserved.
    public func workingDates(start: Date) -> [Date] {
        let planner = schedule.planner
        guard let hours = schedule.hours, let span = option(start), span.checked,
              start > planner.calendar.startOfDay(for: schedule.now),
              span.leave.allSatisfy(\.fits), span.work.isEmpty, span.unresolvedDue.isEmpty else { return [] }
        return days.compactMap { day in
            guard (start...span.last).contains(day.date),
                  hours.hours(on: day.date, calendar: planner.calendar).working else { return nil }
            return day.date
        }
    }
}

extension TogetherService {
    public struct HoursReview: Sendable, Equatable {
        public let plan: TogetherPlan
        public let start: Date
        public let dates: [Date]
        public let original: WorkHours
        fileprivate let updated: WorkHours
        fileprivate let context: TogetherContext
        fileprivate let stamp: Stamp
    }

    public struct HoursReceipt: Sendable {
        public let review: HoursReview
        fileprivate let stamp: Stamp
    }

    public func reviewHours(_ plan: TogetherPlan, start: Date, context: TogetherContext, now: Date = Date()) throws -> HoursReview {
        try db.memoryRead {
            let board = try snapshot(plan, context: context, now: now)
            let dates = board.workingDates(start: start)
            guard let original = board.schedule.hours, !dates.isEmpty else {
                throw DaymarkError("Review future dates with enabled Planner hours and no overlapping work.")
            }
            var updated = original
            updated.exceptions.removeAll { dates.contains($0.date) }
            for date in dates {
                var hours = original.hours(on: date, calendar: planner.calendar)
                hours.working = false
                updated.exceptions.append(.init(date: date, hours: hours, calendar: planner.calendar))
            }
            updated.exceptions.sort { $0.date < $1.date }
            if let issue = updated.issue { throw DaymarkError(issue) }
            return .init(plan: plan, start: start, dates: dates, original: original, updated: updated,
                         context: context, stamp: try stamp(for: []))
        }
    }

    public func applyHours(_ reviewed: HoursReview, context: TogetherContext, now: Date? = nil) throws -> HoursReceipt {
        guard try reviewHours(reviewed.plan, start: reviewed.start, context: context, now: now ?? Date()) == reviewed else {
            throw stale
        }
        return try db.transaction {
            try checkAccess(work: true)
            guard try stamp(for: []) == reviewed.stamp,
                  reviewed.start > planner.calendar.startOfDay(for: now ?? Date()) else { throw stale }
            try reviewed.updated.save(replacing: reviewed.original, in: db)
            return .init(review: reviewed, stamp: try stamp(for: []))
        }
    }

    public func undo(_ receipt: HoursReceipt, context: TogetherContext) throws {
        try db.transaction {
            try checkAccess(work: true)
            guard context == receipt.review.context, try stamp(for: []) == receipt.stamp else { throw stale }
            try receipt.review.original.save(replacing: receipt.review.updated, in: db)
        }
    }
}
