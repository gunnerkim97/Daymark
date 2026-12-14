import Foundation

/// A counterfactual calculation over one immutable plan. It cannot be applied
/// to an active performance. No clock, run ID or measurements are created.
public struct ShowDelay: Sendable {
    public let cue: ShowCue
    public let seconds: Int
    public let end: Date
    public let deadline: ShowTimeline.Deadline?
    public let adjusted: ShowTimeline.Deadline?
    public let changes: [ShowRecovery.Change]
    public let allowance: Int?
    public var saved: Int { changes.reduce(0) { $0 + $1.seconds } }

    public init(schedule: ShowSchedule, cueID: UUID, seconds: Int, protecting: Set<UUID> = []) throws {
        guard let index = schedule.rows.firstIndex(where: { $0.id == cueID }),
              (0...ShowCue.maximumSeconds).contains(seconds),
              !schedule.rows.contains(where: { $0.started != nil || $0.target != $0.cue.seconds }) else {
            throw DaymarkError("Choose a cue in the saved plan and an overrun of up to 12 hours.")
        }
        self.cue = schedule.rows[index].cue
        self.seconds = seconds
        var delayed = schedule
        delayed.rows[index].target += seconds
        let projection = ShowTimeline(plan: delayed)
        end = projection.end
        guard let target = projection.deadlines.first(where: { $0.index > index }) else {
            deadline = nil
            adjusted = nil
            changes = []
            allowance = nil
            return
        }
        deadline = target
        let cuts = ShowRecovery.allocate(projection, after: index, before: target, strategy: .shared, protecting: protecting)
        changes = cuts
        let available = cuts.reduce(0) { total, row in
            total + (protecting.contains(row.id) ? 0 : row.beat.target - row.beat.cue.minimum)
        }
        // Before the next fixed time an overrun moves arrival one second
        // per second. A negative allowance means the original plan is short.
        allowance = seconds - target.difference + available
        for change in cuts { delayed.rows[change.index].target = change.revised }
        adjusted = ShowTimeline(plan: delayed).deadlines.first { $0.index == target.index }
    }
}
