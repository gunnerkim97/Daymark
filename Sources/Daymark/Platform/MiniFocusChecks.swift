#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func miniFocusChecks() async throws {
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
