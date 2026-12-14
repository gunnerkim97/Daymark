#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func timeOptionsChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a preview window.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("options.sqlite"))
        let local = Workspace(database: db)
        let other = try Database(url: db.url)
        local.tick()
        var hours = WorkHours()
        hours.week = Array(repeating: WorkHoursDay(start: 540, end: 1020), count: 7)
        try db.save(hours)
        let day = Planner().addingDays(1, to: local.now)
        let next = Planner().addingDays(2, to: local.now)
        var appointment = WorkItem(title: "Lunch")
        appointment.day = day
        appointment.minute = 720
        appointment.duration = 60
        try db.storeTask(appointment)
        var item = WorkItem(title: "A draft with context")
        item.day = day
        item.tags = ["kept"]
        item.notes = "Some existing notes"
        item.duration = 45
        local.reload()

        func present() async throws -> SnapshotWindow {
            let sheet = TimeOptionsSheet(task: item, now: local.now) { date, minute in
                item.day = date
                item.minute = minute
            }
            let content = NSHostingView(rootView: sheet.environmentObject(local).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = content
            panel.setFrameOrigin(NSPoint(x: -13010, y: -13010))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(510))
            return panel
        }

        let panel = try await present()
        defer { panel.orderOut(nil) }
        try await click(panel, x: 98, y: 200)
        try expect(item.minute == nil, "Selecting an opening keeps the editor draft intact")
        try await click(panel, x: 506, y: 76)
        try await click(panel, x: 470, y: 32)
        try expect(item.minute == 781 && item.day == day, "Use the second opening with an exact one-minute adjustment")
        try expect(item.tags == ["kept"] && item.notes == "Some existing notes", "Choosing a start preserves the task context")
        let stored = try other.all(WorkItem.self)
        try expect(stored.count == 1 && stored.first?.id == appointment.id, "Choosing a start leaves only the original appointment on disk")
        let selection = SuggestedTime(item: item)
        try db.transaction { try selection.validate(item, in: local, hours: 540..<1020, gap: 0) }
        var taken = WorkItem(title: "Another window")
        taken.day = day
        taken.minute = 800
        taken.duration = 30
        try other.storeTask(taken)
        var rejected = false
        do {
            try db.transaction { try selection.validate(item, in: local, hours: 540..<1020, gap: 0) }
        } catch { rejected = true }
        try expect(rejected, "A conflicting block from a second database connection invalidates the chosen opening")
        local.reload()
        let another = try await present()
        defer { another.orderOut(nil) }
        try await click(another, x: 123, y: 335)
        try await key(another, "\r", code: 36, flags: [])
        try expect(item.day == next && item.minute == 781, "A new day preserves the preferred start when free")
        item.duration = 540
        item.minute = nil
        let blocked = try await present()
        defer { blocked.orderOut(nil) }
        try await key(blocked, "\r", code: 36, flags: [])
        try expect(item.minute == nil, "Return cannot book a nine-hour day into an eight-hour shift")

        item.day = day
        item.duration = 45
        var call = WorkItem(title: "Call")
        call.day = day
        call.minute = 615
        call.duration = 15
        try other.storeTask(call)
        local.reload()
        let keyboard = try await present()
        defer { keyboard.orderOut(nil) }
        try await key(keyboard, "\u{F701}", code: 125, flags: .option)
        try await key(keyboard, "\u{F701}", code: 125, flags: .option)
        try await key(keyboard, "\r", code: 36, flags: [])
        try expect(item.day == day && item.minute == 840, "Repeated Option-Down reaches the third opening before Return")

        item.minute = 540
        let repeated = try await present()
        defer { repeated.orderOut(nil) }
        try await click(repeated, x: 123, y: 335)
        try await key(repeated, "\r", code: 36, flags: [])
        try expect(item.day == next && item.minute == 540, "Return follows the chosen day even when the start time stays identical")

        item.day = day
        item.minute = nil
        let stale = try await present()
        defer { stale.orderOut(nil) }
        try await click(stale, x: 98, y: 200)
        var full = WorkItem(title: "All-day workshop")
        full.day = day
        full.minute = 540
        full.duration = 480
        try other.storeTask(full)
        local.reload()
        try await Task.sleep(for: .milliseconds(510))
        try await key(stale, "\r", code: 36, flags: [])
        try expect(item.day == day && item.minute == nil, "A booked day cannot silently move a chosen start to tomorrow")
    }
}
#endif
