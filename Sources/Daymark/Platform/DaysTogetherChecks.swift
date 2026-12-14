#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

extension InteractionChecks {
    func daysTogetherChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Use a Days together fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Days.sqlite"))
        let local = Workspace(database: db)
        let other = try Database(url: db.url)

        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let content = view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas)
            let root = NSHostingView(rootView: content)
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: root.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.alphaValue = 0
            panel.isReleasedWhenClosed = false
            panel.workspace = local
            panel.contentView = root
            panel.setFrameOrigin(NSPoint(x: -15400, y: -15400))
            panel.orderBack(nil)
            // Wait for the first offscreen AppKit layout before dispatching
            // the real mouse and keyboard events on a busy build machine.
            root.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(830))
            return panel
        }

        var previous = Preferences()
        previous.order.removeAll { $0 == .days }
        previous.hiddenWidgets.remove(.days)
        try db.save(previous)
        local.reload()
        let item = BoardItem(.days)
        try expect(local.prefs.order.contains(.days) && !local.prefs.widgets.contains(.days), "Adopt Days without changing the dashboard")
        try expect(local.prefs.sizes(item) == [.glance, .standard, .wide, .tall, .large], "All five Days widget sizes")
        try expect(local.prefs.styles(item) == [.standard, .daysPins], "Pinned comparison companion")
        let empty = try await host(DaysTogetherWidget(glance: true).frame(width: 234, height: 56))
        try await click(empty, x: 117, y: 28)
        try expect(local.page == .days && local.location.section == .daysNew, "Empty Glance starts a plan")
        empty.orderOut(nil)
        let example = try await host(DaysTogetherWidget(glance: true, pins: true).frame(width: 234, height: 56))
        try await click(example, x: 117, y: 28)
        try expect(local.location.section == .daysTrial && local.daysPlans.isEmpty, "Empty companion starts a private unsaved trial")
        example.orderOut(nil)
        local.go(.dashboard)
        try DaysFixture.install(local, long: true)
        guard let plan = local.daysPlans.first, let start = plan.pins.last?.start else { throw DaymarkError("Days fixture missing.") }
        let card = try await host(DaysTogetherWidget(glance: true).frame(width: 234, height: 56))
        try await click(card, x: 117, y: 28)
        try expect(local.selection == plan.id && local.location.date == start, "Glance opens the next viable start")
        card.orderOut(nil)
        let pins = try await host(DaysTogetherWidget(glance: true, pins: true).frame(width: 234, height: 56))
        try await click(pins, x: 117, y: 28)
        try expect(local.selection == plan.id && local.location.section == .daysCompare, "Pinned count opens this comparison")
        pins.orderOut(nil)
        let board = try unwrapDaysFixture(plan, schedule: local.daysSchedule([plan]))
        var selected: Date?
        var edited: TogetherPlan?
        let calendar = try await host(DaysGrid(board: board, span: board.options[0], showWork: false,
            select: { selected = $0 }, edit: { edited = $0 }).frame(width: 500))
        let height = calendar.contentView?.bounds.height ?? 0
        try await click(calendar, x: 236, y: height - 47)
        try expect(selected == start, "Calendar headings select a different break")
        try await click(calendar, x: 182, y: height - 85)
        try expect(edited?.people[0].exception(on: board.days[1].date) == .busy, "Friday cycles from work to busy")
        guard calendar.alphaValue == 0, calendar.frame.maxX < 0,
              let mark = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: calendar.windowNumber, context: nil,
                  characters: "u", charactersIgnoringModifiers: "u", isARepeat: false, keyCode: 32) else {
            throw DaymarkError("Expected a hidden calendar.")
        }
        calendar.sendEvent(mark)
        try await Task.sleep(for: .milliseconds(240))
        try expect(edited?.people[0].exception(on: board.days[1].date) == .unknown, "Keyboard U marks the focused date unknown")
        edited = nil
        try await fixtureDrag(calendar, from: .init(x: 131, y: height - 85), to: .init(x: 290, y: height - 85))
        try expect(selected == plan.first && edited == nil, "Dragging Thursday through Sunday changes the start only")
        try await fixtureDrag(calendar, from: .init(x: 396, y: height - 85), to: .init(x: 236, y: height - 85))
        try expect(selected == start && edited == nil, "Dragging backward keeps the earlier edge")
        calendar.orderOut(nil)
        for width: CGFloat in [234, 504] {
            let card = try await host(DaysTogetherWidget().frame(width: width, height: 200))
            try await click(card, x: 84, y: 178)
            try expect(local.selection == plan.id && local.location.date == start && local.location.section == .main,
                       "Upcoming card selects the exact start at \(Int(width)) pt")
            card.orderOut(nil)
            let dates = try await host(DaysTogetherWidget(pins: true).frame(width: width, height: 200))
            try await click(dates, x: 60, y: 192)
            try expect(local.selection == plan.id && local.location.section == .daysCompare,
                       "Pinned title opens comparison at \(Int(width)) pt")
            dates.orderOut(nil)
            let size: WidgetSize = width == 234 ? .tall : .large
            let paired = try await host(WidgetBody(item: item, style: .standard, size: size).frame(width: width))
            try await click(paired, x: 75, y: size.bodyHeight - 22)
            try expect(local.location.section == .main && local.location.date == start, "Paired card opens the same candidate")
            try await click(paired, x: 60, y: 192)
            try expect(local.location.section == .daysCompare, "Paired card opens the same comparison")
            paired.orderOut(nil)
        }
        let preview = try TogetherService(db).review(plan, start: start, context: local.daysContext([plan]))
        let confirm = try await host(DaysReviewSheet(review: preview))
        try await key(confirm, "\r", code: 36, flags: [])
        guard let change = preview.moves.changes.first else { throw DaymarkError("Missing task move.") }
        try expect(try other.get(WorkItem.self, id: change.id) == change.after, "Confirmed move visible to another connection")
        confirm.orderOut(nil)
        local.undoNotice()
        try expect(try other.get(WorkItem.self, id: change.id) == change.before, "Undo restores original task")
        let sample = TogetherPlan.sixDays(after: local.now)
        let editor = try await host(DaysTogetherEditor(sample, tab: .marks))
        try await key(editor, "\r", code: 36, flags: [])
        try expect(try other.get(TogetherPlan.self, id: sample.id) != nil, "Return saves the six-day exercise")
        editor.orderOut(nil)

        let pin = try await host(DaysPinButton(plan: sampleSaved(local, id: sample.id), start: sample.first))
        try await click(pin, x: 13, y: 13)
        try expect(try other.get(TogetherPlan.self, id: sample.id)?.pinDates == [sample.first], "Pin stores the civil start")
        pin.orderOut(nil)
        local.undoNotice()
        try expect(try other.get(TogetherPlan.self, id: sample.id)?.pins.isEmpty == true, "Undo restores comparison")
        try db.save(WorkHours())
        local.reload()
        let current = try sampleSaved(local, id: sample.id)
        let hours = try TogetherService(db).reviewHours(current, start: current.first, context: local.daysContext([current]))
        let off = try await host(DaysOffSheet(review: hours))
        try await key(off, "\r", code: 36, flags: [])
        try expect(try WorkHours.active(in: other)?.hours(on: current.first).working == false,
                   "Separate confirmation applies Planner exceptions")
        off.orderOut(nil)
        local.undoNotice()
        try expect(try WorkHours.active(in: other) == WorkHours(), "Undo restores weekly hours exactly")
        let form = try await host(DaysTogetherEditor(current, replacing: current, tab: .people))
        try await click(form, x: 55, y: 230)
        try await key(form, "\r", code: 36, flags: [])
        let firstWeekday = Calendar.current.firstWeekday - 1
        let changed = try sampleSaved(local, id: current.id)
        try expect(changed.people[0].week[firstWeekday] == current.people[0].week[firstWeekday].next,
                   "Editable week uses the local first weekday")
        form.orderOut(nil)
        local.prefs.hiddenWidgets.remove(.days)
        try expect(local.prefs.widgets.contains(.days), "Showing a Days widget leaves the page intact")
        local.prefs.disabled.insert(.planner)
        let disabled = try unwrapDaysFixture(plan, schedule: local.daysSchedule([plan]))
        try expect(disabled.options.allSatisfy { !$0.checked && $0.work.isEmpty && $0.due.isEmpty },
                   "Disabled Planner reveals no commitments in Days")
        local.prefs.disabled.insert(.days)
        try expect(local.page != .days && !local.prefs.widgets.contains(.days), "Disabling Days hides the page and widget")
        try expect(try other.all(TogetherPlan.self).count == 2, "Disabling Days keeps schedules")
        let restored = Workspace(database: other)
        try expect(restored.daysPlans.count == 2 && !restored.enabled(.days), "Fresh workspace respects saved records and disabled Days")
    }

    private func unwrapDaysFixture(_ plan: TogetherPlan, schedule: TogetherSchedule) throws -> TogetherBoard {
        guard let board = TogetherBoard(plan: plan, schedule: schedule) else { throw DaymarkError("Invalid Days fixture.") }
        return board
    }

    private func sampleSaved(_ local: Workspace, id: UUID) throws -> TogetherPlan {
        guard let plan = local.item(TogetherPlan.self, id: id) else { throw DaymarkError("Exercise failed to save.") }
        return plan
    }
}
#endif
