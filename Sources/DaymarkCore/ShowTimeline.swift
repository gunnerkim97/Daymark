import Foundation

/// A projection is disposable. Rebuild from wall time when the app wakes or
/// relaunches. There are no timer callbacks that can mark a cue complete.
public struct ShowTimeline: Sendable {
    public struct Slot: Identifiable, Sendable {
        public var id: UUID { beat.id }
        public let index: Int
        public let beat: ShowBeat
        public let plannedStart: Date
        public let start: Date
        public let end: Date
        public var live: Bool { beat.started != nil && beat.ended == nil }
    }

    /// A negative difference is waiting time before the fixed start. It must
    /// not carry through the anchor to hide a later overrun.
    public struct Deadline: Equatable, Sendable {
        public let index: Int
        public let cueID: UUID?
        public let title: String
        public let time: Date
        public let arrival: Date
        public var difference: Int { Int(arrival.timeIntervalSince(time)) }
        public var late: Int { max(0, difference) }
    }

    public let slots: [Slot]
    public let deadlines: [Deadline]
    public let end: Date
    public let remaining: Int?
    public let currentIndex: Int?
    public var current: Slot? { currentIndex.map { slots[$0] } }
    public var next: Slot? {
        guard let currentIndex, currentIndex + 1 < slots.count else { return nil }
        return slots[currentIndex + 1]
    }
    /// Warn about the first missed deadline, even when a closer one still fits.
    public var deadline: Deadline? { deadlines.first { $0.late > 0 } ?? deadlines.first }

    public init(plan: ShowSchedule) {
        self.init(schedule: plan, now: plan.start, hold: nil)
    }

    public init(starting plan: ShowSchedule, at now: Date) {
        self.init(schedule: plan, now: ShowLive.instant(now), hold: nil)
    }

    public init(live: ShowLive, at now: Date) {
        self.init(schedule: live.run.schedule, now: ShowLive.instant(now), hold: live.heldAt)
    }

    private init(schedule: ShowSchedule, now: Date, hold: Date?) {
        var slots: [Slot] = []
        var deadlines: [Deadline] = []
        var cursor = schedule.start
        var planned = schedule.start
        var remaining: Int?
        var active: Int?
        for (i, beat) in schedule.rows.enumerated() {
            if let fixed = beat.fixedAt {
                if beat.started == nil {
                    deadlines.append(.init(index: i, cueID: beat.id, title: beat.cue.title, time: fixed, arrival: cursor))
                }
                cursor = max(cursor, fixed)
                planned = max(planned, fixed)
            }
            let start = beat.started ?? cursor
            if let ended = beat.ended {
                cursor = ended
            } else if let started = beat.started {
                active = i
                let elapsed = max(0, Int((hold ?? now).timeIntervalSince(started)) - beat.held)
                let left = beat.target - elapsed
                remaining = left
                cursor = max(now, started).addingTimeInterval(TimeInterval(max(0, left)))
            } else {
                cursor = cursor.addingTimeInterval(TimeInterval(beat.target))
            }
            slots.append(.init(index: i, beat: beat, plannedStart: planned, start: start, end: cursor))
            planned = planned.addingTimeInterval(TimeInterval(beat.cue.seconds))
        }
        if let finish = schedule.finish {
            deadlines.append(.init(index: slots.count, cueID: nil, title: "Finish", time: finish, arrival: cursor))
        }
        self.slots = slots
        self.deadlines = deadlines
        self.end = cursor
        self.remaining = remaining
        currentIndex = active
    }
}

/// Cuts are never made to the running cue. Only pending cues after the last
/// intervening fixed start can affect this deadline. Remainders go to the
/// largest fractional share, breaking ties by the original running order.
public struct ShowRecovery: Equatable, Sendable {
    public enum Strategy: String, CaseIterable, Sendable {
        case shared, earlier, later
    }

    public struct Change: Equatable, Identifiable, Sendable {
        public let index: Int
        public let beat: ShowBeat
        public let seconds: Int
        public var id: UUID { beat.id }
        public var revised: Int { beat.target - seconds }
    }
    public let live: ShowLive
    public let reviewedAt: Date
    public let deadline: ShowTimeline.Deadline
    public let changes: [Change]
    public var saved: Int { changes.reduce(0) { $0 + $1.seconds } }
    public var residual: Int { max(0, deadline.late - saved) }

    public init?(live: ShowLive, at now: Date, strategy: Strategy = .shared, protecting: Set<UUID> = []) {
        let timeline = ShowTimeline(live: live, at: now)
        guard let current = timeline.currentIndex, let deadline = timeline.deadline, deadline.late > 0 else { return nil }
        self.deadline = deadline
        self.live = live
        reviewedAt = ShowLive.instant(now)
        changes = Self.allocate(timeline, after: current, before: deadline, strategy: strategy, protecting: protecting)
    }

    static func allocate(_ timeline: ShowTimeline, after current: Int, before deadline: ShowTimeline.Deadline,
                         strategy: Strategy, protecting: Set<UUID>) -> [Change] {
        let boundary = timeline.deadlines.last(where: { $0.index < deadline.index })?.index ?? 0
        let indices = max(current + 1, boundary)..<deadline.index
        let candidates = indices.filter { index in
            let beat = timeline.slots[index].beat
            return beat.target > beat.cue.minimum
        }
        let space = candidates.map { index in
            let beat = timeline.slots[index].beat
            return protecting.contains(beat.id) ? 0 : beat.target - beat.cue.minimum
        }
        let available = space.reduce(0, +)
        var needed = min(deadline.late, available)
        var cuts = Array(repeating: 0, count: space.count)
        if needed > 0 {
            if strategy == .shared {
                let products = space.map { $0 * needed }
                cuts = products.map { $0 / available }
                let order = products.indices.sorted { i, j in
                    let x = products[i] % available, y = products[j] % available
                    return x == y ? i < j : x > y
                }
                for i in order.prefix(needed - cuts.reduce(0, +)) { cuts[i] += 1 }
            } else {
                for i in space.indices {
                    let position = strategy == .earlier ? i : space.count - i - 1
                    cuts[position] = min(needed, space[position])
                    needed -= cuts[position]
                }
            }
        }
        return candidates.enumerated().map { offset, index in
            Change(index: index, beat: timeline.slots[index].beat, seconds: cuts[offset])
        }
    }

    /// The amounts stay frozen while the sheet is open. Re-project those
    /// exact changes each second so an ongoing hold remains visible.
    public func preview(at now: Date) -> ShowTimeline {
        var copy = live
        revise(&copy)
        return ShowTimeline(live: copy, at: now)
    }

    func revise(_ value: inout ShowLive) {
        for change in changes {
            value.run.schedule.rows[change.index].target = change.revised
        }
    }
}
