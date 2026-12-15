import DaymarkCore

extension Preferences {
    func hasPositions(columns: Int) -> Bool {
        widgetPositions?[columns]?.isEmpty == false
    }

    func mosaic(width: Double, items: [BoardItem]) -> WidgetMosaic {
        let columns = WidgetGrid(width: width, spans: [], gap: WidgetMosaic.gap).columns
        var positions = [Int: WidgetPosition]()
        if let saved = widgetPositions?[columns] {
            for (index, item) in items.enumerated() {
                positions[index] = saved[item.id]
            }
        }
        return WidgetMosaic(width: width, sizes: items.map(size), positions: positions,
                            expandLast: items.last == BoardItem(.projects))
    }
}

extension Workspace {
    /// Commit the entire proposed grid, including cards displaced by a drop.
    /// Hidden and disabled cards keep their coordinates for later.
    @discardableResult
    func placeWidget(_ item: BoardItem, in grid: WidgetMosaic, items: [BoardItem]) -> Bool {
        let tiles = grid.bands.flatMap(\.tiles)
        guard items == prefs.visibleBoard, items.contains(item), tiles.count == items.count,
              tiles.allSatisfy({ items.indices.contains($0.index) && $0.size == prefs.size(items[$0.index]) }) else {
            toast("The widgets changed. Try moving the widget again.")
            return false
        }
        var saved = prefs.widgetPositions ?? [:]
        var positions = saved[grid.columns] ?? [:]
        for (index, position) in grid.positions { positions[items[index].id] = position }
        saved[grid.columns] = positions
        var updated = prefs
        updated.widgetPositions = saved
        return saveWidgets(updated, notice: "Moved widget")
    }

    @discardableResult
    func compactWidgets(columns: Int) -> Bool {
        guard prefs.hasPositions(columns: columns) else { return false }
        var updated = prefs
        updated.widgetPositions?[columns] = nil
        if updated.widgetPositions?.isEmpty == true { updated.widgetPositions = nil }
        return saveWidgets(updated, notice: "Closed gaps at this width")
    }

    /// Apply and undo the layout only. Preserve unrelated preference changes
    /// made by another window while checking every part of the original board.
    @discardableResult
    func saveWidgets(_ updated: Preferences, notice: String) -> Bool {
        guard updated != prefs else { return false }
        let before = DashboardLayout(name: "", from: prefs)
        let after = DashboardLayout(name: "", from: updated)
        let disabled = prefs.disabled
        do {
            try replaceWidgets(before, with: after, disabled: disabled)
            toast(notice) { [weak self] in
                guard let self else { return }
                do { try self.replaceWidgets(after, with: before, disabled: disabled) }
                catch { self.toast(error.localizedDescription) }
            }
            return true
        } catch {
            toast(error.localizedDescription)
            return false
        }
    }

    private func replaceWidgets(_ previous: DashboardLayout, with next: DashboardLayout,
                                disabled: Set<ModuleID>) throws {
        defer { reload() }
        try db.transaction {
            var current = try db.get(Preferences.self, id: prefs.id) ?? Preferences()
            current.includeNewWidgets()
            guard previous.applying(to: current) == current, current.disabled == disabled else {
                throw DaymarkError("The layout has changed. Review the updated widgets and try again.")
            }
            try db.save(next.applying(to: current))
        }
    }
}
