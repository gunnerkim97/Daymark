#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func widgetStyleChecks() async throws {
        guard model.isPreview, window is SnapshotWindow, let today = TaskCapture.date("2030-05-15") else {
            throw DaymarkError("Expected an isolated Dashboard preview.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("widget.sqlite"))
        let second = try Database(url: db.url)
        let workspace = Workspace(database: db)
        workspace.now = today
        try checkStylePersistence(workspace, second: second)
        try checkStyleDates(today)

        var tasks = [WorkItem]()
        for i in 0..<7 {
            var task = WorkItem(title: "Review \(i)")
            task.day = Planner().addingDays(i, to: today)
            task.progress = i < 4 ? .doing : i == 4 ? .hold : .todo
            task.minute = 540
            if i == 6 { task.completedAt = today }
            try db.storeTask(task)
            tasks.append(task)
        }
        let lanes = TaskProgressSnapshot(tasks)
        try expect(lanes.first == .doing && lanes.lanes[.doing]?.minutes == 120 &&
                   lanes.lanes[.todo]?.indices.count == 1, "Task stage totals exclude completed work")
        try checkStageOrdering(today)
        let run = try styleRun(db, day: today)
        workspace.reload()
        try await checkStyleEditor(workspace, second: second)
        try await checkStageClicks(workspace, tasks: tasks)
        try await checkMonthClicks(workspace)
        try await checkUsageClicks(workspace, run: run)
        try await checkDecisionClicks(workspace)
        try await checkReadingClicks(workspace, second: second)
        try await checkEstimateClicks(workspace, task: tasks[6])
        try await widgetSizeChecks()
    }

    private func checkStylePersistence(_ local: Workspace, second: Database) throws {
        let standard = Preferences()
        let task = BoardItem(.tasks)
        let data = try Database.encoder().encode(standard)
        let legacy = try Database.decoder().decode(Preferences.self, from: data)
        try expect(legacy.widgetStyles == nil && legacy.style(task) == .standard,
                   "A pre-style layout keeps its original widgets")
        var prefs = legacy
        prefs.widgetStyles = ["future": "unknown", "tasks": "month"]
        try expect(prefs.style(task) == .standard, "An incompatible widget style falls back safely")
        prefs.setStyle(.progress, for: task)
        let pin = BoardItem(taskID: UUID())
        prefs.pin(pin)
        prefs.setStyle(.month, for: BoardItem(.planner))
        prefs.setStyle(.usage, for: BoardItem(.agents))
        try expect(prefs.widgetStyles?["future"] == "unknown" && prefs.style(pin) == .standard,
                   "Personal cards and unknown style keys survive a change")
        let layout = DashboardLayout(name: "Personal", from: prefs)
        try local.db.save(layout)
        guard let saved = try second.get(DashboardLayout.self, id: layout.id) else {
            throw DaymarkError("Missing saved widget layout")
        }
        local.chooseDashboard(saved)
        try expect(local.prefs == prefs, "Saved layouts restore style, visibility, width, order and pins")
        local.undoNotice()
        try expect(local.prefs == standard, "Undo layout restores previous widget styles")
        let before = WidgetAppearance(task, in: standard)
        var draft = before
        draft.style = .progress
        draft.wide = false
        var other = standard
        other.showTips = false
        try second.save(other)
        try local.changeWidget(before, to: draft)
        try expect(!local.prefs.showTips && WidgetAppearance(task, in: local.prefs) == draft,
                   "Applying a widget preserves unrelated preferences from a second writer")
        other = local.prefs
        other.show(task, visible: false)
        try second.save(other)
        local.undoNotice()
        try expect(local.prefs == other, "Undo retains newer settings on the same widget")
        var rejected = false
        do { try local.changeWidget(draft, to: before) } catch { rejected = true }
        try expect(rejected && local.prefs == other, "A changed widget blocks a stale preview")
        local.prefs.disabled.insert(.tasks)
        try expect(!local.prefs.visibleBoard.contains(task), "Disabled modules hide styled widgets")
        local.prefs.disabled.remove(.tasks)
        local.prefs.show(task, visible: true)
        try expect(local.prefs.style(task) == .progress, "Hiding and disabling keep the widget choice")
        local.prefs = standard
    }

    private func checkStageOrdering(_ today: Date) throws {
        let choice = TaskProgress.allCases
        let items = (0..<650).map { index -> WorkItem in
            var task = WorkItem(title: String(index))
            task.progress = choice[index % choice.count]
            if index % 4 != 0 { task.day = Planner().addingDays(-index % 11, to: today) }
            if task.day != nil, index % 5 == 0 { task.minute = (index * 3) % 1440 }
            if index % 8 == 0 { task.completedAt = today }
            task.createdAt = today
            task.priority = index % 4
            return task
        }
        let snapshot = TaskProgressSnapshot(items)
        for stage in choice {
            let expected = items.filter { !$0.isDone && $0.progress == stage }.sorted(by: WorkItem.plannedOrder)
            let head = snapshot.lanes[stage]?.leading.map { items[$0].id }
            try expect(head == expected.prefix(TaskProgressSnapshot.pageSize).map(\.id),
                       "First page follows the board order in \(stage.label), including ties")
        }
    }

    private func checkStyleDates(_ reference: Date) throws {
        for zone in ["Asia/Seoul", "America/Los_Angeles"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone)!
            calendar.firstWeekday = 2
            let planner = Planner(calendar: calendar)
            let start = planner.addingDays(-6, to: reference)
            let times = [start.addingTimeInterval(-1), start, reference, reference]
            let runs = times.enumerated().map { index, instant in
                var run = AgentRun(title: "Usage", agent: "Fixture", provider: .geminiCLI, model: "model")
                run.createdAt = instant
                run.usage = AgentUsage(inputTokens: index == 1 ? nil : 0, outputTokens: 0)
                return run
            }
            let usage = ModelUsageSnapshot(runs: runs, start: start, calendar: calendar)
            try expect(usage.totals.runs == 3 && usage.totals.metered == 2 && usage.totals.totalTokens == 0,
                       "Seven local days distinguish missing counts and a reported zero in \(zone)")
            let day = calendar.startOfDay(for: reference)
            var first = WorkItem(title: "Overnight")
            first.day = planner.addingDays(-1, to: day)
            first.minute = 1430
            first.duration = 30
            var next = WorkItem(title: "Early")
            next.day = day
            next.minute = 5
            next.duration = 10
            next.deadline = day
            let month = PlannerMonthSnapshot(month: reference, tasks: [first, next], calendar: calendar)
            let target = month.days.first { $0.date == day }
            try expect(month.days.first.map { calendar.component(.weekday, from: $0.date) } == 2 &&
                       target?.booked == 20 && target?.conflict == 10 && target?.due == 1,
                       "Month aligns to first weekday and counts overnight conflicts once in \(zone)")
        }
    }

    private func styleRun(_ db: Database, day: Date) throws -> AgentRun {
        var run = AgentRun(title: "Review", agent: "Review desk", provider: .geminiCLI, model: "gemini-4-neon")
        run.createdAt = day
        run.status = .completed
        run.usage = AgentUsage(inputTokens: 3_248, outputTokens: 991)
        try db.save(run)
        return run
    }

    func stylePanel<Content: View>(_ content: Content, in workspace: Workspace) async throws -> SnapshotWindow {
        let host = NSHostingView(rootView: content.environmentObject(workspace)
            .environment(\.openURL, OpenURLAction { _ in .discarded })
            .foregroundStyle(.ink).tint(.brand).background(.canvas))
        let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.workspace = workspace
        panel.alphaValue = 0
        panel.contentView = host
        panel.setFrameOrigin(NSPoint(x: -13200, y: -13200))
        panel.orderBack(nil)
        try await Task.sleep(for: .milliseconds(375))
        return panel
    }

    private func checkStyleEditor(_ local: Workspace, second: Database) async throws {
        let task = BoardItem(.tasks)
        let baseline = local.prefs
        var selection: BoardItem?
        let row = WidgetEditorRow(item: task, first: true, last: false, highlight: false) { selection = task }
        let options = try await stylePanel(row.frame(width: 500), in: local)
        defer { options.orderOut(nil) }
        try await click(options, x: 201, y: 25)
        try expect(selection == task, "The style button stays clickable in a draggable widget row")
        options.orderOut(nil)
        for apply in [false, true] {
            var offeredUndo: UUID?
            let editor = WidgetStyleEditor(task, in: local.prefs) { offeredUndo = $0 }
            let panel = try await stylePanel(editor, in: local)
            defer { panel.orderOut(nil) }
            let top = panel.frame.height
            try await click(panel, x: 496, y: top - 34)
            try await click(panel, x: 177, y: top - 86)
            try await click(panel, x: 153, y: top - 250)
            try expect(try second.get(Preferences.self, id: baseline.id) == baseline &&
                       second.all(WorkItem.self).filter(\.isDone).count == 1 && local.modal == nil,
                       "The style preview changes no records")
            if apply {
                try await key(panel, "\r", code: 36, flags: [])
                let reopened = Workspace(database: second)
                try expect(reopened.prefs.style(task) == .progress && !reopened.prefs.wide(task),
                           "Return applies style and width together and survives relaunch")
                try expect(offeredUndo != nil && offeredUndo == local.notice?.id,
                           "The outer editor receives the correct Undo offer")
                local.undoNotice()
                try expect(local.prefs == baseline, "Undo restores the original widget")
            } else {
                try await key(panel, "\u{1b}", code: 53, flags: [])
                try expect(local.prefs == baseline, "Escape discards the style draft")
            }
        }
        local.prefs.setStyle(.progress, for: task)
        local.prefs.setStyle(.month, for: BoardItem(.planner))
        local.prefs.setStyle(.usage, for: BoardItem(.agents))
    }

    private func checkStageClicks(_ local: Workspace, tasks: [WorkItem]) async throws {
        let panel = try await stylePanel(WidgetCard(module: BoardItem(.tasks)).frame(width: 270), in: local)
        defer { panel.orderOut(nil) }
        func editor(_ id: UUID?, stage: TaskProgress) -> Bool {
            guard case .task(let item, let isNew, _) = local.modal else { return false }
            return item.progress == stage && (id == nil ? isNew : item.id == id && !isNew)
        }
        try await click(panel, x: 65, y: 243)
        try expect(local.page == .tasks && local.location.section == .progressBoard, "Task board widget title opens the full board")
        local.go(.dashboard)
        try await click(panel, x: 238, y: 32)
        try await click(panel, x: 90, y: 140)
        try expect(editor(tasks[3].id, stage: .doing), "Page through a stage and edit the fourth task")
        local.modal = nil
        try await click(panel, x: 210, y: 190)
        try await click(panel, x: 90, y: 140)
        try expect(editor(tasks[4].id, stage: .hold), "Switching stages shows only matching open tasks")
        local.modal = nil
        try await click(panel, x: 40, y: 32)
        try expect(editor(nil, stage: .hold), "Add opens a draft in the selected stage")
        local.modal = nil
    }

    private func checkMonthClicks(_ local: Workspace) async throws {
        let month = try await stylePanel(PlannerMonthWidget().frame(width: 234, height: 200), in: local)
        defer { month.orderOut(nil) }
        let planner = Planner()
        try await click(month, x: 220, y: 186)
        guard let target = planner.calendar.date(byAdding: .month, value: 1, to: local.now) else {
            throw DaymarkError("Missing next month")
        }
        let grid = planner.monthGrid(containing: target)
        guard let index = grid.firstIndex(of: target) else { throw DaymarkError("Missing day in month grid") }
        let x = (CGFloat(index % 7) + 0.5) * 234 / 7
        let y = 152 - (CGFloat(index / 7) + 0.5) * 152 / CGFloat(grid.count / 7)
        try await click(month, x: x, y: y)
        try expect(local.page == .planner && local.location.date == target, "Paged month opens the selected empty day")
        local.go(.dashboard)
        let wide = try await stylePanel(PlannerMonthWidget().frame(width: 950, height: 200), in: local)
        defer { wide.orderOut(nil) }
        try await click(wide, x: 469, y: 145)
        try expect(local.page == .planner && local.location.date == local.now, "Wide month highlight opens the exact day")
        local.go(.dashboard)
    }

    private func checkUsageClicks(_ local: Workspace, run: AgentRun) async throws {
        let panel = try await stylePanel(WidgetCard(module: BoardItem(.agents)).frame(width: 270), in: local)
        defer { panel.orderOut(nil) }
        try await click(panel, x: 59, y: 243)
        try expect(local.page == .agents && local.location.section == .agentUsageModel(nil),
                   "Model usage title opens the complete model breakdown")
        local.go(.dashboard)
        try await click(panel, x: 88, y: 162)
        try expect(local.page == .agents && local.location.section == .agentUsageModel(run.model),
                   "The usage bar selects the reported model")
        let report = try await stylePanel(AgentUsagePage(runs: [run]).frame(width: 530, height: 310), in: local)
        defer { report.orderOut(nil) }
        try await click(report, x: 115, y: 87)
        try expect(local.selection == run.id, "The selected model expands and opens its recorded run")
    }

    private func checkEstimateClicks(_ local: Workspace, task: WorkItem) async throws {
        local.go(.dashboard)
        let review = BoardItem(.review)
        local.prefs.setStyle(.estimates, for: review)
        local.prefs.disabled.insert(.focus)
        try expect(local.prefs.style(review) == .standard, "Estimates fall back to Review while Focus is disabled")
        local.prefs.disabled.remove(.focus)
        let start = local.now.addingTimeInterval(600)
        let end = start.addingTimeInterval(720)
        var session = FocusSession(task: task, minutes: 20, now: start)
        session.finish(at: end)
        try local.db.save(session)
        local.reload()
        let totals = TimeEstimateReport(through: local.now, tasks: local.tasks, sessions: [session]).totals
        try expect(totals.compared == 1 && totals.recordedSeconds == 720 && totals.estimatedSeconds == task.duration * 60,
                   "The widget uses the time log’s comparison for completed tasks")
        let panel = try await stylePanel(WidgetCard(module: review).frame(width: 270), in: local)
        defer { panel.orderOut(nil) }
        try await click(panel, x: 105, y: 147)
        try expect(local.page == .review && local.location.section == .reviewTime && local.location.date == local.now,
                   "Selecting a paired bar opens the matching seven-day time log")
    }

    private func checkDecisionClicks(_ local: Workspace) async throws {
        local.go(.dashboard)
        local.prefs.setStyle(.decisions, for: BoardItem(.library))
        _ = try RenderFixtures.decisionHistory(local)
        let index = DecisionIndex(notes: local.items(Note.self))
        guard let due = index.latest.first(where: { index.due($0, now: local.now) }) else {
            throw DaymarkError("Missing a decision due for review.")
        }
        let panel = try await stylePanel(DecisionWidget().frame(width: 234, height: 200), in: local)
        defer { panel.orderOut(nil) }
        try await click(panel, x: 174, y: 186)
        try await click(panel, x: 100, y: 142)
        try expect(local.page == .library && local.selection == due.id && local.location.section == .decisionLog,
                   "Review due opens the current decision for the selected topic")
    }

    private func checkReadingClicks(_ local: Workspace, second: Database) async throws {
        local.go(.dashboard)
        let routines = BoardItem(.routines)
        local.prefs.setStyle(.reading, for: routines)
        let rows = try ReadingQueueDemo.install(local, longTitles: false).filter { !$0.isRead }
        guard let initial = rows.first, let other = rows.first(where: { $0.item.provider != initial.item.provider }) else {
            throw DaymarkError("Missing a second provider for the reading widget.")
        }
        func isRead(_ entry: ReadingQueue.Entry) throws -> Bool {
            try ReadingQueue(database: second).entry(entry.id)?.isRead == true
        }
        let card = try await stylePanel(ReadingWidget().frame(width: 234, height: 200), in: local)
        defer { card.orderOut(nil) }
        try await click(card, x: other.item.provider == .feed ? 119 : 197, y: 186)
        try await click(card, x: 85, y: 143)
        try expect(local.page == .routines && local.location.section == .readingEntry(other.id),
                   "Filtering the reading widget opens the chosen entry, even outside the first group")
        let page = try await stylePanel(RoutinesPage().frame(width: 540, height: 510), in: local)
        defer { page.orderOut(nil) }
        try await key(page, "u", code: 32, flags: [.command, .option])
        try expect(try isRead(other) && !isRead(initial), "A narrow reading page goes directly to the exact linked excerpt")
        local.undoNotice()
        try expect(try !isRead(other), "Undo keeps reading status consistent across the page and widget")
        page.orderOut(nil)
        local.go(.dashboard)
        try await Task.sleep(for: .milliseconds(340))
        try await click(card, x: 220, y: 143)
        try expect(try isRead(other) && !isRead(initial), "Mark read changes only the chosen digest entry")
        local.undoNotice()
        try expect(try !isRead(other), "Undo from the reading widget restores the unread entry")
        local.prefs.disabled.insert(.library)
        local.toggleRead(other)
        try expect(try local.prefs.style(routines) == .standard && !isRead(other),
                   "Disabling Library removes the reading entry point and prevents a read change")
        local.prefs.disabled.remove(.library)
        try expect(local.prefs.style(routines) == .reading, "Turning Library back on restores the reading widget")
        local.go(.routines, section: .readingEntry(UUID()))
        let stale = try await stylePanel(RoutinesPage().frame(width: 540, height: 510), in: local)
        defer { stale.orderOut(nil) }
        try await key(stale, "u", code: 32, flags: [.command, .option])
        try expect(try !isRead(initial), "An expired link cannot mark an unrelated headline read")
    }
}
#endif
