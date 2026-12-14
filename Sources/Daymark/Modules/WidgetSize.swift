import DaymarkCore
import SwiftUI

extension WidgetSize {
    var title: String { rawValue.capitalized }
    var togglingWidth: Self {
        switch self {
        case .glance, .standard: return .wide
        case .wide: return .standard
        case .tall: return .large
        case .large: return .tall
        }
    }
    var bodyHeight: CGFloat { height - 71 }
    var footprint: String {
        switch self {
        case .glance: return "Half height"
        case .standard: return "One column"
        case .wide: return "Two columns"
        case .tall: return "Double height"
        case .large: return "Two by two"
        }
    }
}

extension BoardItem {
    var supportsGlance: Bool {
        if isPin { return Self.supported.contains(module) }
        switch module {
        case .tasks, .planner, .focus, .review, .library, .research, .agents, .routines, .projects,
             .briefing, .workspaceMap, .forecast, .habits, .goals, .canvas, .people, .proposals,
             .proofs, .tables, .rehearsal, .desks, .show, .questions, .drafts, .listening, .transforms, .writing,
             .diary, .packs, .memory, .watchlist, .workshop, .claims, .dispatch, .updates, .paperReturn, .before, .days, .figures, .briefReview, .trials, .planB, .returnWindows, .waits:
            return true
        default: return false
        }
    }
}

extension Preferences {
    func available(_ item: BoardItem) -> Bool {
        !disabled.contains(item.module) && (!item.isCompanion || styles(item).count > 1)
    }

    func hasCompanion(_ item: BoardItem) -> Bool {
        guard !item.isPin else { return false }
        return pins?.contains { $0.item == BoardItem(companionFor: item.module) } == true
    }

    /// Independent cards keep their own identity when moved, hidden or resized.
    /// Recombining them restores the main card's style switch.
    func styleChoices(_ item: BoardItem) -> [DashboardStyle] {
        hasCompanion(item) ? [style(item)] : styles(item)
    }

    func sizes(_ item: BoardItem) -> [WidgetSize] {
        var choices: [WidgetSize] = item.supportsGlance ? [.glance, .standard, .wide] : [.standard, .wide]
        if styleChoices(item).count > 1 || item.supportsDetail {
            choices += [.tall, .large]
        }
        return choices
    }

    /// Normal and wide layouts continue to use their original width flags.
    /// A dependency turning off can temporarily collapse a paired widget.
    func size(_ item: BoardItem) -> WidgetSize {
        if let raw = widgetSizes?[item.id], let size = WidgetSize(rawValue: raw), sizes(item).contains(size) {
            return size
        }
        return wide(item) ? .wide : .standard
    }

    mutating func setSize(_ size: WidgetSize, for item: BoardItem) {
        guard sizes(item).contains(size) else { return }
        if item.isMain {
            if size.columns == 2 { wideWidgets.insert(item.module) }
            else { wideWidgets.remove(item.module) }
        } else {
            guard let index = pins?.firstIndex(where: { $0.item == item }) else { return }
            pins?[index].wide = size.columns == 2
        }
        var values = widgetSizes ?? [:]
        values[item.id] = size == .standard || size == .wide ? nil : size.rawValue
        widgetSizes = values.isEmpty ? nil : values
    }

    mutating func clearSize(of item: BoardItem) {
        widgetSizes?[item.id] = nil
        if widgetSizes?.isEmpty == true { widgetSizes = nil }
    }

    mutating func setCompanion(for module: ModuleID, visible: Bool) {
        let main = BoardItem(module)
        let other = BoardItem(companionFor: module)
        var items = board
        if visible {
            guard available(other), !hasCompanion(main), let index = items.firstIndex(of: main) else { return }
            if size(main).rows == 4 { setSize(wide(main) ? .wide : .standard, for: main) }
            items.insert(other, at: index + 1)
        } else {
            guard hasCompanion(main) else { return }
            items.removeAll { $0 == other }
            clearSize(of: other)
        }
        arrange(items)
    }

    func mosaic(width: Double, items: [BoardItem]) -> WidgetMosaic {
        WidgetMosaic(width: width, sizes: items.map(size), expandLast: items.last == BoardItem(.projects))
    }
}

extension Workspace {
    func resizeWidget(_ item: BoardItem, to size: WidgetSize) {
        let original = WidgetAppearance(item, in: prefs)
        var draft = original
        draft.size = size
        do { try changeWidget(original, to: draft) }
        catch { toast(error.localizedDescription) }
    }

    func changeCompanion(_ module: ModuleID, add: Bool) {
        var updated = prefs
        updated.setCompanion(for: module, visible: add)
        saveWidgets(updated, notice: add ? "Added the second \(module.title) widget" : "Removed the second \(module.title) widget")
    }

    func combineWidgets(_ module: ModuleID, as size: WidgetSize) {
        let main = BoardItem(module)
        guard size.rows == 4, prefs.hasCompanion(main), prefs.styles(main).count > 1 else { return }
        var updated = prefs
        updated.setCompanion(for: module, visible: false)
        updated.setSize(size, for: main)
        updated.show(main, visible: true)
        saveWidgets(updated, notice: "Combined the \(module.title) widgets")
    }

    private func saveWidgets(_ updated: Preferences, notice: String) {
        guard updated != prefs else { return }
        let before = DashboardLayout(name: "", from: prefs)
        let after = DashboardLayout(name: "", from: updated)
        do {
            try replaceWidgets(before, with: after)
            toast(notice) { [weak self] in
                guard let self else { return }
                do { try self.replaceWidgets(after, with: before) }
                catch { self.toast(error.localizedDescription) }
            }
        } catch { toast(error.localizedDescription) }
    }

    private func replaceWidgets(_ previous: DashboardLayout, with next: DashboardLayout) throws {
        defer { reload() }
        try db.transaction {
            let current = try db.get(Preferences.self, id: prefs.id) ?? prefs
            guard previous.applying(to: current) == current, current.disabled == prefs.disabled else {
                throw DaymarkError("The layout has changed. Review the updated widgets and try again.")
            }
            try db.save(next.applying(to: current))
        }
    }
}
