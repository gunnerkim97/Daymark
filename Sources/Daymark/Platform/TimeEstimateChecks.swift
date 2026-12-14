#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func timeEstimateChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a preview window") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("time.sqlite"))
        let project = Project(name: "Proofs")
        var task = WorkItem(title: "색상 확인")
        task.projectID = project.id
        task.duration = 50
        task.completedAt = Date()
        try db.save(project)
        try db.storeTask(task)
        let local = Workspace(database: db)
        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let host = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(420))
            return panel
        }

        var period: ReviewPeriodPicker.Period?
        let picker = try await host(ReviewPeriodPicker(selected: .week) { period = $0 })
        defer { picker.orderOut(nil) }
        try await click(picker, x: picker.frame.width - 32, y: picker.frame.height / 2)
        try expect(period == .time, "Review opens Time log")
        var chosen: UUID?
        let chooser = try await host(FocusTaskPicker(selected: nil, includeCompleted: true) { chosen = $0 })
        defer { chooser.orderOut(nil) }
        try await click(chooser, x: 84, y: 41)
        try expect(chosen == task.id, "Manual log chooser includes a completed task")

        let editor = try await host(TimeEstimateEditor(taskID: task.id, end: local.now))
        defer { editor.orderOut(nil) }
        try await click(editor, x: 294, y: editor.frame.height - 187)
        try await key(editor, "\r", code: 36, flags: [])
        let reopened = try Database(url: db.url)
        guard let entry = try reopened.all(FocusSession.self).first else { throw DaymarkError("No manual entry saved") }
        try expect(entry.taskID == task.id && entry.accumulated == 1800 && entry.isManual, "Duration preset and Return persist a manual entry")
        let report = TimeEstimateReport(through: local.now, tasks: local.tasks, sessions: local.items(FocusSession.self))
        var selected: TimeEstimateFilter?
        let summary = try await host(TimeEstimateSummary(totals: report.totals, compact: false) { selected = $0 }.frame(width: 900))
        defer { summary.orderOut(nil) }
        try await click(summary, x: 815, y: summary.frame.height / 2)
        try expect(selected == .entries, "Period total opens the time log entries")
        try await click(summary, x: 175, y: summary.frame.height - 85)
        try expect(selected == .compared, "Recorded time opens the paired tasks")

        var group: ReviewGroup?
        let projects = try await host(TimeEstimateDetails(report: report, projects: [project.id: project], group: nil,
                                                         filter: .constant(.projects), width: 520,
                                                         chooseGroup: { group = $0; selected = $1 }, show: { _ in }).frame(width: 520))
        defer { projects.orderOut(nil) }
        try await click(projects, x: 70, y: 36)
        try expect(group == .project(project.id) && selected == .compared, "Project opens its compared tasks")
        try await click(projects, x: 472, y: 36)
        try expect(group == .project(project.id) && selected == .entries, "Project period total opens its matching entries")

        guard let row = report.compared.first else { throw DaymarkError("No task to compare") }
        let history = try await host(TimeEstimateHistory(row: row, projects: [project.id: project]) { _ in }.frame(width: 520))
        defer { history.orderOut(nil) }
        try await click(history, x: 180, y: history.frame.height - 25)
        guard case .task(let draft, let isNew, _) = local.modal else { throw DaymarkError("Missing draft from recorded time") }
        try expect(isNew && draft.projectID == project.id && draft.duration == 30 && draft.id != task.id,
                   "Draft starts with the recorded duration and project")
        try expect(try reopened.all(WorkItem.self).count == 1, "Draft waits for the user to save")
        local.modal = nil

        var choice: TimeEstimateSheet?
        let detail = try await host(TimeEstimateEntry(entry: entry, projects: [project.id: project]) { choice = $0 }.frame(width: 520))
        defer { detail.orderOut(nil) }
        try await click(detail, x: 58, y: detail.frame.height / 2)
        guard case .correct(let picked) = choice else { throw DaymarkError("Manual entry editor did not open") }
        try expect(picked == entry, "Manual entry opens its exact correction")
        try await key(detail, "z", code: 6, flags: .command)
        try expect(try reopened.all(FocusSession.self).isEmpty, "Command-Z removes an unchanged manual entry")
    }
}
#endif
