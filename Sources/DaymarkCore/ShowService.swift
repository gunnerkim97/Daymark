import Foundation

/// A single current run for this workspace. Kept out of portable archives so
/// that merging a file can never start or replace an operator's clock.
public struct ShowLive: Record {
    public static let kind = "liveShow"
    public static let key = UUID(uuidString: "00000000-0000-4000-8000-000000005401")!
    public var id: UUID { Self.key }
    public let orderID: UUID
    public internal(set) var run: ShowRun
    public fileprivate(set) var revision = UUID()
    public fileprivate(set) var heldAt: Date?
    public fileprivate(set) var updated: Date

    static func instant(_ date: Date) -> Date {
        Date(timeIntervalSince1970: floor(date.timeIntervalSince1970))
    }

    public var index: Int { run.schedule.rows.firstIndex { $0.ended == nil } ?? 0 }
    public var current: ShowBeat { run.schedule.rows[index] }

    fileprivate mutating func closeCurrent(at now: Date, stop: Bool) throws -> Bool {
        guard let started = current.started, started < now else {
            throw DaymarkError("This cue just started. Wait one second before calling the next cue.")
        }
        let position = index
        release(at: now)
        run.schedule.rows[position].ended = now
        guard !stop, position + 1 < run.schedule.rows.count else { return false }
        run.schedule.rows[position + 1].started = now
        return true
    }

    fileprivate mutating func release(at now: Date) {
        guard let heldAt else { return }
        let i = index
        run.schedule.rows[i].held += Int(now.timeIntervalSince(heldAt))
        self.heldAt = nil
    }
}

public struct ShowService: Sendable {
    public struct Edit: Sendable {
        public let before: ShowOrder?
        public let after: ShowOrder?
        fileprivate init(_ before: ShowOrder?, _ after: ShowOrder?) {
            self.before = before
            self.after = after
        }
    }
    private let database: Database
    public init(database: Database) { self.database = database }

    private func check(_ before: ShowOrder?, id: UUID) throws {
        guard try database.get(ShowOrder.self, id: id) == before else {
            throw DaymarkError("This running order changed. Reopen it to review the latest version.")
        }
        guard try database.get(ShowLive.self, id: ShowLive.key)?.orderID != id else {
            throw DaymarkError("Finish the current run before changing its plan or history.")
        }
    }

    @discardableResult
    public func save(_ order: ShowOrder, replacing before: ShowOrder?) throws -> Edit {
        _ = try order.plan.schedule()
        guard order.history == (before?.history ?? []) else {
            throw DaymarkError("Keep the recorded runs with their original running order.")
        }
        return try database.transaction {
            try check(before, id: order.id)
            try database.save(order)
            return Edit(before, order)
        }
    }

    @discardableResult
    public func remove(_ order: ShowOrder, runID: UUID? = nil) throws -> Edit {
        try database.transaction {
            try check(order, id: order.id)
            if let runID {
                var changed = order
                guard let index = changed.history.firstIndex(where: { $0.id == runID }) else {
                    throw DaymarkError("This run is no longer available.")
                }
                changed.history.remove(at: index)
                try database.save(changed)
                return Edit(order, changed)
            }
            try database.delete(ShowOrder.self, id: order.id)
            return Edit(order, nil)
        }
    }

    public func undo(_ edit: Edit) throws {
        try database.transaction {
            guard let id = edit.before?.id ?? edit.after?.id else { return }
            try check(edit.after, id: id)
            if let before = edit.before { try database.save(before) }
            else { try database.delete(ShowOrder.self, id: id) }
        }
    }

    @discardableResult
    public func start(_ order: ShowOrder, rehearsal: Bool, at instant: Date = Date()) throws -> ShowLive {
        guard !order.needsReview else { throw DaymarkError("Review and approve this draft before starting.") }
        let now = ShowLive.instant(instant)
        let run = try ShowRun(order: order, rehearsal: rehearsal, at: now)
        let live = ShowLive(orderID: order.id, run: run, updated: now)
        return try database.transaction {
            guard try database.get(ShowLive.self, id: ShowLive.key) == nil else {
                throw DaymarkError("A running order is already live. Return to it before starting another.")
            }
            try check(order, id: order.id)
            try database.save(live)
            return live
        }
    }

