#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func taskBoardChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden fixture.") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try Database(url: dir.appendingPathComponent("test.sqlite"))
        let local = Workspace(database: db)
        let read = try Database(url: db.url)
        var task = WorkItem(title: "작업 중")
        task.day = TaskCapture.date("2030-05-15")
        task.minute = 780
        task.progress = .doing
        try db.storeTask(task)
        local.reload()
        func panel(width: CGFloat, page: Bool = false) async throws -> SnapshotWindow {
            let board = Group {
                if page { TasksPage() }
                else { TaskBoard(items: [task], sort: "Plan", search: .constant("")) }
            }
                .environmentObject(local).foregroundStyle(.ink).tint(.brand).frame(width: width, height: 460)
            let host = NSHostingView(rootView: board)
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(430))
            return panel
        }
        func checkDraft(_ expected: TaskProgress, isNew: Bool) -> Bool {
            guard case .task(let value, let new, _) = local.modal else { return false }
            return new == isNew && (isNew || value.id == task.id) && value.progress == expected
        }
        let regular = try await panel(width: 1040)
        defer { regular.orderOut(nil) }
        try await click(regular, x: 489, y: 397)
        try expect(checkDraft(.doing, isNew: true), "Board creates an In progress draft without a write")
        local.modal = nil
        try await click(regular, x: 345, y: 352)
        try expect(checkDraft(.doing, isNew: false), "Board card opens the selected task")
        local.modal = nil
        try await click(regular, x: 297, y: 352)
        try expect(try read.get(WorkItem.self, id: task.id)?.isDone == true, "Board circle completes one task")
        local.undoNotice()
        let restored = try read.get(WorkItem.self, id: task.id)
        try expect(restored?.progress == .doing && restored?.minute == 780 && restored?.isDone == false,
                   "Undo keeps the task’s schedule and stage")
        regular.orderOut(nil)
        let small = try await panel(width: 576)
        defer { small.orderOut(nil) }
        try await click(small, x: 244, y: 408)
        try await Task.sleep(for: .milliseconds(380))
        try await click(small, x: 549, y: 362)
        try expect(checkDraft(.hold, isNew: true), "Narrow board jumps to On hold and prepares the correct draft")
        local.modal = nil
        try expect(try read.all(WorkItem.self).count == 1, "Opening a stage draft never saves it")
        small.orderOut(nil)
        local.go(.tasks, section: .progressBoard)
        let page = try await panel(width: 885, page: true)
        defer { page.orderOut(nil) }
        try await click(page, x: 865, y: 442)
        try expect(local.location.section == .main, "Switching to List clears the board route")
        local.go(.tasks, section: .progressBoard)
        let saved = TaskViewRule.starters[0]
        local.showTaskGroup(saved.id)
        try await Task.sleep(for: .milliseconds(400))
        try expect(local.location.section == .progressBoard && local.selection == saved.id,
                   "The board opens the selected saved view")
        try await click(page, x: 866, y: 392)
        try expect(local.location.section == .progressBoard && local.selection == nil, "Clear view keeps the board")
        let project = Project(name: "Proofs")
        try db.save(project)
        local.reload()
        local.showTaskGroup(project.id)
        try await Task.sleep(for: .milliseconds(280))
        try expect(local.location.section == .progressBoard && local.selection == project.id,
                   "Project filter retains its ID")
        try await click(page, x: 861, y: 442)
        try expect(local.location.section == .main && local.selection == project.id, "List keeps the same project")
        local.showTaskGroup(saved.id)
        try expect(local.location.section == .main && local.selection == saved.id, "Saved views opened on a list stay in list mode")
    }
}
#endif
