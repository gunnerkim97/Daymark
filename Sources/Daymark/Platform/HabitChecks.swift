#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func habitChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("habits.sqlite"))
        let local = Workspace(database: db)
        let read = try Database(url: db.url)
        let today = Calendar.current.startOfDay(for: local.now)
        let yesterday = Planner().addingDays(-1, to: today)
        let first = Planner().addingDays(-90, to: today)
        let book = Habit(title: "Practice", unit: "pages", goal: .init(from: first, target: 15))
        try db.save(book)
        local.reload()

        func host<V: View>(_ view: V, width: CGFloat, height: CGFloat) async throws -> SnapshotWindow {
            let content = NSHostingView(rootView: view.frame(width: width, height: height)
                .environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = content
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(560))
            return panel
        }

        let widget = try await host(HabitWidget(), width: 254, height: 196)
        defer { widget.orderOut(nil) }
        try await click(widget, x: 241, y: 148)
        try expect(try read.get(Habit.self, id: book.id)?.logs == [.init(day: today, amount: 1)],
                   "A tap on the habit widget logs a single unit on the local day")
        local.undoNotice()
        try expect(try read.get(Habit.self, id: book.id) == book, "Undo restores the prior daily amount")
        try await Task.sleep(for: .milliseconds(380))
        try await click(widget, x: 75, y: 148)
        try expect(local.page == .habits && local.location.id == book.id && local.selectedDate == today,
                   "Habit name opens the matching habit and day")
        widget.orderOut(nil)

        let report = HabitHistory(habits: [book], now: local.now)
        var chosen = today
        let chart = try await host(HabitCalendar(row: report.rows[0], selected: today, choose: { chosen = $0 }),
                                   width: 646, height: 380)
        defer { chart.orderOut(nil) }
        let offset = (Calendar.current.component(.weekday, from: yesterday) + 5) % 7
        let x: CGFloat = offset == 6 ? 570 : 609
        try await click(chart, x: x, y: 293 - CGFloat(offset) * 28)
        try expect(chosen == yesterday, "A calendar cell selects exactly yesterday")
        let detail = try await host(HabitDetail(row: report.rows[0], date: report.rows[0].days[89],
            choose: { chosen = $0 }, edit: {}, pause: {}, remove: {}), width: 646, height: 205)
        defer { detail.orderOut(nil) }
        try await click(detail, x: 526, y: 52)
        try expect(try read.get(Habit.self, id: book.id)?.logs == [.init(day: yesterday, amount: 1)],
                   "The selected day receives a check-in without changing today")

        var goalTask = WorkItem(title: "Letterpress proof")
        goalTask.completedAt = today
        goalTask.tags = ["print"]
        try db.storeTask(goalTask)
        let goal = Habit(title: "Send a proof", measure: .tasks, tag: "print", goal: .init(from: first))
        try db.save(goal)
        local.reload()
        let tasks = HabitHistory(habits: [goal], now: local.now, tasks: local.tasks)
        let records = try await host(HabitRecords(item: goal, date: tasks.rows[0].current), width: 380, height: 170)
        defer { records.orderOut(nil) }
        try await click(records, x: 91, y: 49)
        guard case .task(let task, let fresh, _) = local.modal else { throw DaymarkError("Expected a contributing task.") }
        try expect(task.id == goalTask.id && !fresh, "The habit source opens the matching completed task")
        local.modal = nil
        local.prefs.disabled.insert(.tasks)
        let off = HabitHistory(habits: [goal], now: local.now, tasks: nil)
        let locked = try await host(HabitDetail(row: off.rows[0], date: off.rows[0].current,
            choose: { _ in }, edit: {}, pause: {}, remove: {}), width: 646, height: 205)
        defer { locked.orderOut(nil) }
        try await click(locked, x: 561, y: 43)
        try expect(local.page == .settings && local.location.section == .modules,
                   "A disabled habit source offers module settings")
    }
}
#endif
