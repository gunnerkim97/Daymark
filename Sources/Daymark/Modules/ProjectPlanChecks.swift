#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func projectPlanChecks() async throws {
        let host = NSHostingView(rootView: ProjectPlanSheet().environmentObject(model).foregroundStyle(.ink).tint(.brand).background(.canvas))
        let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.contentView = host
        panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }
        let original = model.items(Project.self).count
        let initialTasks = model.tasks.count
        try await Task.sleep(for: .milliseconds(550))
        try await click(panel, x: 502, y: 512 - 150)  // Try an example
        try await key(panel, "\r", code: 36, flags: .command)
        try await key(panel, "\r", code: 36, flags: .command)
        try expect(model.items(Project.self).count == original && model.tasks.count == initialTasks, "Review leaves the project and tasks unsaved")
        try await click(panel, x: 190, y: 512 - 292)  // Write captions
        try await Task.sleep(for: .milliseconds(380))
        try await key(panel, "s", code: 1, flags: .command)
        try expect(model.items(Project.self).count == original && model.tasks.count == initialTasks, "Click a reviewed task to return to editing")
        try await key(panel, "\r", code: 36, flags: .command)
        try await key(panel, "\r", code: 36, flags: .command)
        try expect(model.items(Project.self).count == original && model.tasks.count == initialTasks, "Repeated Command-Return stops at review")
        try await key(panel, "s", code: 1, flags: .command)
        try expect(model.items(Project.self).count == original + 1 && model.tasks.count == initialTasks + 4, "Create reviewed project by keyboard")
        try expect(model.page == .projects && model.activeProjectID != nil, "Open project after applying")
        let db = try Database(url: model.db.url)
        let tasks = try db.all(WorkItem.self).filter { $0.projectID == model.activeProjectID }
        try expect(tasks.count == 4 && tasks[2].waitsFor == [tasks[0].id,tasks[1].id] && tasks[3].waitsFor == [tasks[2].id],
                   "Task links survive reconnect")
        guard let id = model.activeProjectID else { throw DaymarkError("Missing created project") }
        var preferences = model.prefs
        preferences.pin(BoardItem(.projects, id))
        let layout = DashboardLayout(name: "Pinned plan", from: preferences)
        try db.save(layout)
        var protected = false
        do { try ProjectPlanSheet.checkPins(for: id, in: db) }
        catch { protected = true }
        try expect(protected, "A new dashboard pin protects a planned project")
        try db.delete(DashboardLayout.self, id: layout.id)
        try await key(window, "z", code: 6, flags: .command)
        try expect(model.items(Project.self).count == original && model.tasks.count == initialTasks, "Undo project and tasks with Command-Z")
        model.go(.dashboard)
    }
}
#endif
