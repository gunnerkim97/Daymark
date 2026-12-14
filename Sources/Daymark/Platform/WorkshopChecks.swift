#if DEBUG
import DaymarkCore
import SwiftUI

extension InteractionChecks {
    func workshopChecks() async throws {
        guard model.isPreview, window is SnapshotWindow, window.alphaValue == 0,
              window.frame.maxX < 0, window.frame.maxY < 0 else {
            throw DaymarkError("Expected invisible Workshop tests.")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("workshop.sqlite"))
        let local = Workspace(database: db)
        let other = try Database(url: db.url)
        var original = Preferences()
        original.order.removeAll { $0 == .workshop }
        original.hiddenWidgets.remove(.workshop)
        try db.save(original)
        local.reload()
        try expect(local.prefs.order.filter { $0 == .workshop }.count == 1 && local.prefs.hiddenWidgets.contains(.workshop),
                   "Workshop joins old preferences once and leaves the board untouched")
        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let content = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = content
            panel.setFrameOrigin(NSPoint(x: -13500, y: -13500))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(470))
            return panel
        }
        func capture(_ panel: SnapshotWindow, name: String) throws {
            let env = ProcessInfo.processInfo.environment
            guard env["DAYMARK_WORKSHOP_CHECKS"] == "1", let directory = env["DAYMARK_PREVIEW"],
                  let view = panel.contentView else { return }
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                throw DaymarkError("The Workshop snapshot is unavailable.")
            }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let path = URL(fileURLWithPath: directory).appendingPathComponent("workshop-\(name).png")
            try bitmap.representation(using: .png, properties: [:])?.write(to: path)
        }
        let card = BoardItem(.workshop)
        try expect(local.prefs.sizes(card) == [.glance, .standard, .wide, .tall, .large],
                   "Workshop supports all five widget sizes")
        do {
            let panel = try await host(WorkshopWidget(glance: true).frame(width: 234, height: WidgetSize.glance.bodyHeight))
            defer { panel.orderOut(nil) }
            try await click(panel, x: 86, y: 28)
            try expect(local.location == Location(page: .workshop, section: .workshopNew),
                       "The empty glance starts a new recipe without writing")
        }
        try WorkshopFixture.install(local, long: true)
        let recipes = local.items(WorkshopRecipe.self)
        guard let first = recipes.first, recipes.count == 3, let prior = local.items(WorkshopRun.self).first,
              let taskID = prior.entries.first?.taskID else { throw DaymarkError("Missing Workshop examples.") }
        let taskCount = local.tasks.count
        let sizes: [(WidgetSize, CGFloat)] = [(.glance, 234), (.standard, 234), (.wide, 530), (.tall, 300), (.large, 950)]
        for (size, width) in sizes {
            let height = size.bodyHeight
            let panel = try await host(WidgetBody(item: card, style: .standard, size: size).frame(width: width, height: height))
            defer { panel.orderOut(nil) }
            local.go(.dashboard)
            try await click(panel, x: 75, y: height - 22)
            try expect(local.location == Location(page: .workshop, id: first.id, section: .workshopStep(.review)),
                       "The \(size.title) recipe widget opens the exact preview")
            if size != .glance {
                local.go(.dashboard)
                try await click(panel, x: 75, y: height - 72)
                try expect(local.selection == recipes[1].id, "The \(size.title) second recipe has its own action")
            }
            if size.rows == 4 {
                try await click(panel, x: 85, y: 158)
                guard case .task(let task, let isNew, _) = local.modal else {
                    throw DaymarkError("A combined widget missed its result task.")
                }
                try expect(task.id == taskID && !isNew, "The combined \(size.title) widget opens the exact result task")
                local.modal = nil
            }
        }
        do {
            let panel = try await host(WorkshopResultsWidget(glance: true).frame(width: 234, height: WidgetSize.glance.bodyHeight))
            defer { panel.orderOut(nil) }
            try await click(panel, x: 85, y: 28)
            try expect(local.location == Location(page: .workshop, id: prior.id, section: .workshopHistory),
                       "The results glance selects the latest approved batch")
        }
        try expect(try other.all(WorkItem.self).count == taskCount && other.all(WorkshopRun.self).count == 1,
                   "Widget actions have no record side effects")

        do {
            let origin = prior.entries[0].sourceID
            let history = WorkshopHistory(focus: prior.id, close: {})
            let panel = try await host(history.frame(width: 550, height: 475))
            defer { panel.orderOut(nil) }
            try await click(panel, x: 518, y: 337)
            try expect(local.location == Location(page: .library, id: origin), "Batch history opens the exact live source")
            local.go(.dashboard)
            try other.delete(Note.self, id: origin)
            try await click(panel, x: 518, y: 337)
            try expect(local.location.page == .dashboard, "A removed source stays inaccessible before the next refresh")
            local.reload()
        }
        local.go(.workshop)
        do {
            var custom = WorkshopRecipe(name: "Launch before press")
            custom.tag = first.tag
            custom.branches = first.branches
            let draft = WorkshopSession(custom, saved: false, stage: .route, revision: local.revision)
            let editor = WorkshopEditor(session: draft, close: {}, finished: { _ in })
            let panel = try await host(editor.frame(width: 920, height: 664))
            defer { panel.orderOut(nil) }
            try expect(!draft.dirty, "An unchanged starter can be closed without a discard warning")
            try capture(panel, name: "before-reorder")
            try await click(panel, x: 763, y: 471)
            try expect(draft.recipe.branches.map(\.id) == custom.branches.reversed().map(\.id),
                       "The arrow changes tag precedence without dragging")
            try await click(panel, x: 862, y: 471)
            try capture(panel, name: "inspect-route")
            try await key(panel, "s", code: 1, flags: [.command])
            try expect(try other.get(WorkshopRecipe.self, id: custom.id) == draft.recipe,
                       "Command S saves the edited recipe")
            try expect(try other.all(WorkItem.self).count == taskCount, "Saving rules alone never creates tasks")
            try WorkshopService(database: other).delete(draft.recipe)
            local.reload()
            try await Task.sleep(for: .milliseconds(250))
            try expect(draft.plan == nil && draft.catalog == nil, "A changed workspace clears the visible source preview")
        }
        let session = WorkshopSession(first, saved: true, stage: .notes, revision: local.revision)
        do {
            let editor = WorkshopEditor(session: session, close: {}, finished: { _ in })
            let panel = try await host(editor.frame(width: 550, height: 530))
            defer { panel.orderOut(nil) }
            try expect(session.plan?.proposals.count == 6 && session.review?.selected.count == 5,
                       "The compact editor excludes an existing task and keeps inspectable source rows")
            try await click(panel, x: 485, y: 138)
            try capture(panel, name: "inspect-source")
            try await key(panel, "\r", code: 36, flags: [.command])
            try expect(session.stage == .actions, "Command Return advances to extraction")
            try await click(panel, x: 341, y: 461)
            try expect(session.stage == .route, "The compact flow opens routing")
            try await key(panel, "\r", code: 36, flags: [.command])
            try expect(session.stage == .review, "The keyboard reaches review without creating a task")
            try capture(panel, name: "compact-review")
            try await click(panel, x: 24, y: 240)
            try expect(session.review?.selected.count == 4, "The first checkbox removes only one proposal")
            try await click(panel, x: 24, y: 240)
            try expect(session.review?.selected.count == 5, "The checkbox restores the same proposal")
            try expect(try other.all(WorkItem.self).count == taskCount, "Stepping through a recipe is read only")
        }
        guard let rows = session.review?.selected, rows.count == 5 else { throw DaymarkError("Missing task preview.") }
        var exception = rows[0].output
        exception.title = "A one-time exception"
        exception.destination.minutes = 70
        session.edit(rows[0], exception)
        session.setSelection([rows[1].id], include: false)
        guard let review = session.review else { throw DaymarkError("Expected the task selection.") }
        try expect(review.selected.count == 4, "Only selected actions reach confirmation")
        var approval = Set<String>()
        do {
            var cancelled = false
            let confirm = WorkshopConfirmation(review: review, saved: true, cancel: { cancelled = true }, approve: { approval = $0 })
            let panel = try await host(confirm)
            defer { panel.orderOut(nil) }
            try await key(panel, "\u{1b}", code: 53, flags: [])
            try expect(cancelled && approval.isEmpty, "Escape cancels without approving tasks")
            try capture(panel, name: "confirmation")
            try await key(panel, "\r", code: 36, flags: [])
            try expect(approval == Set(review.selected.map(\.id)), "Return on the confirmation approves the exact reviewed IDs")
        }
        let receipt = try session.approve(in: local, selected: approval)
        try expect(try other.all(WorkItem.self).contains { $0.title == exception.title && $0.duration == 70 },
                   "The approved exception survives reopening")
        try expect(try WorkshopService(database: other).preview(first).review().selected.count == 1,
                   "Repeating the saved recipe only offers the previously excluded task")
        local.undoNotice()
        try expect(try other.get(WorkshopRun.self, id: receipt.id) == nil && other.all(WorkItem.self).count == taskCount,
                   "Single-step undo removes the whole batch and its meeting links")
        session.refresh(local)
        await session.build(local)
        let staleIDs = Set(session.review?.selected.map(\.id) ?? [])
        guard let source = try other.all(Note.self).first else { throw DaymarkError("No source for stale check.") }
        try other.delete(Note.self, id: source.id)
        var rejected = false
        do { _ = try session.approve(in: local, selected: staleIDs) } catch { rejected = true }
        try expect(try rejected && other.all(WorkItem.self).count == taskCount,
                   "Another client removing a source blocks the approval before polling")
        local.reload()
        session.refresh(local)
        await session.build(local)
        try expect(session.catalog?.sources.contains { $0.id == source.id } == false && session.changes == WorkshopChanges(),
                   "Refreshing cannot resurrect revoked labels or exception text")
        local.prefs.disabled.insert(.library)
        try expect(!local.workshopAvailable && local.prefs.styles(card) == [.standard],
                   "Disabling Library hides the second widget and every workshop entry")
        do {
            let panel = try await host(WorkshopWidget(glance: true).frame(width: 234, height: WidgetSize.glance.bodyHeight))
            defer { panel.orderOut(nil) }
            try await click(panel, x: 75, y: 28)
            try expect(local.location == Location(page: .settings, section: .modules),
                       "The disabled glance opens Modules instead of a recipe")
        }
        local.prefs.disabled.remove(.library)
        local.prefs.disabled.insert(.workshop)
        local.go(.dashboard)
        local.go(.workshop)
        try expect(try local.page == .dashboard && !local.prefs.available(card) && other.all(WorkshopRecipe.self).count == 3,
                   "Disabling Workshop removes navigation and both widgets while preserving recipes")
    }
}
#endif
