import Foundation
import CryptoKit

public struct TaskDivision: Sendable {
    public static let limit = TaskPart.limit
    public let original: WorkItem
    public let request: TaskDivisionRequest
    public let parts: [WorkItem]
    public let deferred: [PlannerDeferred]
    public var ready: Bool { deferred.isEmpty }

    /// Only the preview operation can construct an applicable division.
    private init(original: WorkItem, request: TaskDivisionRequest, parts: [WorkItem], deferred: [PlannerDeferred]) {
        self.original = original
        self.request = request
        self.parts = parts
        self.deferred = deferred
    }

    /// Deterministic identities keep the CLI preview and the later reviewed
    /// commit identical. Refuse a collision instead of overwriting an item.
    private static func identity(original: UUID, number: Int) -> UUID {
        let key = "daymark.task-part.\(original.uuidString).\(number)"
        var bytes = Array(SHA256.hash(data: Data(key.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x80
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (bytes[0],bytes[1],bytes[2],bytes[3],bytes[4],bytes[5],bytes[6],bytes[7],
                           bytes[8],bytes[9],bytes[10],bytes[11],bytes[12],bytes[13],bytes[14],bytes[15]))
    }

    public static func preview(_ item: WorkItem, request: TaskDivisionRequest, tasks: [WorkItem],
                               planner: Planner = Planner()) throws -> Self {
        guard item.canDivide else { throw DaymarkError("Choose an open, one-time task with at least two minutes of work.") }
        let count = request.count
        guard (2...min(limit, item.duration)).contains(count), item.duration <= 1440 else {
            throw DaymarkError("Choose 2 to \(min(limit, item.duration)) parts.")
        }
        let openSteps = item.steps.filter { !$0.isDone }
        guard !request.byStep || openSteps.count == count else {
            throw DaymarkError("The number of parts must match the unfinished steps.")
        }
        guard request.names.isEmpty || request.names.count == count else {
            throw DaymarkError("Enter a title for each part or use the suggested titles.")
        }
        if let plan = request.plan, !plan.valid { throw DaymarkError("Check the working hours and dates.") }
        let existing = Set(tasks.map(\.id))
        var before = item.waitsFor
        var pieces = [WorkItem]()
        var elapsed = 0
        let completed = request.byStep ? item.steps.filter(\.isDone) : []
        for i in 0..<count {
            let final = i == count - 1
            var row = item
            if !final {
                row.id = identity(original: item.id, number: i + 1)
                guard !existing.contains(row.id) else { throw DaymarkError("One of these parts already exists. Reopen the task.") }
                row.notes = ""
            }
            if request.byStep {
                row.title = openSteps[i].title
                row.steps = (final ? completed : []) + [openSteps[i]]
            } else if !final { row.steps = [] }
            if !request.names.isEmpty { row.title = request.names[i].trimmingCharacters(in: .whitespacesAndNewlines) }
            guard !row.title.isEmpty, row.title.utf8.count <= 16_384, !row.title.contains("\0") else {
                throw DaymarkError("Check the title of part \(i + 1).")
            }
            row.part = TaskPart(originalID: item.id, number: i + 1, total: count)
            row.waitsFor = before
            row.duration = item.duration / count + (i < item.duration % count ? 1 : 0)
            if i != 0 { row.reminder = nil }
            if request.plan != nil {
                row.day = nil
                row.minute = nil
            } else if let start = item.minute, let date = item.day {
                let minute = start + elapsed
                let day = planner.addingDays(minute / 1440, to: date)
                guard planner.date(on: day, minute: minute % 1440) != nil else {
                    throw DaymarkError("A part would start at a skipped clock time. Try finding new openings.")
                }
                row.day = day
                row.minute = minute % 1440
            }
            elapsed += row.duration
            pieces.append(row)
            before = [row.id]
        }
        let others = tasks.filter { $0.id != item.id }
        if item.waitsFor.contains(where: { !existing.contains($0) }) {
            throw DaymarkError("This task has missing prerequisites. Fix the missing links first.")
        }
        try TaskDependencies(others + pieces).checkForCycles()
        var deferred = [PlannerDeferred]()
        if var plan = request.plan {
            plan.excluded = Set(others.map(\.id))
            plan.includeBacklog = true
            let result = planner.preview(tasks: others + pieces, request: plan)
            let assignment = Dictionary(uniqueKeysWithValues: result.changes.map { ($0.id, $0.after) })
            deferred = result.deferred
            pieces = pieces.map { assignment[$0.id] ?? $0 }
            guard pieces.allSatisfy({ $0.minute != nil }) || !deferred.isEmpty else {
                throw DaymarkError("Some parts have no start time. Review the plan again.")
            }
        }
        return Self(original: item, request: request, parts: pieces, deferred: deferred)
    }

    public func apply(in db: Database, calendarBlocks: [WorkItem] = [], planner: Planner = Planner(),
                      now: Date = Date()) throws {
        guard ready else { throw DaymarkError("Find space for all the parts before confirming.") }
        try db.transaction {
            let current = try Triage(database: db).checked(original)
            var review = request
            if let plan = request.plan {
                guard try WorkHours.active(in: db) == plan.profile,
                      calendarBlocks.allSatisfy({ CalendarBusySpan.isBlock($0.id) && $0.day != nil && $0.minute != nil }) else {
                    throw DaymarkError("Availability changed. Refresh the plan.")
                }
                review.plan?.now = now
            }
            let latest = try Self.preview(current, request: review, tasks: db.all(WorkItem.self) + calendarBlocks, planner: planner)
            guard latest.ready, try Database.encoder().encode(latest.parts) == Database.encoder().encode(parts) else {
                throw DaymarkError("The proposed parts changed. Review the latest times.")
            }
            for part in latest.parts { try db.save(part) }
        }
    }

    /// Restore the original links first inside the transaction. Then reject
    /// any references from records outside the set of generated parts.
    public func undo(in db: Database) throws {
        try db.transaction {
            let guardrails = Triage(database: db)
            for part in parts { _ = try guardrails.checked(part) }
            try db.save(original)
            let created = Set(parts.map(\.id)).subtracting([original.id])
            try guardrails.ensureUnlinked(created)
            for id in created { try db.delete(WorkItem.self, id: id) }
        }
    }
}
