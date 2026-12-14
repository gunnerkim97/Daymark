import Foundation

/// Move the current occurrence without creating an artificial completion.
/// Keep the same UUID, links, progress and reminder. Each skipped date consumes
/// one slot in a count-limited schedule.
public struct RecurrenceAdvance: Encodable, Equatable, Sendable {
    public let before: WorkItem
    public let after: WorkItem
    public let skipped: Int

    public init(task: WorkItem, onOrAfter target: Date? = nil, calendar: Calendar = .current) throws {
        guard task.isOpenRepeat, let day = task.day, task.recurrence?.basis != .completion else {
            throw DaymarkError("Choose an open repeat with a planned day and a schedule based on that day.")
        }
        let threshold = target.map(calendar.startOfDay(for:))
        var moving = task
        for index in 1...3_660 {
            if index.isMultiple(of: 32) { try Task.checkCancellation() }
            guard let future = try moving.nextRepeat(ifCompletedAt: day, calendar: calendar) else {
                throw DaymarkError("The schedule ends before another date is available. Choose an earlier date or change the end.")
            }
            moving.day = future.day
            moving.deadline = future.deadline
            moving.minute = future.minute
            moving.recurrence = future.continuation
            if let threshold, future.day < threshold { continue }
            self.before = task
            self.after = moving
            self.skipped = index
            return
        }
        throw DaymarkError("Choose a nearer date. A single move can skip up to 3,660 occurrences.")
    }

    public func apply(in database: Database) throws {
        try database.transaction {
            try Triage(database: database).checked(before)
            try database.storeTask(after)
        }
    }
}
