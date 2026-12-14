#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

extension InteractionChecks {
    func showChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a preview workspace.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Database(url: folder.appendingPathComponent("event.sqlite"))
        let separate = try Database(url: store.url)
        let local = Workspace(database: store)
        let service = ShowService(database: store)
        let order = ShowFixture.screening(day: local.now)
        try service.save(order, replacing: nil)
        let clock = try order.plan.schedule().start
        let first = try service.start(order, rehearsal: false, at: clock)
        guard let live = try service.advance(first, at: clock.addingTimeInterval(180)) else {
            throw DaymarkError("The fixture must have an active interview.")
        }
        local.showFixtureTime = clock.addingTimeInterval(1380)
        local.prefs.order = ModuleID.features.filter { $0 != .show }
        local.reload()
        try expect(local.prefs.order.contains(.show) && !local.prefs.widgets.contains(.show),
                   "New widgets enter the chooser without expanding an existing dashboard")
        local.prefs.hiddenWidgets.remove(.show)
        try expect(local.prefs.widgets.contains(.show), "Adding Run of show makes it available on the board")
        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let host = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.workspace = local
            panel.alphaValue = 0
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13500, y: -13500))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(360))
            return panel
        }
        for width: CGFloat in [234, 300, 530, 950] {
            let wide = width >= 490
            let widget = try await host(ShowWidget().frame(width: width, height: 200))
            defer { widget.orderOut(nil) }
            try await click(widget, x: 30, y: wide ? 95 : 135)
            try expect(local.location == Location(page: .show, id: order.id, section: .showCue(live.current.id)),
                       "Run of show opens the active cue at \(width)")
            let stripWidth = wide ? width * 0.46 : width
            try await click(widget, x: 0.31 * stripWidth, y: wide ? 5 : 99)
            try expect(local.location.section == .showCue(order.plan.cues[2].id),
                       "The duration strip opens the exact question period at \(width)")
            try await click(widget, x: wide ? width - 65 : 41, y: 23)
            try expect(local.location.section == .showCue(order.plan.cues[4].id),
                       "The deadline opens the fixed screening at \(width)")
            local.go(.dashboard)
        }
        local.go(.show, id: order.id)
        guard let preview = ShowRecovery(live: live, at: local.showNow) else {
            throw DaymarkError("Expected a seven-minute recovery.")
        }
        let limited = try await host(ShowCutReview(preview: preview))
        defer { limited.orderOut(nil) }
        try await click(limited, x: 42, y: limited.frame.height - 292)
        try await key(limited, "\r", code: 36, flags: [])
        try expect(try separate.get(ShowLive.self, id: ShowLive.key)?.run.schedule.rows.map(\.target) ==
                   [180, 780, 600, 120, 1500, 300], "Unchecking questions protects their full duration")
        local.undoNotice()
        limited.orderOut(nil)
        guard let latest = local.liveShow, let fresh = ShowRecovery(live: latest, at: local.showNow) else {
            throw DaymarkError("Expected the previous cue lengths after undo.")
        }
        let sheet = try await host(ShowCutReview(preview: fresh))
        defer { sheet.orderOut(nil) }
        try await key(sheet, "\r", code: 36, flags: [])
        try expect(try separate.get(ShowLive.self, id: ShowLive.key)?.run.schedule.rows[2].target == 300,
                   "Return applies reviewed cuts for the current run")
        try expect(try separate.get(ShowOrder.self, id: order.id) == order, "Recovery keeps the original running order")
        local.undoNotice()
        try expect(local.liveShow?.run.schedule == live.run.schedule, "Undo restores protected and flexible lengths")
        sheet.orderOut(nil)
        let panel = try await host(ShowPanel(open: {}))
        defer { panel.orderOut(nil) }
        try await click(panel, x: 180, y: 28)
        try expect(local.liveShow?.heldAt == local.showNow, "Hold in the floating panel persists the suspended countdown")
        local.showFixtureTime = clock.addingTimeInterval(1500)
        let reopened = Workspace(database: separate)
        try expect(reopened.liveShow == local.liveShow, "A second workspace restores the held cue")
        guard let restored = reopened.liveShow else { throw DaymarkError("Expected a held cue.") }
        try expect(ShowRecovery(live: restored, at: local.showNow)?.residual == 120, "Fixed wall time advances while held")
        let page = try await host(ShowPage().frame(width: 870, height: 672))
        defer { page.orderOut(nil) }
        guard let repeatEvent = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: page.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: true, keyCode: 36) else {
            throw DaymarkError("Expected a repeat event.")
        }
        _ = page.performKeyEquivalent(with: repeatEvent)
        try expect(local.liveShow == restored, "Holding the Go shortcut cannot call another cue")
        try await key(page, "\r", code: 36, flags: .command)
        try expect(local.liveShow?.index == 2 && local.liveShow?.heldAt == nil, "Command Return calls the next live cue")
        try await key(page, "z", code: 6, flags: .command)
        try expect(local.liveShow?.index == 1 && local.liveShow?.heldAt == restored.heldAt,
                   "Command Z undoes one mistaken Go and restores the previous hold")
        try await key(page, "\r", code: 36, flags: .command)
        try expect(local.liveShow?.index == 2, "Calling the cue again uses a new reviewed version")
        try expect(try separate.all(FocusSession.self).isEmpty, "Show timing leaves Focus history untouched")
        try await key(page, "p", code: 35, flags: [.command, .shift])
        try expect(local.liveShow?.heldAt != nil, "Keyboard hold uses the current shared clock")
        local.prefs.hiddenWidgets.insert(.show)
        try expect(local.enabled(.show) && !local.prefs.widgets.contains(.show), "Hiding the widget keeps the operator available")
        local.prefs.disabled.insert(.show)
        try expect(local.page == .dashboard && local.liveShow == nil && local.featuredShow == nil,
                   "Disabling Run of show hides operator surfaces")
        local.prefs.disabled.remove(.show)
        try expect(local.liveShow?.index == 2 && local.liveShow?.heldAt != nil, "Re-enabling retains the live cue")
        page.orderOut(nil)
        panel.orderOut(nil)
        var draft = ShowOrder(plan: order.plan, needsReview: true)
        draft.plan.title = "Draft rehearsal"
        try service.save(draft, replacing: nil)
        local.reload()
        let editor = try await host(ShowEditor(original: draft, selected: draft.plan.cues[1].id))
        defer { editor.orderOut(nil) }
        try await key(editor, "\u{f701}", code: 125, flags: [.command, .option])
        try await key(editor, "s", code: 1, flags: .command)
        try expect(try separate.get(ShowOrder.self, id: draft.id)?.needsReview == false,
                   "Command S approves the selected draft without replacing an active run")
        try expect(local.liveShow?.orderID == order.id && local.selection == draft.id,
                   "Another saved order opens independently of the operator")
        try expect(try separate.get(ShowOrder.self, id: draft.id)?.plan.cues[2].id == draft.plan.cues[1].id,
                   "Option Command Down moves an existing cue without changing its identity")
        editor.orderOut(nil)
        guard let current = local.liveShow else { throw DaymarkError("Expected a current cue.") }
        try service.advance(current, endEarly: true, at: local.showNow.addingTimeInterval(30))
        local.reload()
        guard let original = local.item(ShowOrder.self, id: order.id), let run = original.history.first else {
            throw DaymarkError("Expected saved cue timings.")
        }
        let revised = try original.adopting([order.plan.cues[1].id], from: run, includeHolds: true)
        let adoption = try await host(ShowAdoptReview(before: original, after: revised))
        defer { adoption.orderOut(nil) }
        try await key(adoption, "\r", code: 36, flags: [])
        try expect(try separate.get(ShowOrder.self, id: order.id) == revised,
                   "Return uses only the reviewed duration while retaining the old run")
        local.undoNotice()
        try expect(try separate.get(ShowOrder.self, id: order.id) == original,
                   "Undo restores the old plan without losing actual times")
    }
}
#endif
