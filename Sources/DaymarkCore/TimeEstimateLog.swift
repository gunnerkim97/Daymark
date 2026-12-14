import Foundation

/// A manual entry is a finished FocusSession. It never starts a clock,
/// completes a task, reschedules a block, or changes the planned estimate.
public struct TimeEstimateLog: Sendable {
    public struct Change: Sendable {
        public let session: FocusSession
        fileprivate let before: FocusSession?
    }

    public let database: Database
    public init(database: Database) { self.database = database }

    /// Match the archive's whole-second, explicit-zone timestamps. An offset
    /// distinguishes the two instances of a repeated autumn clock hour.
    public static func parseEnd(_ text: String) throws -> Date {
        let pattern = #"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(Z|[+-][0-9]{2}:[0-9]{2})\z"#
        guard text.utf8.count <= 25, text.range(of: pattern, options: .regularExpression) != nil,
              let end = ArchiveIO.timestampFormatter().date(from: text) else {
            throw DaymarkError("Use an ISO 8601 end time with seconds and a zone, such as 2026-10-05T12:25:00+09:00.")
        }
        return end
    }

    public func add(taskID: UUID, minutes: Int, endedAt end: Date, now: Date = Date()) throws -> Change {
        try save(taskID: taskID, before: nil, minutes: minutes, end: end, now: now)
    }

    public func correct(_ snapshot: FocusSession, minutes: Int, endedAt end: Date, now: Date = Date()) throws -> Change {
        guard snapshot.isManual, !snapshot.active, let id = snapshot.taskID else {
            throw DaymarkError("Choose a manual entry. Timer recordings keep their measured duration.")
        }
        return try save(taskID: id, before: snapshot, minutes: minutes, end: end, now: now)
    }

    private func save(taskID: UUID, before: FocusSession?, minutes: Int, end: Date, now: Date) throws -> Change {
        guard (1...480).contains(minutes) else { throw DaymarkError("Enter between 1 and 480 minutes.") }
        guard end.timeIntervalSince1970.isFinite, end <= now else { throw DaymarkError("Choose an end time in the past.") }
        let end = Date(timeIntervalSince1970: floor(end.timeIntervalSince1970))
        let start = end.addingTimeInterval(-Double(60 * minutes))
        let gregorian = Calendar(identifier: .gregorian)
        guard gregorian.component(.era, from: start) == 1, gregorian.component(.year, from: end) <= 9999 else {
            throw DaymarkError("Check the entry date.")
        }
        return try database.transaction {
            guard let task = try database.get(WorkItem.self, id: taskID) else {
                throw DaymarkError("The linked task is unavailable. Choose another task.")
            }
            if let before {
                guard try database.get(FocusSession.self, id: before.id) == before else {
                    throw DaymarkError("The entry changed. Reopen the latest version before correcting it.")
                }
            }
            let session = FocusSession(logged: task, minutes: minutes, endedAt: end, correcting: before)
            try checkOverlap(session)
            try database.save(session)
            return Change(session: session, before: before)
        }
    }

    public func undo(_ change: Change) throws {
        try database.transaction {
            let current = change.session
            guard try database.get(FocusSession.self, id: current.id) == current else {
                throw DaymarkError("This entry has changed since you saved it. Check the time log.")
            }
            if let previous = change.before {
                try checkOverlap(previous)
                try database.save(previous)
            } else {
                try database.delete(FocusSession.self, id: current.id)
            }
        }
    }

    public func restoreDeleted(_ entry: FocusSession) throws {
        try database.transaction {
            guard !entry.active, !entry.isBreak, try database.get(FocusSession.self, id: entry.id) == nil else {
                throw DaymarkError("This session cannot be restored. Check the time log.")
            }
            try checkOverlap(entry)
            try database.save(entry)
        }
    }

    /// The clock records accumulated seconds but no pause intervals. Protect
    /// the whole span against double counting. A touching boundary is fine.
    private func checkOverlap(_ entry: FocusSession) throws {
        guard let end = entry.endedAt else { throw DaymarkError("Choose a finished session.") }
        guard end > entry.startedAt else { return }
        for other in try database.all(FocusSession.self) where other.id != entry.id && !other.isBreak {
            let stop = other.endedAt ?? other.predictedEnd ?? .distantFuture
            if other.startedAt < stop && other.startedAt < end && stop > entry.startedAt {
                throw DaymarkError("This overlaps a work session starting \(other.startedAt.formatted()). Choose a time outside its full span. Pauses also reserve that time.")
            }
        }
    }
}
