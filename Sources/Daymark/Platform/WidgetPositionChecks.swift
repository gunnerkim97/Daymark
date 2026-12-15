#if DEBUG
import Foundation
import DaymarkCore

extension InteractionChecks {
    func widgetPositionStorageChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a dashboard preview.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("positions.sqlite"))
        let second = try Database(url: db.url)
        var legacy = Preferences()
        legacy.order = [.tasks, .planner, .focus]
        try db.save(legacy)
        let local = Workspace(database: db)
        let original = local.prefs
        let items = original.visibleBoard
        let tasks = BoardItem(.tasks)
        let focus = BoardItem(.focus)
        try expect(items == [tasks, BoardItem(.planner), focus] && original.widgetPositions == nil,
                   "Older preferences keep new modules in the chooser and have no custom positions")
        let oldData = try Database.encoder().encode(DashboardLayout(name: "Original", from: legacy))
        let old = try Database.decoder().decode(DashboardLayout.self, from: oldData)
        let initial = original.mosaic(width: 842, items: items)
        let moved = initial.placing(2, at: WidgetPosition(column: 1, row: 5))
        try expect(local.placeWidget(focus, in: moved, items: items), "Save a deliberate gap on a migrated board")
        let three = local.prefs
        let reopened = Workspace(database: second)
        try expect(reopened.prefs == three && three.mosaic(width: 1127, items: items).positions == moved.positions &&
                   three.widgetPositions?[3]?[focus.id] == WidgetPosition(column: 1, row: 5),
                   "Reopen at another width with the same columns and preserve exact coordinates")
        for width in [555.0, 556, 841, 1128] {
            let grid = three.mosaic(width: width, items: items)
            try expect(!three.hasPositions(columns: grid.columns) &&
                       grid.positions == original.mosaic(width: width, items: items).positions,
                       "Automatic placement is unchanged at width \(width)")
        }
        local.undoNotice()
        try expect(local.prefs == original, "One undo restores automatic placement")
        local.placeWidget(focus, in: moved, items: items)
        let narrow = three.mosaic(width: 556, items: items).placing(0, at: WidgetPosition(column: 0, row: 5))
        local.placeWidget(tasks, in: narrow, items: items)
        let both = local.prefs
        try expect(both.mosaic(width: 600, items: items).positions == narrow.positions &&
                   both.mosaic(width: 900, items: items).positions == moved.positions,
                   "Two custom column counts coexist")
        let layout = DashboardLayout(name: "Saved desk", from: both)
        try db.save(layout)
        guard let saved = try second.get(DashboardLayout.self, id: layout.id) else {
            throw DaymarkError("Missing saved widget positions")
        }
        local.chooseDashboard(old)
        try expect(local.prefs == original, "A layout without positions restores automatic placement")
        local.chooseDashboard(saved)
        try expect(local.prefs == both, "A saved layout restores each width")
        local.compactWidgets(columns: 2)
        try expect(local.prefs == three, "Closing gaps affects only the requested width")
        local.undoNotice()
        try expect(local.prefs == both, "Undo restores the previous gaps")
        local.moveWidget(focus, by: -1)
        try expect(local.prefs.widgetPositions == nil && local.prefs.visibleBoard[1] == focus,
                   "The original movement controls still change reading order after manual placement")
        local.undoNotice()
        try expect(local.dropWidget(["daymark-widget-" + focus.id], at: tasks, all: true) &&
                   local.prefs.widgetPositions == nil && local.prefs.visibleBoard.first == focus,
                   "Reordering from the chooser restores automatic packing")
        local.undoNotice()
        try expect(local.prefs == both, "Undo chooser reorder restores the full placement")
        try checkPositionChanges(local, second: second)
        try checkPositionIdentities(local)
    }

    private func checkPositionChanges(_ local: Workspace, second: Database) throws {
        let before = local.prefs
        let items = before.visibleBoard
        let proposal = before.mosaic(width: 842, items: items).placing(2, at: WidgetPosition(column: 0, row: 0))
        let focus = BoardItem(.focus)
        var changed = before
        changed.widgetPositions?[2] = nil
        try second.save(changed)
        try expect(!local.placeWidget(focus, in: proposal, items: items) && local.prefs == changed,
                   "A concurrent change to another column count prevents a stale drop")
        local.resizeWidget(focus, to: .glance)
        try expect(!local.placeWidget(focus, in: proposal, items: items) &&
                   local.prefs.widgetPositions == changed.widgetPositions,
                   "Resizing keeps the coordinates and invalidates a draft for the old size")
        local.prefs = changed
        changed.showTips.toggle()
        try second.save(changed)
        try expect(local.placeWidget(focus, in: proposal, items: items) && local.prefs.showTips == changed.showTips &&
                   local.prefs.mosaic(width: 842, items: items).positions == proposal.positions,
                   "A drop saves displaced cards and preserves unrelated preferences")
        var newer = local.prefs
        newer.disabled.insert(.planner)
        try second.save(newer)
        local.reload()
        local.undoNotice()
        try expect(local.prefs == newer && (try second.get(Preferences.self, id: newer.id)) == newer,
                   "A module change prevents stale undo even after the workspace reloads")
        local.prefs = before
    }

    private func checkPositionIdentities(_ local: Workspace) throws {
        let main = BoardItem(.tasks)
        let companion = BoardItem(companionFor: .tasks)
        let pin = BoardItem(taskID: UUID())
        local.adjustPin(pin, add: true)
        local.changeCompanion(.tasks, add: true)
        let items = local.prefs.visibleBoard
        guard let index = items.firstIndex(of: pin) else { throw DaymarkError("Missing task pin") }
        let grid = local.prefs.mosaic(width: 842, items: items)
        let moved = grid.placing(index, at: WidgetPosition(column: 2, row: 8))
        local.placeWidget(pin, in: moved, items: items)
        let saved = local.prefs
        let positions = saved.widgetPositions?[3]
        try expect(positions?.count == items.count && positions?[pin.id] != positions?[main.id] &&
                   positions?[companion.id] != positions?[main.id], "Pins, companions and main widgets have distinct slots")
        local.hideWidget(pin)
        local.prefs.disabled.insert(.tasks)
        let visible = local.prefs.visibleBoard
        let next = local.prefs.mosaic(width: 842, items: visible).placing(0, at: WidgetPosition(column: 2, row: 3))
        try expect(local.placeWidget(BoardItem(.planner), in: next, items: visible), "Move a visible card while Tasks is off")
        local.prefs.disabled.remove(.tasks)
        local.prefs.show(pin, visible: true)
        let restored = local.prefs.widgetPositions?[3]
        try expect([pin, main, companion].allSatisfy { restored?[$0.id] == positions?[$0.id] },
                   "Hidden or disabled widgets keep their coordinates while another card moves")
        local.adjustPin(pin, add: false)
        try expect(local.prefs.widgetPositions?[3]?[pin.id] == nil &&
                   local.prefs.widgetPositions?[3]?[companion.id] != nil, "Unpin removes only that item’s coordinates")
        local.undoNotice()
        local.changeCompanion(.tasks, add: false)
        try expect(local.prefs.widgetPositions?[3]?[companion.id] == nil &&
                   local.prefs.widgetPositions?[3]?[pin.id] == positions?[pin.id], "Undo unpin and remove only the companion")
    }
}
#endif
