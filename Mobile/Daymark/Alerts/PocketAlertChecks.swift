#if DEBUG
import Foundation

/// Pure scheduling fixtures. No notification center, settings or real store.
enum PocketAlertChecks {
    static func run(passed: (String) -> Void) throws {
        func check(_ condition: Bool, _ description: String) throws {
            guard condition else { throw DaymarkError("Check failed for " + description) }
            passed(description)
        }

        let calendar = Calendar.current
        guard let day = calendar.date(from: DateComponents(year: 2032, month: 1, day: 2)) else {
            throw DaymarkError("Missing sample reminder day.")
        }
        let now = day.addingTimeInterval(-36 * 3600)
        let foreign = "daymark.focus"
        var task = WorkItem(title: "Private draft")
        task.day = day
        task.minute = 5
        task.reminder = 15
        func plan(_ tasks: [WorkItem], pending: [String] = [], delivered: [String] = [],
                  enabled: Bool = true, asOf date: Date? = nil) -> PocketAlertPlan {
            PocketAlertPlan(tasks: tasks, enabled: enabled, now: date ?? now,
                            pending: pending + [foreign], delivered: delivered + [foreign])
        }

        let initial = plan([task])
        guard let alert = initial.upcoming.first else { throw DaymarkError("Missing task alert fixture.") }
        let key = alert.identifier
        try check(initial.add == [alert] && alert.fireAt == day.addingTimeInterval(-600) &&
                  !key.contains(task.title) && PocketAlertPlan.taskID(in: key) == task.id,
                  "a mobile reminder crosses midnight and its identifier omits the title")

        var renamed = task
        renamed.title = "Edited elsewhere"
        var moved = task
        moved.minute = 65
        let unchanged = plan([renamed], pending: [key])
        let replaced = plan([moved], pending: [key], delivered: [key])
        try check(unchanged.add.isEmpty && unchanged.cancel.isEmpty &&
                  replaced.add.count == 1 && replaced.add.first?.identifier != key &&
                  replaced.cancel == [key] && replaced.clear == [key],
                  "retitling avoids duplicates and a remote time change replaces the stale alert")

        var done = task
        done.completedAt = now
        var untimed = task
        untimed.minute = nil
        var invalid = task
        invalid.reminder = -1
        let cleared = [plan([], pending: [key], delivered: [key]),
                       plan([task], pending: [key], delivered: [key], enabled: false),
                       plan([done, untimed, invalid], pending: [key], delivered: [key])]
        try check(cleared.allSatisfy { $0.add.isEmpty && $0.cancel == [key] && $0.clear == [key] },
                  "deletion, opt-out and completion clear only task alerts")

        let expired = plan([task], delivered: [key], asOf: alert.fireAt)
        try check(expired.add.isEmpty && expired.clear.isEmpty && plan([task]).add == [alert],
                  "a delivered reminder stays readable without reissuing and a future reopened task reschedules")

        let batch = (0...PocketAlertPlan.limit).map { index -> WorkItem in
            var item = WorkItem(title: "Planned task")
            item.day = day
            item.minute = 100 + index
            item.reminder = 0
            return item
        }
        let full = plan(batch.reversed())
        let refill = plan(batch, pending: full.upcoming.map(\.identifier), asOf: full.upcoming.first?.fireAt)
        try check(full.more && full.upcoming.count == PocketAlertPlan.limit && !refill.more &&
                  refill.add.count == 1 && refill.add.first?.identifier == batch.last.flatMap(PocketAlertPlan.identifier),
                  "the earliest 60 reminders queue first and the next enters when space opens")
    }
}
#endif
