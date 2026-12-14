#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func forecastChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("forecast.sqlite"))
        let local = Workspace(database: db)
        let read = try Database(url: db.url)
        local.tick()
        var hours = WorkHours()
        hours.week = Array(repeating: WorkHoursDay(start: 540, end: 1020), count: 7)
        try db.save(hours)
        let planner = Planner()
        let today = Calendar.current.startOfDay(for: local.now)
        let second = planner.addingDays(1, to: today)
        var item = WorkItem(title: "Review the cover")
        item.createdAt = today
        item.day = second
        item.minute = 540
        item.duration = 30
        try db.storeTask(item)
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
            try await Task.sleep(for: .milliseconds(580))
            return panel
        }

        local.go(.dashboard)
        let widget = try await host(ForecastWidget(), width: 254, height: 196)
        defer { widget.orderOut(nil) }
        try await click(widget, x: 53, y: 98)
        try expect(local.page == .forecast && local.selectedDate == second, "Forecast bar opens precisely the second day")
        local.go(.dashboard)
        try await click(widget, x: 57, y: 10)
        try expect(local.page == .forecast && local.location.section == .forecastTrial,
                   "Forecast action opens the trial without a write")
        widget.orderOut(nil)
        let small = try await host(ForecastPage(), width: 576, height: 460)
        defer { small.orderOut(nil) }
        try await click(small, x: 82, y: 271)
        let reviewedAt = local.now
        let revision = local.revision
        try await click(small, x: 495, y: 116)
        // ForecastTrial rechecks the clock before handing off an opening.
        // A minute boundary invalidates the first preview even on a quiet Mac.
        if local.now != reviewedAt, local.revision == revision {
            try expect(local.modal == nil && (try read.all(WorkItem.self)) == [item],
                       "The changed clock blocks an outdated opening without a write")
            try await Task.sleep(for: .milliseconds(400))
            try await click(small, x: 495, y: 116)
        }
        guard case .task(let draft, let isNew, _) = local.modal else { throw DaymarkError("The trial did not open a draft.") }
        try expect(isNew && draft.duration == 30 && draft.day != nil && draft.minute != nil &&
                   draft.deadline == planner.addingDays(6, to: local.now), "A compact forecast draft keeps the reviewed time, duration and deadline")
        local.modal = nil
        try expect(try read.all(WorkItem.self) == [item], "A forecast is read-only until the task editor saves")
        local.prefs.disabled.insert(.tasks)
        try await click(small, x: 495, y: 116)
        try expect(local.modal == nil, "A disabled Tasks module cannot start a forecast draft")
        local.prefs.disabled.remove(.tasks)
        local.go(.forecast, date: second)
        try await Task.sleep(for: .milliseconds(380))
        try await click(small, x: 509, y: 294)
        try expect(local.page == .planner && local.selectedDate == second, "The selected date survives the handoff to Planner")
        small.orderOut(nil)

        item.progress = .hold
        item.minute = nil
        try db.storeTask(item)
        local.reload()
        local.go(.dashboard)
        let warning = try await host(ForecastWidget(), width: 254, height: 196)
        defer { warning.orderOut(nil) }
        try await click(warning, x: 76, y: 13)
        try expect(local.page == .forecast && local.location.section == .forecastConcerns,
                   "A held item opens Needs review from the dashboard")
        let details = try await host(ForecastPage(), width: 930, height: 600)
        defer { details.orderOut(nil) }
        try await click(details, x: 692, y: 413)
        guard case .task(let held, let fresh, _) = local.modal else { throw DaymarkError("The review card did not open its task.") }
        try expect(!fresh && held == item, "Needs review opens the original task without changing progress")
        details.orderOut(nil)

        local.modal = nil
        local.go(.forecast, section: .forecastTrial)
        let trial = try await host(ForecastPage(), width: 576, height: 460)
        defer { trial.orderOut(nil) }
        try await click(trial, x: 499, y: 343)
        try await click(trial, x: 106, y: 270)
        guard case .task(let reviewed, _, _) = local.modal else { throw DaymarkError("The trial count did not open review.") }
        try expect(reviewed == item, "A narrow trial links directly to the unresolved task list")
    }
}
#endif