    private func verify(_ live: ShowLive, _ now: Date) throws {
        guard try database.get(ShowLive.self, id: ShowLive.key) == live else {
            throw DaymarkError("This run changed. Check the current cue and try again.")
        }
        guard now >= live.updated else {
            throw DaymarkError("The clock moved backward. Check the Mac’s time before logging the next cue.")
        }
    }

    private func update(_ live: ShowLive, at instant: Date, _ change: (inout ShowLive, Date) throws -> Void) throws -> ShowLive {
        let now = ShowLive.instant(instant)
        return try database.transaction {
            try verify(live, now)
            var next = live
            try change(&next, now)
            next.updated = now
            next.revision = UUID()
            try database.save(next)
            return next
        }
    }

    @discardableResult
    public func toggleHold(_ live: ShowLive, at instant: Date = Date()) throws -> ShowLive {
        try update(live, at: instant) { value, now in
            if value.heldAt != nil { value.release(at: now) }
            else { value.heldAt = now }
        }
    }

    @discardableResult
    public func apply(_ preview: ShowRecovery, at instant: Date = Date()) throws -> ShowLive {
        try update(preview.live, at: instant) { value, now in
            guard preview.saved > 0, preview.reviewedAt >= value.updated, now >= preview.reviewedAt else {
                throw DaymarkError("Refresh the recovery plan to check these cuts.")
            }
            preview.revise(&value)
        }
    }

    /// Restoring the old version token would allow an older Go to fire twice.
    @discardableResult
    public func undoCuts(_ preview: ShowRecovery, applied: ShowLive, at instant: Date = Date()) throws -> ShowLive {
        try update(applied, at: instant) { value, _ in
            var expected = preview.live
            preview.revise(&expected)
            guard value.orderID == expected.orderID, value.run == expected.run, value.heldAt == expected.heldAt else {
                throw DaymarkError("The run moved on. Keep the current cue lengths.")
            }
            value.run = preview.live.run
        }
    }

    /// Retract a mistaken Go if the new cue has not changed since the call.
    /// Continuing a held cue restores the original hold instant, too.
    @discardableResult
    public func undoAdvance(_ prior: ShowLive, advanced: ShowLive, at instant: Date = Date()) throws -> ShowLive {
        try update(advanced, at: instant) { value, _ in
            var expected = prior
            guard expected.orderID == advanced.orderID, expected.updated <= advanced.updated,
                  try expected.closeCurrent(at: advanced.updated, stop: false),
                  expected.run == advanced.run, expected.heldAt == advanced.heldAt else {
                throw DaymarkError("Only the most recent cue change can be undone.")
            }
            value.run = prior.run
            value.heldAt = prior.heldAt
        }
    }

    /// Only a direct operator action reaches this method. Wall timestamps
    /// include holds. A stopped run retains unperformed cues as unmeasured.
    @discardableResult
    public func advance(_ live: ShowLive, endEarly: Bool = false, at instant: Date = Date()) throws -> ShowLive? {
        let now = ShowLive.instant(instant)
        return try database.transaction {
            try verify(live, now)
            var next = live
            if try next.closeCurrent(at: now, stop: endEarly) {
                next.updated = now
                next.revision = UUID()
                try database.save(next)
                return next
            }
            guard var order = try database.get(ShowOrder.self, id: live.orderID) else {
                throw DaymarkError("The running order is missing. Restore it before closing this run.")
            }
            try next.run.validateHistory()
            order.history.insert(next.run, at: 0)
            try database.save(order)
            try database.delete(ShowLive.self, id: ShowLive.key)
            return nil
        }
    }
}
