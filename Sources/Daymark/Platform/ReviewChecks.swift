#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func reviewChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a preview window") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try Database(url: root.appendingPathComponent("review.sqlite"))
        try ExamplePack.add(to: source, full: true)
        let local = Workspace(database: source)
        guard let field = local.items(ExamplePack.self).first?.projectIDs.first else { throw DaymarkError("No project") }
        let today = Calendar.current.startOfDay(for: local.now)
        let week = ReviewWeek(through: today, tasks: local.tasks, sessions: local.items(FocusSession.self), reflections: [])
        let report = ReviewData(week: week, projects: local.projects, selected: nil)
        let metrics: [ReviewMetric] = [.completed, .focus, .unfinished]
        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let host = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(400))
            return panel
        }

        for width: CGFloat in [234, 300, 530, 950] {
            let panel = try await host(ReviewWidget().frame(width: width, height: 200))
            defer { panel.orderOut(nil) }
            try await click(panel, x: width - 28, y: 178)
            try expect(local.page == .review && local.location.section == .reviewFocus, "Focus total \(width)")
            try await click(panel, x: 25, y: 178)
            try expect(local.page == .review && local.location.section == .main && local.selectedDate == nil, "Completion total \(width)")
            for index in [0, 3, 6] {
                try await click(panel, x: width * (CGFloat(index) + 0.5) / 7, y: 70)
                try expect(local.selectedDate == week.days[index].day, "Widget day \(index) at \(width)")
            }
        }

        var mode: ReviewMetric?
        var selected: Date?
        var prior: Bool?
        let chart = try await host(ReviewComparison(report: week, metrics: metrics, metric: .completed, selected: nil,
                                                     compact: false, pick: { mode = $0; prior = $1 },
                                                     choose: { selected = $0 }).frame(width: 935))
        defer { chart.orderOut(nil) }
        try await click(chart, x: 90, y: 84)
        try expect(mode == .focus && prior == false, "Weekly focus comparison")
        try await click(chart, x: 296, y: 42)
        try expect(mode == .unfinished && prior == true, "Prior week count uses prior period")
        try await click(chart, x: 405, y: 98)
        try expect(selected == week.days[0].day, "Chart first day")
        try await click(chart, x: 878, y: 68)
        try expect(selected == week.days[6].day, "Chart last day")

        var group: ReviewGroup?
        let projects = try await host(ReviewProjects(data: report, metric: .completed, metrics: metrics) {
            group = $0
            mode = $1
        }.frame(width: 935))
        defer { projects.orderOut(nil) }
        try await click(projects, x: 80, y: 150)
        try expect(group == .project(field) && mode == .completed, "Open first project from its bar")
        try await click(projects, x: 900, y: 150)
        try expect(group == .project(field) && mode == .unfinished, "Unfinished count chooses correct project filter")
        try await click(projects, x: 70, y: 34)
        try expect(group == .openFocus && mode == .focus, "Open timers have their own group")

        let day = week.days[6]
        guard day.unfinished.count >= 2, !day.completed.isEmpty, !day.sessions.isEmpty else {
            throw DaymarkError("Incomplete Review fixture")
        }
        let evidence = try await host(ReviewEvidence(days: [day], data: report, metric: .completed, daily: true,
                                                       openDay: { _ in }, editSession: { _ in }).frame(width: 520))
        defer { evidence.orderOut(nil) }
        try await click(evidence, x: 96, y: 35)
        guard case .task(let row, let isNew, _) = local.modal else { throw DaymarkError("No task opened") }
        try expect(row.id == day.completed.first?.id && !isNew, "Exact completion opens for editing")
        local.modal = nil
        var edited: FocusSession?
        let focus = try await host(ReviewEvidence(days: [day], data: report, metric: .focus, daily: true,
                                                    openDay: { _ in }, editSession: { edited = $0 }).frame(width: 520))
        defer { focus.orderOut(nil) }
        try await click(focus, x: 96, y: 35)
        try expect(edited?.id == day.sessions.first?.id, "Exact session note opens")

        let carry = try await host(ReviewCarrySheet(tasks: day.unfinished, now: local.now))
        defer { carry.orderOut(nil) }
        try await click(carry, x: 43, y: carry.frame.height - 137)
        try await key(carry, "\r", code: 36, flags: [])
        let untouched = day.unfinished[0]
        let moved = day.unfinished[1]
        try expect(local.item(WorkItem.self, id: untouched.id) == untouched, "Carry preserves unchecked task")
        let db = try Database(url: local.db.url)
        let persisted = try db.get(WorkItem.self, id: moved.id)
        try expect(persisted?.day == Planner().addingDays(1, to: today) && persisted?.minute == nil, "Return moves and persists selected tasks")
        try await key(carry, "z", code: 6, flags: .command)
        try expect(local.item(WorkItem.self, id: moved.id) == moved, "Command-Z restores original time")

        var saved = DailyRecord(day: today)
        saved.win = "Cover chosen"
        saved.next = "Call Mina"
        try local.db.save(saved)
        local.reload()
        let reflection = try await host(ReflectionEditor(day: today, original: saved, examples: day))
        defer { reflection.orderOut(nil) }
        try await click(reflection, x: 32, y: 65)
        try await click(reflection, x: 413, y: 35)
        try expect(try db.all(WorkItem.self).contains { $0.title == saved.next && $0.day == Planner().addingDays(1, to: today) }, "Reflection task and persistence")
        let preview = report.note(range: "Week", metrics: metrics)
        try expect(preview.body.contains(row.title) && preview.body.contains(ReviewMetric.completed.spoken(week.totals.completed)), "Review draft shows selected evidence")
        try expect(try !db.all(Note.self).contains { $0.id == preview.id }, "Draft stays unsaved")

        var disabled = local.prefs
        disabled.disabled.insert(.tasks)
        local.prefs = disabled
        let focusOnly = try await host(ReviewWidget().frame(width: 234, height: 200))
        defer { focusOnly.orderOut(nil) }
        try await click(focusOnly, x: 14, y: 66)
        try expect(local.selectedDate == week.days[0].day && local.location.section == .reviewFocus, "Focus-only widget day")
        disabled.disabled.insert(.focus)
        local.prefs = disabled
        let journal = try await host(ReviewWidget().frame(width: 234, height: 200))
        defer { journal.orderOut(nil) }
        try await click(journal, x: 14, y: 66)
        try expect(local.selectedDate == week.days[0].day && local.location.section == .main, "Zero-reflection day")
    }
}
#endif
