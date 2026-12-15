#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func widgetDragChecks(in folder: URL) async throws {
        guard model.isPreview, NSApp.activationPolicy() == .accessory, window is SnapshotWindow,
              window.alphaValue == 0, window.frame.maxX < 0, window.frame.maxY < 0,
              model.db.url.lastPathComponent == "Preview.sqlite",
              UUID(uuidString: model.db.url.deletingLastPathComponent().lastPathComponent) != nil else {
            throw DaymarkError("Expected an isolated dashboard preview")
        }
        let layout = DashboardLayout(name: "Positions", widgets: [.tasks, .planner, .focus, .review, .library, .research], wide: [])
        model.prefs = layout.applying(to: model.prefs)
        let before = model.prefs
        let items = before.visibleBoard
        let width = 892.0, height = 800.0
        func positions() -> [Int: WidgetPosition] {
            model.prefs.mosaic(width: width, items: items).positions
        }
        func wait() async throws { try await Task.sleep(for: .milliseconds(440)) }
        func snap(_ panel: SnapshotWindow, _ name: String) throws {
            guard let host = panel.contentView, panel.alphaValue == 0, panel.frame.maxX < 0 else {
                throw DaymarkError("Expected an invisible widget fixture")
            }
            host.layoutSubtreeIfNeeded()
            func fits(_ view: NSView) -> Bool {
                if let scroll = view as? NSScrollView { return scroll.frame.width <= host.bounds.width + 0.5 }
                return view.subviews.allSatisfy { fits($0) }
            }
            try expect(fits(host), "Scrollbars fit inside the dashboard at " + name)
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw DaymarkError("Missing widget snapshot") }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
        }
        func mouse(_ panel: SnapshotWindow, _ type: NSEvent.EventType, _ x: Double, _ y: Double) throws {
            guard panel.alphaValue == 0, panel.frame.maxX < 0, let event = NSEvent.mouseEvent(
                with: type, location: CGPoint(x: x, y: y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { throw DaymarkError("Missing mouse event") }
            panel.sendEvent(event)
        }
        func press(_ panel: SnapshotWindow, _ text: String, _ code: UInt16) async throws {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                    characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)
                else { throw DaymarkError("Missing key event") }
            panel.sendEvent(event)
            try await wait()
        }
        model.editingDashboard = false
        let panel = try await stylePanel(DashboardPage().frame(width: width, height: height), in: model)
        defer { panel.orderOut(nil) }
        try snap(panel, "board")
        try mouse(panel, .leftMouseDown, 70, height - 28)
        try await Task.sleep(for: .milliseconds(690))
        try mouse(panel, .leftMouseUp, 70, height - 28)
        try await wait()
        try expect(model.editingDashboard && model.page == .dashboard, "Press and hold a widget title to arrange without opening")
        try snap(panel, "editing")
        let y = height - 170
        try mouse(panel, .leftMouseDown, 94, y)
        for x: Double in [123, 200, 296, 400] {
            try await Task.sleep(for: .milliseconds(90))
            try mouse(panel, .leftMouseDragged, x, y)
        }
        try await wait()
        try snap(panel, "preview")
        try expect(before == model.prefs, "A moving card only previews the placement")
        try mouse(panel, .leftMouseUp, 400, y)
        try await wait()
        try snap(panel, "swapped")
        try expect(positions()[0] == WidgetPosition(column: 1, row: 0) && positions()[1] == WidgetPosition(column: 0, row: 0),
                   "Drop on another card to swap both positions")
        try await fixtureDrag(panel, from: CGPoint(x: 398, y: y), to: CGPoint(x: 700, y: y - 488))
        try snap(panel, "gap")
        try expect(positions()[0] == WidgetPosition(column: 2, row: 3), "Drop at a half-height grid cell")
        let moved = model.prefs
        try await fixtureDrag(panel, from: CGPoint(x: 94, y: y), to: CGPoint(x: -55, y: y))
        try expect(model.prefs == moved, "Dropping outside the dashboard leaves the layout unchanged")
        try await click(panel, x: 94, y: y)
        try await press(panel, "\u{F703}", 124)
        try expect(positions()[1] == WidgetPosition(column: 1, row: 0), "Move a selected widget with the right arrow")
        let keyed = model.prefs
        try mouse(panel, .leftMouseDown, 400, y)
        try mouse(panel, .leftMouseDragged, 698, y)
        try await press(panel, "\u{1B}", 53)
        try mouse(panel, .leftMouseUp, 698, y)
        try await wait()
        try expect(model.editingDashboard && model.prefs == keyed, "Escape cancels an active move without leaving edit mode")
        try await press(panel, "\u{1B}", 53)
        try expect(!model.editingDashboard, "Escape leaves editing when no card is moving")
        try snap(panel, "finished")
        let other = Workspace(database: try Database(url: model.db.url))
        other.reload()
        try expect(other.prefs.mosaic(width: width, items: items).positions == positions(), "Relaunch restores the precise placements")
        panel.orderOut(nil)

        model.editingDashboard = true
        let narrow = try await stylePanel(WidgetArrangement(suppressMotion: true, items: items, width: 298, height: 540)
            .frame(width: 298, height: 540), in: model)
        defer { narrow.orderOut(nil) }
        try snap(narrow, "narrow")
        try await fixtureDrag(narrow, from: CGPoint(x: 110, y: 382), to: CGPoint(x: 110, y: 230))
        try expect(model.prefs.mosaic(width: 298, items: items).positions[0] == WidgetPosition(column: 0, row: 1),
                   "Reduce Motion retains dragging on one column")
        try expect(positions() == keyed.mosaic(width: width, items: items).positions, "Narrow editing preserves the wide layout")
        try snap(narrow, "narrow-moved")
        try await click(narrow, x: 109, y: 410)
        try expect(model.prefs.mosaic(width: 298, items: items).positions[0]?.row == 0, "Click an empty guide to position a selected widget")
        try mouse(narrow, .leftMouseDown, 95, 375)
        try mouse(narrow, .leftMouseDragged, 95, 240)
        try mouse(narrow, .leftMouseDragged, 95, 14)
        try await Task.sleep(for: .milliseconds(1350))
        try snap(narrow, "scroll")
        try mouse(narrow, .leftMouseUp, 95, 14)
        try await wait()
        try snap(narrow, "scrolled")
        try expect((model.prefs.mosaic(width: 298, items: items).positions[0]?.row ?? -1) >= 4,
                   "Holding a drag at the edge scrolls to drop targets outside the original viewport")
        narrow.orderOut(nil)
        for width in [556.0, 842, 1128] {
            let fixture = try await stylePanel(DashboardPage().frame(width: width, height: 490), in: model)
            defer { fixture.orderOut(nil) }
            try snap(fixture, "at-\(Int(width))")
            if width == 556 {
                try await press(fixture, "\r", 36)
                try await press(fixture, "]", 30)
                try await press(fixture, "\u{F702}", 123)
                try expect(model.prefs.mosaic(width: width, items: items).positions[1]?.column == 0,
                           "Select and move a second widget with only the keyboard")
                try snap(fixture, "keyboard")
                try await click(fixture, x: 238, y: 406)
                try expect(!model.prefs.visibleBoard.contains(items[1]), "The hide button works during arrangement")
                try expect(model.compactWidgets(columns: 2) && !model.prefs.hasPositions(columns: 2),
                           "Auto-fit clears the selected grid")
                model.prefs = keyed
            }
        }
    }
}
#endif
