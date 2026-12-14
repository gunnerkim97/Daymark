#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func decisionUpdateChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Use a temporary update preview.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Updates.sqlite"))
        let local = Workspace(database: db)
        let service = DecisionUpdateService(database: db)
        let other = DecisionUpdateService(database: try Database(url: db.url))
        var active = [SnapshotWindow]()
        defer { for panel in active { panel.orderOut(nil) } }
        func host<V: View>(_ view: V, _ name: String) async throws -> SnapshotWindow {
            let content = view.environmentObject(local).foregroundStyle(.ink).background(.canvas).tint(.brand)
            let root = NSHostingView(rootView: content)
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: root.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.alphaValue = 0
            panel.isReleasedWhenClosed = false
            panel.workspace = local
            panel.contentView = root
            panel.setFrameOrigin(NSPoint(x: -14300, y: -15200))
            panel.orderBack(nil)
            active.append(panel)
            try await Task.sleep(for: .milliseconds(360))
            if let path = ProcessInfo.processInfo.environment["DAYMARK_PREVIEW"], panel.frame.maxX < 0,
               panel.alphaValue == 0, let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
                root.cacheDisplay(in: root.bounds, to: bitmap)
                let url = URL(fileURLWithPath: path).appendingPathComponent("updates-" + name + ".png")
                try bitmap.representation(using: .png, properties: [:])?.write(to: url)
            }
            return panel
        }
        var old = Preferences()
        old.order.removeAll { $0 == .updates }
        old.hiddenWidgets.remove(.updates)
        try db.save(old)
        local.reload()
        let block = BoardItem(.updates)
        try expect(local.prefs.order.contains(.updates) && !local.prefs.widgets.contains(.updates),
                   "Old boards gain Decision updates without changing the Dashboard")
        let empty = try await host(DecisionUpdatesWidget(glance: true).frame(width: 234, height: 56), "empty")
        try await click(empty, x: 105, y: 25)
        try expect(local.page == .updates && local.selection == nil, "The empty update card opens the decision starter")
        empty.orderOut(nil)
        guard let id = try UpdateFixture.install(local, long: false) else { throw DaymarkError("Missing log.") }
        let board = try service.board(id)
        guard let lead = board.rows.first, let current = board.current else { throw DaymarkError("Missing decision.") }
        try expect(board.pending.count == 2 && board.waiting.count == 1 && board.versions.count == 3,
                   "The three revisions distinguish first notice from correction and reply")
        try expect(local.prefs.sizes(block) == [.glance, .standard, .wide, .tall, .large] &&
                   local.prefs.styles(block) == [.standard, .updateReplies], "Both update cards support all five sizes")
        for style: DashboardStyle in [.standard, .updateReplies] {
            let waiting = style == .updateReplies
            let section: PageSection = waiting ? .updatesWaiting : .updatesNeeded
            for size in local.prefs.sizes(block) {
                local.go(.dashboard)
                let width: CGFloat = size == .wide || size == .large ? 515 : 234
                let widget = try await host(WidgetBody(item: block, style: style, size: size).frame(width: width),
                                            (waiting ? "replies-" : "needed-") + size.rawValue)
                try await click(widget, x: 92, y: widget.frame.height - 21)
                try expect(local.page == .updates && local.selection == nil && local.location.section == section,
                           "Decision count opens \(waiting ? "pending replies" : "people to tell") from \(size.rawValue)")
                if size != .glance {
                    try await click(widget, x: 100, y: widget.frame.height - 66)
                    try expect(local.selection == id && local.location.section == section,
                               "The exact decision opens with the same filter from \(size.rawValue)")
                }
                widget.orderOut(nil)
            }
        }

        local.go(.updates, id: id)
        let grid = try await host(DecisionUpdatesPage().frame(width: 740, height: 645), "grid")
        try expect(grid.frame.width == 740, "The version matrix fits its fixed columns")
        try await click(grid, x: 394, y: grid.frame.height - 249)
        try expect(local.page == .library && local.selection == board.versions.first?.id,
                   "The v1 column opens the correct original decision")
        local.go(.updates, id: id)
        grid.orderOut(nil)
        let entry = try await host(DecisionUpdateSheet(board: board, action: .entry(lead, current)), "entry")
        try await click(entry, x: 189, y: 166)
        try await key(entry, "\r", code: 36, flags: [])
        try expect(try other.board(id).row(lead.id)?.need == .waiting, "Selecting Told and pressing Return records a conversation")
        entry.orderOut(nil)
        local.undoNotice()
        try expect(try other.board(id).row(lead.id)?.need == .correction, "Undo restores the original correction")
        let stale = try await host(DecisionUpdateSheet(board: try service.board(id), action: .privacy), "privacy")
        _ = try other.apply(.include("Second shift"), to: other.board(id))
        try await click(stale, x: 445, y: 23)
        try expect(try !service.board(id).shareCounts, "A second client prevents an older sharing action")
        stale.orderOut(nil)
        local.reload()
        local.prefs.disabled.insert(.people)
        try expect(try service.board(id).row(lead.id) == nil, "People off hides the linked profile immediately")
        local.prefs.disabled.insert(.library)
        local.go(.dashboard)
        let locked = try await host(DecisionUpdatesWidget(glance: true).frame(width: 234, height: 56), "locked")
        try await click(locked, x: 107, y: 27)
        try expect(local.page == .settings, "A disabled Library offers settings only")
        local.prefs.disabled.insert(.updates)
        try expect(!local.prefs.widgets.contains(.updates) && (try? service.board(id)) == nil,
                   "Turning off updates hides both access paths")
    }
}
#endif
