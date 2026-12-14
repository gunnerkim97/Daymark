#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func goalChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("goals.sqlite"))
        let read = try Database(url: db.url)
        let local = Workspace(database: db)
        let day = Calendar.current.startOfDay(for: local.now)
        let start = Planner().addingDays(-3, to: day)
        let finish = Planner().addingDays(3, to: day)
        let taskSource = OutcomeGoal.Target(name: "Interviews", source: .tasks, to: 2, tag: "proof")
        let goal = OutcomeGoal(title: "Publish", start: start, end: finish, targets: [taskSource])
        var task = WorkItem(title: "Check names")
        task.completedAt = day
        task.tags = ["PROOF"]
        try db.storeTask(task)
        try db.save(goal)
        let priorTasks = try read.all(WorkItem.self)
        local.reload()
        func show<V: View>(_ view: V) async throws -> SnapshotWindow {
            let content = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = content
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(470))
            return panel
        }
        let widget = try await show(GoalsWidget().frame(width: 254, height: 195))
        defer { widget.orderOut(nil) }
        try await click(widget, x: 71, y: 160)
        try expect(local.page == .goals && local.location.id == goal.id, "Goal widget opens the exact outcome")
        local.go(.dashboard)
        try await click(widget, x: 35, y: 11)
        try expect(local.page == .goals && local.location.id == nil, "All goals opens the list")
        let progress = GoalProgress(goal, now: local.now, tasks: [task])
        var chosen = -1
        let trace = try await show(GoalTrace(progress: progress, choose: { chosen = $0 }).frame(width: 358, height: 102))
        defer { trace.orderOut(nil) }
        try await click(trace, x: 105, y: 51)
        try expect(chosen == 1, "Progress plot uses the full period and selects day two")
        try await click(trace, x: 349, y: 51)
        try expect(chosen == 3, "A future plot location selects the latest reading")
        let detail = try await show(GoalEvidence(progress: progress, reading: progress.readings[0]))
        defer { detail.orderOut(nil) }
        try await click(detail, x: 108, y: detail.frame.height - 231)
        guard case .task(let match, let isNew, _) = local.modal else { throw DaymarkError("Expected a linked task.") }
        try expect(!isNew && match.id == task.id, "An outcome source opens the counted task")
        local.modal = nil
        let freshDetail = try await show(GoalEvidence(progress: progress, reading: progress.readings[0]))
        defer { freshDetail.orderOut(nil) }
        try await click(freshDetail, x: 108, y: 29)
        guard case .task(let draft, let fresh, _) = local.modal else { throw DaymarkError("Expected a matching draft.") }
        try expect(fresh && draft.tags == ["proof"] && draft.day == day && draft.deadline == finish,
                   "A new draft carries the measure tag and goal deadline")
        try expect(try read.all(WorkItem.self) == priorTasks, "Proposing a goal task does not save it")
        local.modal = nil
        let update = try await show(GoalCheckIn(progress: progress))
        defer { update.orderOut(nil) }
        try await click(update, x: 257, y: update.frame.height - 153)
        try await key(update, "s", code: 1, flags: [.command])
        let saved = try read.get(OutcomeGoal.self, id: goal.id)
        try expect(saved?.checkIns.first?.outlook == .confident, "A confidence check-in saves independently of measured progress")
        local.undoNotice()
        try expect(try read.get(OutcomeGoal.self, id: goal.id) == goal, "Undo restores the complete goal history")
    }
}
#endif
