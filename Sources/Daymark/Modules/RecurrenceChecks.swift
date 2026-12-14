#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func recurrenceChecks() async throws {
        func mount<Content: View>(_ content: Content) async throws -> SnapshotWindow {
            let host = NSHostingView(rootView: content.environmentObject(model).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13500, y: -13500))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(490))
            return panel
        }
        let baseline = model.tasks.count
        var task = WorkItem(title: "다음 호 점검")
        task.day = TaskCapture.date("2027-01-04")
        task.deadline = TaskCapture.date("2027-01-06")
        task.minute = 535
        task.steps = [Step(title: "Review order")]
        task.steps[0].isDone = true
        try task.setRecurrence(.weekly, options: Recurrence(every: 2, weekdays: [.mon, .wed, .fri], remaining: 5))
        try model.db.storeTask(task)
        model.reload()
        guard let stored = model.item(WorkItem.self, id: task.id) else { throw DaymarkError("Missing repeat fixture.") }
        var edits: WorkItem?
        let editor = try await mount(RecurrenceEditor(item: stored, now: model.now) { edits = $0 })
        defer { editor.orderOut(nil) }
        try await click(editor, x: 122, y: editor.frame.height - 186)
        try await key(editor, "\r", code: 36, flags: [])
        try expect(edits?.recurrence?.weekdays == [.mon, .tue, .wed, .fri], "Choose weekdays and review the in-memory draft")
        try expect(try model.db.get(WorkItem.self, id: task.id) == stored, "Repeat preview leaves the task unchanged")
        var moved: WorkItem?
        let later = Planner().addingDays(5, to: stored.day ?? model.now)
        let skipped = try await mount(RecurrenceAdvanceView(item: stored, now: later, back: {}) { moved = $0 })
        defer { skipped.orderOut(nil) }
        try await click(skipped, x: 65, y: skipped.frame.height - 106) // Next date, instead of catch-up.
        try await key(skipped, "\r", code: 36, flags: [])
        try expect(moved?.id == task.id && moved?.day == TaskCapture.date("2027-01-06") && moved?.steps == task.steps,
                   "Skip preview preserves identity and checked steps")
        try expect(try model.db.get(WorkItem.self, id: task.id) == stored, "Skip draft needs an explicit task save")
        let detail = try await mount(TaskEditor(initial: stored, isNew: false))
        defer { detail.orderOut(nil) }
        try await click(detail, x: 138, y: 36)
        let second = try Database(url: model.db.url)
        guard let nextID = try second.get(WorkItem.self, id: task.id)?.nextID,
              let next = try second.get(WorkItem.self, id: nextID) else {
            throw DaymarkError("Task details did not create the reviewed date.")
        }
        try expect(next.day == moved?.day && !next.isDone && next.steps.first?.isDone == false,
                   "Complete in details and verify the next repeat after reconnect")
        try await key(window, "z", code: 6, flags: .command)
        try expect(try second.get(WorkItem.self, id: task.id) == stored && model.tasks.count == baseline + 1,
                   "Undo completion removes only the generated copy")
        try second.delete(WorkItem.self, id: task.id)
        model.reload()
    }
}
#endif
