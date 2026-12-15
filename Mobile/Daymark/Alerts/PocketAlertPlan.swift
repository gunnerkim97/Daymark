import Foundation

/// A title-free projection of the same civil dates and offsets used by the Mac.
/// Keeping the fire time in the identifier invalidates a tap on a moved alert.
struct PocketAlertPlan: Sendable {
    struct Notice: Equatable, Sendable {
        let identifier: String
        let fireAt: Date

        init(_ reminder: Reminder) {
            identifier = PocketAlertPlan.prefix + reminder.id.uuidString + "." +
                String(Int64(reminder.fireAt.timeIntervalSince1970))
            fireAt = reminder.fireAt
        }
    }

    static let limit = 60
    private static let prefix = "daymark.mobile.task."
    let upcoming: [Notice]
    let more: Bool
    let cancel: [String]
    let clear: [String]
    let add: [Notice]

    init(tasks: [WorkItem], enabled: Bool, now: Date, pending: [String], delivered: [String]) {
        let reminders = enabled ? Reminder.queue(tasks.filter(Self.valid), after: now, limit: Self.limit + 1) : []
        let next = reminders.prefix(Self.limit).map(Notice.init)
        upcoming = next
        more = reminders.count > Self.limit
        let wanted = Set(next.map(\.identifier))
        let existing = Set(pending)
        cancel = pending.filter { $0.hasPrefix(Self.prefix) && !wanted.contains($0) }
        add = next.filter { !existing.contains($0.identifier) }

        // Keep an already delivered reminder until the task changes, even
        // though its fire time is no longer in the future.
        let owned = delivered.filter { $0.hasPrefix(Self.prefix) }
        let ids = Set(owned.compactMap(Self.taskID))
        if enabled && !ids.isEmpty {
            let valid = Set(tasks.lazy.filter { ids.contains($0.id) }.compactMap(Self.identifier))
            clear = owned.filter { !valid.contains($0) }
        } else {
            clear = owned
        }
    }

    private static func valid(_ item: WorkItem) -> Bool {
        guard let offset = item.reminder, let minute = item.minute else { return false }
        return !item.isDone && Reminder.allowedMinutes.contains(offset) && (0..<1440).contains(minute)
    }

    static func identifier(for item: WorkItem) -> String? {
        guard valid(item), let reminder = Reminder.queue([item], after: .distantPast).first else { return nil }
        return Notice(reminder).identifier
    }

    static func taskID(in identifier: String) -> UUID? {
        guard identifier.hasPrefix(prefix) else { return nil }
        return UUID(uuidString: String(identifier.dropFirst(prefix.count).prefix(36)))
    }
}
