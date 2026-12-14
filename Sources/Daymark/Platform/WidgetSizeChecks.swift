#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

extension InteractionChecks {
    func widgetSizeChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected an invisible widget fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("sizes.sqlite"))
        let local = Workspace(database: db)
        let second = try Database(url: db.url)
        try checkSizePersistence(local, second: second)
        try await checkSizeChanges(local, second: second)
        try await checkMosaicClicks(local)
        try await checkWritingGlances(local)
        try await checkGlanceControls(local)
    }

    private func checkSizePersistence(_ local: Workspace, second: Database) throws {
        let standard = Preferences()
        let tasks = BoardItem(.tasks)
        let focus = BoardItem(.focus)
        let extra = BoardItem(companionFor: .tasks)
        let note = BoardItem(.library, UUID())
        let pin = BoardItem(taskID: UUID())
        let paired = ModuleID.features.filter { BoardItem($0).styles.count > 1 }
        let split = paired.allSatisfy { module in
            var sample = standard
            let first = BoardItem(module)
            let second = BoardItem(companionFor: module)
            sample.show(first, visible: true)
            sample.setSize(.tall, for: first)
            guard sample.size(first) == .tall else { return false }
            sample.setCompanion(for: module, visible: true)
            let separate = sample.visibleBoard.contains(second) && sample.style(first) != sample.style(second)
                && sample.size(first) == .standard && !sample.sizes(second).contains(.tall)
            sample.setCompanion(for: module, visible: false)
            return separate && !sample.visibleBoard.contains(second) && sample.sizes(first).contains(.large)
        }
        try expect(paired.count >= 12 && split, "Every two-view module can combine or separate its views")
        let data = try Database.encoder().encode(DashboardLayout(name: "Legacy", from: standard))
        let legacy = try Database.decoder().decode(DashboardLayout.self, from: data)
        var prefs = legacy.applying(to: standard)
        try expect(legacy.widgetSizes == nil && prefs.size(tasks) == .wide && prefs.size(focus) == .standard,
                   "An older layout restores the original one- and two-column sizes")
        prefs.widgetSizes = ["future": "futureSize", tasks.id: "futureSize", pin.id: "large"]
        try expect(prefs.size(tasks) == .wide && prefs.size(pin) == .standard,
                   "Unknown and incompatible sizes fall back without dropping the saved keys")
        prefs.pin(note)
        prefs.pin(pin)
        prefs.setSize(.glance, for: pin)
        prefs.setSize(.large, for: note)
        prefs.setSize(.tall, for: tasks)
        prefs.setSize(.glance, for: focus)
        prefs.setStyle(.progress, for: tasks)
        prefs.setCompanion(for: .tasks, visible: true)
        prefs.setCompanion(for: .tasks, visible: true)
        prefs.setSize(.wide, for: extra)
        try expect(prefs.size(tasks) == .standard && prefs.style(tasks) == .progress && prefs.style(extra) == .standard &&
                   prefs.visibleBoard.filter { $0 == extra }.count == 1 && prefs.size(extra) == .wide,
                   "Splitting a tall widget creates its other view exactly once")
        prefs.reposition(extra, at: note)
        prefs.show(tasks, visible: false)
        prefs.disabled.insert(.tasks)
        try expect(!prefs.visibleBoard.contains(extra) && !prefs.visibleBoard.contains(pin),
                   "A module switch hides both views and every pin")
        prefs.disabled.remove(.tasks)
        try expect(prefs.visibleBoard.contains(extra) && !prefs.visibleBoard.contains(tasks) && prefs.size(pin) == .glance,
                   "Each view keeps its own position, visibility and size")
        let layout = DashboardLayout(name: "Reading desk", from: prefs)
        try local.db.save(layout)
        guard let saved = try second.get(DashboardLayout.self, id: layout.id) else { throw DaymarkError("Missing layout") }
        try expect(saved.applying(to: standard) == prefs && prefs.widgetSizes?["future"] == "futureSize",
                   "Mixed layouts survive a database round trip and keep unrecognized settings")
        prefs.unpin(note)
        try expect(prefs.widgetSizes?[note.id] == nil && prefs.size(pin) == .glance, "Unpin removes only its own size")
        let estimates = BoardItem(.review)
        let reading = BoardItem(companionFor: .routines)
        prefs.setSize(.large, for: estimates)
        prefs.setCompanion(for: .routines, visible: true)
        prefs.disabled.formUnion([.focus, .library])
        try expect(prefs.size(estimates) == .wide && !prefs.visibleBoard.contains(reading),
                   "Disabled dependencies collapse a combined view and hide a reading companion")
        prefs.disabled.subtract([.focus, .library])
        try expect(prefs.size(estimates) == .large && prefs.style(reading) == .reading && prefs.visibleBoard.contains(reading),
                   "Restoring dependencies brings the two widgets back")
        local.prefs = standard
        local.resizeWidget(tasks, to: .large)
        let before = local.prefs
        local.changeCompanion(.tasks, add: true)
        try expect(local.prefs.size(tasks) == .wide && local.prefs.visibleBoard.contains(extra),
                   "A large widget splits into independently sized live views")
        local.undoNotice()
        try expect(local.prefs == before, "Undo split restores a single large widget")
        var changed = before
        changed.setSize(.glance, for: tasks)
        try second.save(changed)
        local.resizeWidget(tasks, to: .tall)
        try expect(local.prefs == changed, "A stale size change keeps the more recent dashboard")
        local.prefs = prefs
        let separate = local.prefs
        local.combineWidgets(.tasks, as: .tall)
        try expect(local.prefs.size(tasks) == .tall && local.prefs.style(tasks) == .progress &&
                   local.prefs.visibleBoard.contains(tasks) && !local.prefs.board.contains(extra),
                   "Combining keeps the selected style and reveals the main card")
        local.undoNotice()
        try expect(local.prefs == separate, "Undo combine restores separate views, visibility, sizes and positions")
        local.prefs = standard
        local.chooseDashboard(saved)
        local.prefs.setSize(.glance, for: extra)
        local.undoNotice()
        try expect(local.prefs.size(extra) == .glance, "Undo layout keeps a later change to a companion size")
        local.prefs = standard
    }

    private func checkSizeChanges(_ local: Workspace, second: Database) async throws {
        let task = BoardItem(.tasks)
        let other = BoardItem(companionFor: .tasks)
        let focus = BoardItem(.focus)
        let row = WidgetEditorRow(item: task, first: true, last: false, highlight: false) {}
        let options = try await stylePanel(row.frame(width: 500), in: local)
        defer { options.orderOut(nil) }
        try await click(options, x: 476, y: 25)
        try expect(local.prefs.visibleBoard.contains(other) && local.prefs.style(other) == .progress,
                   "The plus button adds the other task view")
        options.orderOut(nil)
        local.resizeWidget(other, to: .glance)
        let editor = try await stylePanel(WidgetStyleEditor(focus, in: local.prefs), in: local)
        defer { editor.orderOut(nil) }
        try await click(editor, x: 72, y: editor.frame.height - 86)
        try await click(editor, x: 380, y: editor.frame.height - 314)
        try expect(local.currentSession == nil && local.prefs.size(focus) == .standard,
                   "An inert Focus preview cannot start a session or save a draft")
        try await key(editor, "\r", code: 36, flags: [])
        let reopened = Workspace(database: second)
        try expect(reopened.prefs.size(focus) == .glance && reopened.prefs.size(other) == .glance &&
                   reopened.prefs.size(task) == .wide, "Return applies sizes independently across relaunch")
        editor.orderOut(nil)
        let timer = try await stylePanel(WidgetCard(module: focus).frame(width: 270), in: local)
        defer { timer.orderOut(nil) }
        try await click(timer, x: 210, y: 45)
        try expect(local.currentSession?.targetSeconds == local.prefs.focusMinutes * 60, "Glance starts the configured focus timer")
        try await click(timer, x: 210, y: 45)
        try expect(local.currentSession?.paused == true, "Glance pauses the same running session")
        local.go(.dashboard)
    }

    private func checkGlanceControls(_ local: Workspace) async throws {
        let today = Calendar.current.startOfDay(for: local.now)
        var pending = WorkItem(title: "Review layout")
        pending.progress = .doing
        try local.db.storeTask(pending)
        try local.db.storeTask(WorkItem(title: "Different stage"))
        let habit = Habit(title: "Read", goal: .init(from: Planner().addingDays(-10, to: today)))
        try local.db.save(habit)
        var project = Project(name: "Guide")
        let deadline = Planner().addingDays(3, to: today)
        project.milestones = [RoadmapMilestone(title: "Final check", day: deadline)]
        try local.db.save(project)
        local.reload()
        local.go(.dashboard)
        let layout = DashboardLayout(name: "Compact views", widgets: [.tasks, .habits, .projects, .planner],
                                     wide: [], styles: [.tasks: .progress, .habits: .habitHistory,
                                                       .projects: .milestones, .planner: .month],
                                     sizes: [.tasks: .glance, .habits: .glance, .projects: .glance, .planner: .glance])
        local.prefs = layout.applying(to: local.prefs)
        let board = try await stylePanel(WidgetCard(module: BoardItem(.tasks)).frame(width: 270), in: local)
        defer { board.orderOut(nil) }
        try await click(board, x: 135, y: 45)
        try await Task.sleep(for: .milliseconds(250))
        try await click(board, x: 83, y: 33)
        guard case .task(let opened, let isNew, _) = local.modal else { throw DaymarkError("No task opened from stage") }
        try expect(opened.id == pending.id && !isNew, "A Glance stage count filters to the matching task")
        local.modal = nil
        try await click(board, x: 32, y: 60)
        try await click(board, x: 218, y: 45)
        try await Task.sleep(for: .milliseconds(250))
        try await click(board, x: 83, y: 33)
        guard case .task(let draft, let creating, _) = local.modal else { throw DaymarkError("No draft from empty stage") }
        try expect(draft.progress == .hold && creating, "An empty Glance stage creates a draft in that stage")
        local.modal = nil
        board.orderOut(nil)
        let history = try await stylePanel(WidgetCard(module: BoardItem(.habits)).frame(width: 270), in: local)
        defer { history.orderOut(nil) }
        try await click(history, x: 34, y: 34)
        try expect(local.page == .habits && local.selection == habit.id && local.location.date == Planner().addingDays(-6, to: today),
                   "Habit history opens the chosen day even when there was no check-in")
        history.orderOut(nil)
        local.go(.dashboard)
        let milestone = try await stylePanel(WidgetCard(module: BoardItem(.projects)).frame(width: 270), in: local)
        defer { milestone.orderOut(nil) }
        try await click(milestone, x: 73, y: 45)
        try expect(local.page == .projects && local.selection == project.id && local.location.date == deadline,
                   "Milestones opens the specific project on its checkpoint date")
        milestone.orderOut(nil)
        local.go(.dashboard)
        let week = try await stylePanel(WidgetCard(module: BoardItem(.planner)).frame(width: 270), in: local)
        defer { week.orderOut(nil) }
        try await click(week, x: 235, y: 46)
        let start = Calendar.current.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        try expect(local.page == .planner && local.location.date == Planner().addingDays(6, to: start),
                   "A Glance calendar follows the local first weekday and opens an empty day")
    }

    private func checkWritingGlances(_ local: Workspace) async throws {
        local.go(.dashboard)
        local.prefs.setSize(.glance, for: BoardItem(.diary))
        local.prefs.setSize(.glance, for: BoardItem(.packs))
        let diary = try await stylePanel(WidgetCard(module: BoardItem(.diary)).frame(width: 270), in: local)
        defer { diary.orderOut(nil) }
        try await click(diary, x: 82, y: 45)
        try expect(local.page == .diary && local.selectedDate == local.now, "Diary Glance opens today’s page")
        local.go(.dashboard)
        try await click(diary, x: 238, y: 45)
        try expect(local.page == .diary && local.selectedDate == local.now && local.location.section == .diarySuggestions,
                   "Diary Glance opens suggestions for the same local day")
        diary.orderOut(nil)
        local.go(.dashboard)
        let packs = try await stylePanel(WidgetCard(module: BoardItem(.packs)).frame(width: 270), in: local)
        defer { packs.orderOut(nil) }
        try await click(packs, x: 94, y: 45)
        try expect(local.location == Location(page: .packs, section: .packNew), "Empty Reading packs Glance opens a new pack")
        local.go(.dashboard)
        var note = Note(title: "Field journal", body: "Launch at six.")
        let clip = try PackSource(note: note).pick("Launch at six.")
        let pack = try PackReceipt(title: "Departure", clips: [clip])
        try local.db.save(pack)
        note.body = "Launch at eight."
        try local.db.save(note)
        local.reload()
        try await Task.sleep(for: .milliseconds(320))
        try await click(packs, x: 226, y: 45)
        try expect(local.packShelf.changed.count == 1 && local.location == Location(page: .packs, section: .packChanges),
                   "Reading packs Glance follows the changed-source filter")
    }

    private func checkMosaicClicks(_ local: Workspace) async throws {
        let layout = DashboardLayout(name: "Mixed",
                                     widgets: [.tasks, .planner, .focus, .agents, .review],
                                     wide: [.review], sizes: [.tasks: .tall, .planner: .glance, .agents: .glance])
        local.prefs = layout.applying(to: local.prefs)
        let page = try await stylePanel(DashboardPage().frame(width: 842, height: 558), in: local)
        defer { page.orderOut(nil) }
        try await click(page, x: 358, y: 386)
        try expect(local.page == .agents, "A second Glance widget receives its own click beside a tall widget")
        local.go(.dashboard)
        try await click(page, x: 80, y: 244)
        try expect(local.page == .tasks && local.location.section == .progressBoard,
                   "A combined card opens the lower task board independently")
        local.go(.dashboard)
        try await click(page, x: 358, y: 244)
        try expect(local.page == .review, "A wide card beneath two Glance widgets keeps its header target")
        page.orderOut(nil)
        local.go(.dashboard)
        local.prefs.setSize(.glance, for: BoardItem(.review))
        let review = try await stylePanel(WidgetCard(module: BoardItem(.review)).frame(width: 270), in: local)
        defer { review.orderOut(nil) }
        try await click(review, x: 241, y: 45)
        try expect(local.page == .review && local.location.date == Calendar.current.startOfDay(for: local.now),
                   "An empty current-day bar in Glance opens today’s review")
    }
}
#endif
