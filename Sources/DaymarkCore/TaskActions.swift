import CryptoKit
import Foundation

/// A repeat has one successor, even if two offline devices complete it
/// at different times. Dates, titles and other editable fields are excluded.
private func repeatIdentity(after parent: UUID, step: UUID? = nil) -> UUID {
    var key = "daymark.repeat.v1/" + parent.uuidString
    if let step { key += "/step/" + step.uuidString }
    var bytes = Array(SHA256.hash(data: Data(key.utf8)).prefix(16))
    bytes[6] = (bytes[6] & 0x0f) | 0x80
    bytes[8] = (bytes[8] & 0x3f) | 0x80
    return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
}

extension Database {
    /// A series advances by one visible occurrence. Reopening and completing it
    /// again must never create a second copy, even via another client.
    @discardableResult
    public func setCompleted(_ id: UUID, done: Bool, at now: Date = Date(), calendar: Calendar = .current) throws -> WorkItem {
        try transaction {
            guard var item = try get(WorkItem.self, id: id) else { throw DaymarkError("This task no longer exists.") }
            guard done != item.isDone else { return item }
            if done, let forecast = try item.nextRepeat(ifCompletedAt: now, calendar: calendar) {
                var next = item
                next.id = repeatIdentity(after: item.id)
                // A successor can arrive in an earlier sync batch than its
                // parent. Never replace it or let Undo treat it as a new row.
                guard try get(WorkItem.self, id: next.id) == nil else {
                    throw DaymarkError("The next occurrence already exists. Let syncing finish and review the repeating task.")
                }
                next.part = nil
                next.progress = .todo
                next.waitsFor = []   // Links belong only to this occurrence.
                next.completedAt = nil
                next.createdAt = now
                next.day = forecast.day
                next.minute = forecast.minute
                next.deadline = forecast.deadline
                next.recurrence = forecast.continuation
                next.steps = item.steps.map { step in
                    var copy = Step(title: step.title)
                    copy.id = repeatIdentity(after: item.id, step: step.id)
                    return copy
                }
                item.nextID = next.id
                try save(next)
            }
            item.completedAt = done ? now : nil
            try save(item)
            return item
        }
    }

    public func storeTask(_ item: WorkItem) throws {
        guard !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DaymarkError("Give this task a title.") }
        guard (1...1440).contains(item.duration), (0...3).contains(item.priority),
              item.minute.map({ item.day != nil && (0..<1440).contains($0) }) ?? true else {
            throw DaymarkError("Check the task’s time, duration and priority.")
        }
        guard item.reminder.map(Reminder.allowedMinutes.contains) ?? true else {
            throw DaymarkError("Choose a reminder from the task start to seven days before it.")
        }
        try item.recurrence?.validate(for: item.repetition)
        if item.waitsFor.isEmpty {
            try save(item)
        } else {
            try transaction {
                let graph = TaskDependencies(try all(WorkItem.self))
                try graph.validate(change: item)
                try save(item)
            }
        }
    }
}

public struct TaskCapture: Sendable {
    public var task: WorkItem
    public var projectName: String?
    public var parsed = false

    /// Ambiguous input is kept intact. A caller can ask for clarification
    /// or offer to save the original line without applying any shortcuts.
    public var issue: String?

    public init(_ text: String, now: Date = Date(), calendar: Calendar = .current) {
        let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        task = WorkItem(title: source)
        guard !source.isEmpty, source.utf8.count <= 32_768 else { return }
        CaptureSyntax(source, now: now, calendar: calendar).apply(to: &self)
    }

    public static func date(_ token: String, calendar: Calendar = .current) -> Date? {
        let parts = token.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ part in part.utf8.allSatisfy { (48...57).contains($0) } }),
              let y = Int(parts[0]), y > 0, let m = Int(parts[1]), let d = Int(parts[2]),
              let day = calendar.date(from: DateComponents(year: y, month: m, day: d)),
              calendar.component(.month, from: day) == m, calendar.component(.day, from: day) == d else { return nil }
        return day
    }
}

public struct Reminder: Equatable, Sendable {
    /// The shared command and import range. An unset reminder is stored as nil.
    public static let allowedMinutes = 0...10_080
    public let id: UUID
    public let title: String
    public let start: Date
    public let fireAt: Date

    public static func queue(_ tasks: [WorkItem], after now: Date = Date(), limit: Int = 60) -> [Reminder] {
        let future: [Reminder] = tasks.compactMap { task in
            guard !task.isDone, let offset = task.reminder, allowedMinutes.contains(offset),
                  let start = task.start else { return nil }
            let time = start.addingTimeInterval(-Double(offset) * 60)
            guard time > now else { return nil }
            return Reminder(id: task.id, title: task.title, start: start, fireAt: time)
        }
        return Array(future.sorted {
            if $0.fireAt == $1.fireAt { return $0.id.uuidString < $1.id.uuidString }
            return $0.fireAt < $1.fireAt
        }.prefix(max(0, limit)))
    }
}
