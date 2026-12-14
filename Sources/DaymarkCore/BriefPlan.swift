import Foundation

/// A day's priorities refer to live tasks. Choosing one never alters its
/// schedule, deadline, reminders, project, or dependency chain.
public struct BriefPlan: Record {
    public static let kind = "briefPlan"
    public static let taskLimit = 3
    public static let intentionLimit = 240
    public let id: UUID
    public let dayKey: String
    public var intention: String
    public var taskIDs: [UUID]
    public var reviewed: [String]
    public private(set) var revision: UUID?

    public init(day: Date, calendar: Calendar = .current) {
        var civil = Calendar(identifier: .gregorian)
        civil.timeZone = calendar.timeZone
        let key = AgentUsageReport.dayKey(day, calendar: civil)
        dayKey = key
        // Isolated namespace, one stable identity per Gregorian civil date.
        let digits = key.filter(\.isNumber)
        id = UUID(uuidString: "5857F34A-D520-4512-BC01-0000" + digits) ?? UUID()
        intention = ""
        taskIDs = []
        reviewed = []
    }

    /// Caller supplies the value the editor opened with. The independent revision
    /// also rejects a change away and back to an apparently identical value.
    public func save(in db: Database, replacing original: BriefPlan) throws -> BriefPlan {
        guard id == original.id, dayKey == original.dayKey, revision == original.revision,
              let day = TaskCapture.date(dayKey, calendar: Calendar(identifier: .gregorian)),
              BriefPlan(day: day).id == id else { throw DaymarkError("Invalid date for the briefing.") }
        var proposed = self
        proposed.intention = intention.trimmingCharacters(in: .whitespacesAndNewlines)
        guard proposed.intention.count <= Self.intentionLimit else {
            throw DaymarkError("Keep your intention to \(Self.intentionLimit) characters.")
        }
        guard Set(taskIDs).count == taskIDs.count, taskIDs.count <= Self.taskLimit else {
            throw DaymarkError("Choose up to three different priorities.")
        }
        guard reviewed.count <= 1_000, reviewed.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 200 }),
              Set(reviewed).count == reviewed.count else {
            throw DaymarkError("This briefing has too many reviewed items. Restore some items first.")
        }
        return try db.transaction {
            let existing = try db.get(BriefPlan.self, id: id) ?? BriefPlan(day: day)
            guard original == existing else {
                throw DaymarkError("This briefing changed elsewhere. Reopen it before saving.")
            }
            for id in taskIDs where !existing.taskIDs.contains(id) {
                guard let task = try db.get(WorkItem.self, id: id), !task.isDone else {
                    throw DaymarkError("A selected task is no longer open. Choose another priority.")
                }
            }
            if proposed == existing { return existing }
            proposed.revision = UUID()
            try db.save(proposed)
            return proposed
        }
    }

    public func restore(_ previous: BriefPlan, in db: Database) throws {
        guard previous.id == id, previous.dayKey == dayKey else {
            throw DaymarkError("Only priorities from the same day can be restored.")
        }
        var draft = self
        draft.reviewed = previous.reviewed
        draft.taskIDs = previous.taskIDs
        draft.intention = previous.intention
        _ = try draft.save(in: db, replacing: self)
    }
}
