#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func moduleBrowserChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("modules.sqlite"))
        let local = Workspace(database: db)
        let read = try Database(url: db.url)
        let board = local.prefs.widgets
        local.prefs.bookmark(.goals)
        local.prefs.bookmark(.agents)
        local.prefs.moveFavorite(.agents, by: -1)
        let saved = try read.all(Preferences.self).first
        try expect(saved?.favorites == [.agents,.goals], "Favorite order persists after another connection opens")
        local.prefs.disabled.insert(.agents)
        try expect(ModuleRoute(local.prefs).all.firstIndex(of: .goals) == 1 &&
                   !ModuleRoute(local.prefs).all.contains(.agents), "Disabled favorites do not take a slot")
        local.prefs.disabled.remove(.agents)
        let route = ModuleRoute(local.prefs)
        try expect(route.primary.prefix(3).elementsEqual([.dashboard,.agents,.goals]) && route.all.count == Set(route.all).count,
                   "Enabling a module restores its saved rank without duplicating a destination")
        try expect(board == local.prefs.widgets, "Favorites never move dashboard widgets")
        for width: CGFloat in [610, 630, 733, 890, 1200] {
            let valid = route.all.allSatisfy { active in
                let tabs = route.compactTabs(width, active: active)
                return tabs.contains(active) && Set(tabs).count == tabs.count && tabs.first == .dashboard
                    && tabs.dropFirst().first == .agents
            }
            try expect(valid, "Condensed navigation keeps Favorites and the selected tab at \(Int(width)) points")
        }

        func present<V: View>(_ content: V) async throws -> SnapshotWindow {
            let view = NSHostingView(rootView: content.environmentObject(local).foregroundStyle(.ink))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = view
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(440))
            return panel
        }
        let groups = route.sections.flatMap(\.items)
        try expect(Set(groups) == Set(route.secondary) && groups.count == route.secondary.count,
                   "Every workspace module belongs to exactly one sidebar group")
        var pin = TaskViewRule(name: "Before lunch")
        let project = Project(name: "Film")
        try db.save(pin)
        try db.save(project)
        local.reload()
        local.go(.tasks, id: pin.id)
        try expect(local.sidebarRecordID == pin.id, "The pinned view owns the sidebar selection")
        pin.pinned = false
        try db.save(pin)
        local.reload()
        try expect(local.sidebarRecordID == nil, "Unpinning an open view returns the highlight to Tasks")
        local.go(.tasks, id: TaskViewRule.starters[0].id)
        try expect(local.sidebarRecordID == nil, "A starter highlights Tasks even though it has an ID")
        local.go(.tasks, id: project.id)
        try expect(local.sidebarRecordID == project.id, "A project filter selects its active project shortcut")
        local.go(.tasks, id: project.id, section: .taskMap)
        try expect(local.sidebarRecordID == nil, "A task map highlights the module even if IDs match")
        local.go(.projects, id: project.id)
        try expect(local.sidebarRecordID == nil, "A timeline selects Projects when the shortcut opens Tasks")
        local.prefs.disabled.insert(.tasks)
        try expect(local.sidebarRecordID == project.id, "A project shortcut switches to Projects with Tasks off")
        local.prefs.disabled.remove(.tasks)
        local.go(.dashboard)
        // This test actually resizes the viewport. A route-only check misses
        // a highlighted project that still sits below the visible area.
        local.prefs.folded = []
        local.go(.tasks, id: project.id)
        let sidebar = try await present(Sidebar(compact: true).frame(width: 180))
        defer { sidebar.orderOut(nil) }
        sidebar.setContentSize(NSSize(width: 180, height: 1300))
        try await Task.sleep(for: .milliseconds(240))
        sidebar.setContentSize(NSSize(width: 180, height: 555))
        try await Task.sleep(for: .milliseconds(360))
        try await click(sidebar, x: 68, y: 23)
        try expect(local.page == .settings, "Settings remains reachable below a resized sidebar")
        try await click(sidebar, x: 68, y: 59)
        try expect(local.page == .tasks && local.selection == project.id, "The selected project stays in view on resize")
        try await click(sidebar, x: 68, y: 467)
        try expect(local.page == .dashboard, "Dashboard remains reachable above the scrolled project list")
        sidebar.orderOut(nil)

        let studio = ModuleRoute.Section(group: .studio, items: [.tables,.proofs,.show])
        try expect(studio.displayed(folded: true, active: .show) == [.show] &&
                   studio.displayed(folded: true, active: .library).isEmpty,
                   "A folded group keeps only its active destination visible")
        local.prefs.toggleSidebarGroup(.teamwork, alone: true)
        let reopened = Workspace(database: read)
        try expect(reopened.prefs.folded == Set(SidebarGroup.allCases).subtracting([.teamwork]),
                   "Focusing a sidebar group persists across launches")
        let toggle = try await present(SidebarDisclosure(section: studio, compact: false).frame(width: 184))
        defer { toggle.orderOut(nil) }
        try await click(toggle, x: 67, y: 18)
        try expect(!local.prefs.folded.contains(.studio), "The sidebar header expands its own group")
        try await click(toggle, x: 167, y: 18)
        try expect(local.prefs.folded.contains(.studio) && local.prefs.widgets == board,
                   "Folding a group leaves all Dashboard widgets intact")
        toggle.orderOut(nil)
        local.go(.workspaceMap)
        let bar = try await present(TopNavigation().frame(width: 610, height: 52))
        defer { bar.orderOut(nil) }
        try await click(bar, x: 171, y: 26)
        try expect(local.page == .agents, "The first favorite opens from the 610-point bar")
        try await click(bar, x: 101, y: 26)
        guard case .moduleBrowser = local.modal else { throw DaymarkError("Expected a module browser.") }
        try expect(local.page == .agents, "Opening the module browser keeps the current page")
        bar.orderOut(nil)
        let search = try await present(ModuleBrowser())
        defer { search.orderOut(nil) }
        func editor(_ view: NSView) -> NSTextView? {
            if let field = view as? NSTextView { return field }
            for subview in view.subviews { if let field = editor(subview) { return field } }
            return nil
        }
        guard let root = search.contentView, let input = editor(root) else {
            throw DaymarkError("Expected module search")
        }
        func type(_ text: String) async throws {
            input.insertText(text, replacementRange: NSRange(location: 0, length: input.string.utf16.count))
            try await Task.sleep(for: .milliseconds(220))
        }
        try await type("task")
        let arrow = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: search.windowNumber,
                                            context: nil, characters: arrow, charactersIgnoringModifiers: arrow,
                                            isARepeat: false, keyCode: 125) else { throw DaymarkError("Expected Down") }
        search.sendEvent(event)
        try await Task.sleep(for: .milliseconds(240))
        try await type("zqxxw")
        try await type("audio")
        input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await Task.sleep(for: .milliseconds(390))
        try expect(local.page == .listening, "A search after zero results resets the selected module for Return")
        search.orderOut(nil)
        local.modal = .moduleBrowser
        let picker = try await present(ModuleBrowser())
        defer { picker.orderOut(nil) }
        try await click(picker, x: 250, y: 505 - 124)
        try expect(local.prefs.favorites == [.agents,.goals,.tasks], "A gallery star saves a favorite without opening it")
        try await click(picker, x: 102, y: 505 - 153)
        try expect(local.page == .tasks && local.modal == nil, "A gallery card opens the chosen module")
        picker.orderOut(nil)
        try await catalogChecks()
    }
}
#endif
