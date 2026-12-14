#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

extension InteractionChecks {
    func catalogChecks() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("widgets.sqlite"))
        let local = Workspace(database: db)
        let initial = local.prefs
        func width(_ count: Int, largest: Int? = nil) -> CGFloat {
            NSHostingView(rootView: CountWithUnit(count, "run", "runs", largest: largest)
                .font(.system(size: 12, weight: .medium))).fittingSize.width
        }
        try expect(width(1) == width(2) && width(2) < width(114),
                   "A singular label reserves the plural unit width while extra digits can grow")
        try expect(Set([1, 12, 114].map { width($0, largest: 114) }) == [width(114)],
                   "A shared maximum holds Status in one column across run counts")
        local.go(.tasks)
        let rail = try await stylePanel(Sidebar(compact: false).frame(width: 180, height: 755), in: local)
        defer { rail.orderOut(nil) }
        try await click(rail, x: 72, y: rail.frame.height - 106)
        try expect(local.page == .dashboard,
                   "A one-line title keeps Dashboard in place in a narrow, tall sidebar")
        try await click(rail, x: 150, y: rail.frame.height - 61)
        guard case .moduleBrowser = local.modal else { throw DaymarkError("Expected the module browser") }
        local.modal = nil
        rail.orderOut(nil)

        let article = Note(title: "밀물 기록")
        try db.save(article)
        local.reload()
        let note = BoardItem(.library, article.id)
        let agent = BoardItem(.agents)
        let usage = BoardItem(companionFor: .agents)
        let hidden = BoardItem(.watchlist)
        local.prefs.pin(note)
        try expect(WidgetCatalogFilter(query: " 밀물 ").items(in: local) == [note] &&
                   WidgetCatalogFilter(scope: .pins).items(in: local) == [note],
                   "Find the live title of a Korean pin without putting it in preferences")
        try expect(WidgetCatalogFilter(query: "model usage").items(in: local) == [agent],
                   "Discover a second view by name before it has been added")
        local.prefs.setCompanion(for: .agents, visible: true)
        try expect(WidgetCatalogFilter(query: "Model usage").items(in: local) == [usage],
                   "A split view matches its own name only once")
        local.prefs.disabled = [.tasks, .library]
        try expect(WidgetCatalogFilter(query: "밀물").items(in: local).isEmpty &&
                   WidgetCatalogFilter(scope: .pins).items(in: local).first?.title(in: local) == nil,
                   "A disabled pin cannot leak its title through a search result")
        try expect(local.prefs.missingWidgetDependencies(.watchlist) == [.tasks] &&
                   local.prefs.missingWidgetDependencies(.workshop) == [.library, .tasks] &&
                   local.prefs.missingWidgetDependencies(.review) == [.tasks] &&
                   local.prefs.missingWidgetDependencies(.updates) == [.library],
                   "Unavailable widget views identify just their missing modules")
        let showing = Set(WidgetCatalogFilter(scope: .visible).items(in: local))
        let missing = Set(WidgetCatalogFilter(scope: .hidden).items(in: local))
        try expect(showing == Set(local.prefs.visibleBoard) && showing.isDisjoint(with: missing) &&
                   missing.union(showing) == Set(local.prefs.board),
                   "Every widget belongs to the right visibility filter")
        local.prefs = initial
        func editor(_ root: NSView) -> NSTextView? {
            if let text = root as? NSTextView { return text }
            for view in root.subviews { if let field = editor(view) { return field } }
            return nil
        }
        func type(_ text: String, in panel: SnapshotWindow) async throws -> NSTextView {
            guard let root = panel.contentView, let input = editor(root) else { throw DaymarkError("Missing search field") }
            input.insertText(text, replacementRange: NSRange(location: 0, length: input.string.utf16.count))
            try await Task.sleep(for: .milliseconds(235))
            return input
        }
        func down(_ panel: SnapshotWindow) async throws {
            let arrow = String(UnicodeScalar(NSDownArrowFunctionKey)!)
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
                                              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                              context: nil, characters: arrow, charactersIgnoringModifiers: arrow,
                                              isARepeat: false, keyCode: 125) else { throw DaymarkError("Expected Down") }
            panel.sendEvent(event)
            try await Task.sleep(for: .milliseconds(240))
        }
        // Limit results so the second match is predictable as the catalog grows.
        local.prefs.disabled = Set(ModuleID.features).subtracting([.tasks, .focus, .briefing, .forecast])
        let search = try await stylePanel(ModuleBrowser(), in: local)
        defer { search.orderOut(nil) }
        let query = try await type("task", in: search)
        try await down(search)
        query.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await Task.sleep(for: .milliseconds(260))
        try expect(local.page == .focus, "Down and Return can open the second module in typed results")
        search.orderOut(nil)

        local.prefs = initial
        local.prefs.favoriteModules = [.updates, .drafts, .writing]
        let favorites = try await stylePanel(ModuleBrowser(), in: local)
        defer { favorites.orderOut(nil) }
        try await click(favorites, x: 325, y: favorites.frame.height - 75)
        try await click(favorites, x: 489, y: favorites.frame.height - 122)
        guard let surface = favorites.contentView, let favoriteField = editor(surface) else {
            throw DaymarkError("Missing favorites search field")
        }
        favoriteField.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await Task.sleep(for: .milliseconds(260))
        try expect(local.prefs.favorites == [.drafts, .updates, .writing] && local.page == .updates,
                   "Return follows a favorite moved down one row")
        favorites.orderOut(nil)

        local.prefs = initial
        let layouts = try await stylePanel(LayoutGallery(), in: local)
        defer { layouts.orderOut(nil) }
        let old = try db.get(Preferences.self, id: initial.id)
        try await click(layouts, x: 86, y: layouts.frame.height - 103)
        try await down(layouts)
        try await click(layouts, x: 533, y: layouts.frame.height - 31)
        try await click(layouts, x: 464, y: layouts.frame.height - 125)
        try expect(try db.get(Preferences.self, id: initial.id) == old && local.prefs == initial,
                   "Browsing layouts, changing preview columns and inspecting widgets leave the board intact")
        try await key(layouts, "\r", code: 36, flags: [])
        try expect(local.prefs.visibleBoard.first == BoardItem(.writing) && local.prefs.visibleBoard.contains(BoardItem(.research)),
                   "Down and Return apply the writing layout from its preview")
        layouts.orderOut(nil)
        local.undoNotice()
        try expect(local.prefs == initial, "Undo restores the earlier board after a preview")
        let widgets = try await stylePanel(WidgetEditor(), in: local)
        defer { widgets.orderOut(nil) }
        try await key(widgets, "f", code: 3, flags: .command)
        _ = try await type("Watchlist", in: widgets)
        try await click(widgets, x: 458, y: widgets.frame.height - 151)
        try expect(local.prefs.visibleBoard.contains(hidden) && local.prefs.order == initial.order,
                   "The first filtered switch reveals Watchlist in its existing position")
        try await click(widgets, x: 394, y: widgets.frame.height - 151)
        try await key(widgets, "f", code: 3, flags: .command)
        guard let root = widgets.contentView, let input = editor(root) else { throw DaymarkError("Widget search unavailable") }
        try expect(input.string.isEmpty && local.prefs.order == initial.order,
                   "Locate returns to the full list without moving the filtered widget")
        try await click(widgets, x: 500, y: widgets.frame.height - 261)
        try expect(local.prefs.visibleBoard.contains(BoardItem(companionFor: .watchlist)),
                   "The located Watchlist exposes its own second view in the full list")
        widgets.orderOut(nil)
        let manage = try await stylePanel(SettingsPage().frame(width: 520, height: 475), in: local)
        defer { manage.orderOut(nil) }
        try await key(manage, "f", code: 3, flags: .command)
        _ = try await type("Watchlist", in: manage)
        try await click(manage, x: 481, y: manage.frame.height - 155)
        try expect(local.prefs.disabled == [.watchlist] && !local.prefs.visibleBoard.contains(hidden),
                   "Settings can turn off the filtered module and hide its widget at 520 points")
        try await click(manage, x: 354, y: manage.frame.height - 66)
        try await click(manage, x: 481, y: manage.frame.height - 155)
        try expect(local.prefs.disabled.isEmpty && local.prefs.visibleBoard.contains(hidden),
                   "The Off filter lets a returning user restore a module and its previous widget")
        manage.orderOut(nil)
        local.prefs = initial
        let match = WidgetCatalogFilter(query: "Briefing history").preview(BoardItem(.memory), in: initial)
        let preview = try await stylePanel(WidgetStyleEditor(BoardItem(.memory), in: initial, preview: match), in: local)
        defer { preview.orderOut(nil) }
        try expect(match == .memoryHistory && local.prefs == initial,
                   "A matching second view can be inspected without changing a saved style")
        try await key(preview, "\r", code: 36, flags: [])
        try expect(local.prefs.style(BoardItem(.memory)) == .memoryHistory &&
                   !local.prefs.visibleBoard.contains(BoardItem(.memory)),
                   "Applying a matching style respects an intentionally hidden widget")
        preview.orderOut(nil)

        for width: CGFloat in [234, 530] {
            local.go(.dashboard)
            let writer = try await stylePanel(WritingWidget().frame(width: width, height: 200), in: local)
            defer { writer.orderOut(nil) }
            try await click(writer, x: 92, y: width == 234 ? 34 : 58)
            try expect(local.location == Location(page: .writing, section: .writingNew) &&
                       local.items(Manuscript.self).isEmpty,
                       "New manuscript opens the editor before saving at \(width) points")
        }
    }
}
#endif
