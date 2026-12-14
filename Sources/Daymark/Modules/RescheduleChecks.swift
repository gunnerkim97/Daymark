#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func rescheduleChecks() async throws {
        guard model.isPreview, window is SnapshotWindow,
              let day = TaskCapture.date("2038-03-01") else { throw DaymarkError("Expected a preview window.") }
        var accepted: WorkItem?
        func mount(_ date: Date) async throws -> SnapshotWindow {
            let sheet = RescheduleSheet(date: date) { accepted = $0 }
            let host = NSHostingView(rootView: sheet.environmentObject(model).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13900, y: -13900))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(490))
            return panel
        }

        var first = WorkItem(title: "Interview prep")
        first.day = day
        first.minute = 540
        first.duration = 60
        var second = WorkItem(title: "최종 교정")
        second.day = day
        second.minute = 550
        second.duration = 30
        var solo = WorkItem(title: "Pick up proof")
        solo.day = Planner().addingDays(1, to: day)
        solo.minute = 565
        solo.duration = 20
        for task in [first, second, solo] { try model.db.storeTask(task) }
        model.reload()

        let reopened = try Database(url: model.db.url)
        let original = try reopened.get(WorkItem.self, id: first.id)
        let reserved = try reopened.get(WorkItem.self, id: second.id)
        let panel = try await mount(day)
        defer { panel.orderOut(nil) }
        try await click(panel, x: 39, y: panel.frame.height - 308)
        try await key(panel, "\r", code: 36, flags: [])
        try await key(panel, "\r", code: 36, flags: [])
        try expect(try reopened.get(WorkItem.self, id: first.id) == original && accepted == nil,
                   "Replan preview and repeated Return stop at review")
        try await key(panel, "s", code: 1, flags: .command)
        try expect(try reopened.get(WorkItem.self, id: first.id)?.minute == 585 && accepted?.id == first.id,
                   "Apply the checked block from review and reconnect")
        try expect(try reopened.get(WorkItem.self, id: second.id) == reserved, "Preserve an unchecked conflicting block")
        try await key(window, "z", code: 6, flags: .command)
        try expect(try reopened.get(WorkItem.self, id: first.id) == original, "Undo restores the original overlap")
        panel.orderOut(nil)

        accepted = nil
        let delayed = try await mount(solo.day ?? day)
        defer { delayed.orderOut(nil) }
        try await click(delayed, x: 40, y: delayed.frame.height - 117)
        try await key(delayed, "\r", code: 36, flags: [])
        try await key(delayed, "\u{1b}", code: 53, flags: [])
        try expect(try reopened.get(WorkItem.self, id: solo.id)?.minute == 565 && accepted == nil,
                   "Cancel a return-time preview without changing the task")
        for task in [first, second, solo] { try reopened.delete(WorkItem.self, id: task.id) }
        model.reload()
    }
}
#endif
