#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    /// Exercise only the notification plan and routing. Preview workspaces
    /// never ask macOS for permission or enqueue a real notification.
    func notificationAccessChecks() throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("alerts.sqlite"))
        let local = Workspace(database: db)
        let other = try Database(url: db.url)
        var task = WorkItem(title: "Synthetic reminder")
        task.day = Planner().addingDays(2, to: Date())
        task.minute = 600
        task.reminder = 10
        try other.storeTask(task)
        try FocusService(database: other).start(.work(task.id), minutes: 20)
        local.reload()
        try expect(local.pendingTaskReminders.isEmpty && local.pendingFocusAlert == nil, "Notifications start off")
        local.prefs.alerts = true
        local.prefs.hiddenWidgets.formUnion([.tasks, .focus])
        try expect(local.pendingTaskReminders.map(\.id) == [task.id] && local.pendingFocusAlert?.body == task.title,
                   "Hiding widgets leaves permitted task and Focus alerts intact")
        let id = task.id.uuidString
        local.prefs.disabled.insert(.tasks)
        var prepared = false
        local.openAlert(taskID: id) { prepared = true; return true }
        try expect(local.pendingTaskReminders.isEmpty && local.pendingFocusAlert?.body == "Focus session complete",
                   "An active Focus timer can finish without disclosing the disabled task")
        try expect(!prepared && local.alertDestination(taskID: id) == nil && local.modal == nil,
                   "A retained task notification cannot reopen a disabled task")
        local.prefs.disabled.insert(.focus)
        local.openAlert(taskID: nil)
        try expect(local.pendingFocusAlert == nil && local.page == .dashboard,
                   "Disabled Focus blocks alerts and old links even for a timer started externally")
        var restored = local.prefs
        restored.disabled = []
        try other.save(restored)
        local.reload()
        try expect(local.pendingTaskReminders.count == 1 && local.pendingFocusAlert?.body == task.title,
                   "A restored preference rechecks each independent grant")
        local.openAlert(taskID: id)
        if case .task(let shown, _, _) = local.modal {
            try expect(shown.id == task.id, "Reminder opens this task")
        } else { throw DaymarkError("Expected an authorized task reminder destination.") }
        local.modal = nil
        restored.alerts = false
        try other.save(restored)
        local.reload()
        local.openAlert(taskID: id)
        try expect(local.pendingTaskReminders.isEmpty && local.pendingFocusAlert == nil && local.modal == nil,
                   "Revoked notification access takes effect on reload")
    }

    func miniFocusChecks() async throws {
        try notificationAccessChecks()
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("timer.sqlite"))
        let local = Workspace(database: db)
        let other = try Database(url: db.url)
        var item = WorkItem(title: "Riverside interview")
        item.steps = [Step(title: "Pick two quotes"), Step(title: "Check names")]
        try db.storeTask(item)
        local.reload()
        let primary = NSRect(x: 0, y: 0, width: 1360, height: 740)
        let left = NSRect(x: -1360, y: 24, width: 1360, height: 740)
        let outside = NSPoint(x: -1290, y: 525)
        let size = MiniFocus.size(false)
        func adjusted(_ visible: [NSRect]) -> NSPoint {
            MiniFocusController.position(outside, size: size, screens: visible, fallback: primary)
        }
        try expect(adjusted([primary, left]) == outside, "Mini Focus stays on the chosen left-hand display")
        try expect(primary.contains(NSRect(origin: adjusted([primary]), size: size)),
                   "A disconnected display returns Mini Focus to the visible desktop")
        var opened: UUID?
        var resized = 0
        func host(_ compact: Bool) async throws -> SnapshotWindow {
            let view = MiniFocus(taskID: item.id, compact: compact, resize: { resized += 1 }, open: { opened = $0 })
                .environmentObject(local).tint(.brand).foregroundStyle(.ink)
            let host = NSHostingView(rootView: view)
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(400))
            return panel
        }
        let panel = try await host(false)
        defer { panel.orderOut(nil) }
        try await click(panel, x: 39, y: 24)
        let start = try other.all(FocusSession.self).first
        try expect(start?.taskID == item.id && start?.paused == false, "Mini Focus starts the chosen task in the shared clock")
        try await click(panel, x: 23, y: 73)
        try expect(try other.get(WorkItem.self, id: item.id)?.steps[0].isDone == true, "The panel checks the next step")
        try await click(panel, x: 274, y: 73)
        try expect(try other.get(WorkItem.self, id: item.id)?.steps[0].isDone == false, "Undo restores the checked step")
        try await click(panel, x: 48, y: 24)
        try expect(try other.all(FocusSession.self).first?.paused == true, "Pause from the expanded panel")
        try await click(panel, x: 254, y: 24)
        try await click(panel, x: 288, y: 24)
        try expect(opened == item.id && resized == 1, "Open returns to the current task and collapse preserves it")
        let small = try await host(true)
        defer { small.orderOut(nil) }
        try await click(small, x: 159, y: 24)
        try expect(try other.all(FocusSession.self).first?.paused == false, "Resume from the timer-only view")
        try await click(small, x: 198, y: 24)
        small.orderOut(nil)
        try expect(resized == 2 && local.currentSession?.id == start?.id, "Expanding the clock preserves session identity")
        try await click(panel, x: 125, y: 24)
        try expect(try other.all(FocusSession.self).first?.active == false && other.get(WorkItem.self, id: item.id)?.isDone == false,
                   "Finish saves elapsed work and leaves the task open")
        try await click(panel, x: 196, y: 24)
        try expect(local.currentSession?.isBreak == true, "Rest starts a five-minute break without another work entry")
        try await click(panel, x: 126, y: 24)
        try expect(try local.currentSession == nil && other.all(FocusSession.self).count == 1,
                   "Finishing the break keeps it out of the time log")
    }
}
#endif
