#if DEBUG
import Foundation
import SwiftUI
import AppKit
import DaymarkCore

enum WaitFixture {
    @MainActor static func install(_ model: Workspace, long: Bool) throws {
        let service = WaitService(model.db)
        var board = try service.create(title: long ? "사진 전시 도록 인쇄 준비 및 오전 배송" : "Exhibition catalogue", example: true)
        let proof = board.items[0].id, cover = board.items[1].id
        if long {
            var rule = board.items[0].requirement
            rule.title = "최종 원고 교정과 색상 확인을 위한 인쇄소 전달용 시안"
            rule.owner = "디자인 검토 담당"
            board = try service.apply(.edit(proof, rule), to: board)
        }
        board = try service.apply(.add(.init("Delivery address", owner: "Venue", outside: true)), to: board)
        let outside = board.items[3].id
        board = try service.apply(.add(.init("Packing slip", owner: "Studio", alternatives: [[outside]])), to: board)
        board = try service.apply(.add(.init("Paper stock", owner: "Printer")), to: board)
        board = try service.apply(.add(.init("Color test", owner: "Designer", alternatives: [[board.items[5].id]])), to: board)
        board = try service.apply(.add(.init("Web edition", owner: "Editor", alternatives: [[proof, cover]])), to: board)
        let invitation = try service.issue(outside, on: board)
        try service.report(board: board.id, delivery: outside, ticket: invitation.ticket,
                           revision: invitation.revision, signal: .waiting)
        model.reload()
    }

    @MainActor static func route(_ name: String, model: Workspace) {
        guard let board = model.waitBoards.first else { model.go(.waits); return }
        if name == "waitReports" { model.go(.waits, id: board.id, section: .waitReports) }
        else if name == "waitDelivery", let first = board.items.first {
            model.go(.waits, id: board.id, section: .waitDelivery(first.id))
        } else { model.go(.waits, id: board.id) }
    }
}

extension InteractionChecks {
    func waitChecks() async throws {
        guard model.isPreview, window is SnapshotWindow, NSApp.activationPolicy() == .accessory else {
            throw DaymarkError("Use the isolated preview.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Deliveries.sqlite"))
        let local = Workspace(database: db)
        let env = ProcessInfo.processInfo.environment
        try WaitFixture.install(local, long: env["DAYMARK_LONG"] == "1")
        guard let board = local.waitBoards.first else { throw DaymarkError("Missing board.") }
        let view = try board.analysis()
        try expect(view.rows(.loop).count == 3 && view.rows(.behind).count == 1, "Only the closed group is marked as a loop")
        try expect(view.rows(.ready).count == 1 && view.rows(.later).count == 1, "Ready and possible deliveries stay separate")
        try expect(view.rows(.outside).count == 1 && view.rows(.unknown).count == 1, "An outside report stays unknown")
        guard env["DAYMARK_WAIT_CHECKS"] == "1", let output = env["DAYMARK_PREVIEW"] else { return }
        let panel = SnapshotWindow(contentRect: NSRect(x: 0, y: 0, width: 526, height: 472),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        panel.alphaValue = 0
        panel.isReleasedWhenClosed = false
        panel.workspace = local
        panel.setFrameOrigin(NSPoint(x: -14400, y: -14400))
        defer { panel.orderOut(nil) }
        func present<V: View>(_ content: V, _ width: CGFloat, _ height: CGFloat) async throws {
            panel.setContentSize(.init(width: width, height: height))
            let view = content.environmentObject(local).foregroundStyle(.ink).tint(.brand)
                .frame(width: width, height: height).background(.canvas)
            panel.contentView = NSHostingView(rootView: view)
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(640))
        }
        func capture(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(320))
            guard let host = panel.contentView, panel.alphaValue == 0, panel.frame.maxX < 0 else {
                throw DaymarkError("Expected an offscreen test panel.")
            }
            host.layoutSubtreeIfNeeded()
            guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw DaymarkError("Missing panel.") }
            host.cacheDisplay(in: host.bounds, to: image)
            try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: output)
                .appendingPathComponent(name + ".png"))
        }
        func tap(_ x: CGFloat, _ y: CGFloat) async throws {
            try await click(panel, x: x, y: panel.frame.height - y)
        }
        for (w, h) in [(234,56),(234,182),(530,182),(234,335),(530,335)] {
            try await present(WaitWidget(glance: h == 56), CGFloat(w), CGFloat(h))
            try await capture("widget-\(w)-\(h)")
            try await tap(65, h == 56 ? 27 : 77)
            if h == 56 {
                try expect(local.location.section == .waitDelivery(board.items[0].id), "Glance opens the first loop member")
            } else {
                try expect(local.location.section == .waitState(.ready), "The ready count opens the exact list at \(w) × \(h)")
            }
            local.go(.dashboard)
        }
        for (w, h) in [(234,56),(234,182),(530,182),(234,335),(530,335)] {
            try await present(WaitWidget(glance: h == 56, reports: true), CGFloat(w), CGFloat(h))
            try await capture("reports-\(w)-\(h)")
            if h == 56 {
                try await tap(55, 27)
                try expect(local.location.section == .waitFilter(.incoming), "Report glance opens only the incoming reports")
            } else {
                for (i, value) in WaitReportScope.allCases.enumerated() {
                    try await tap(55, 51 + CGFloat(i * 27))
                    try expect(local.location.section == .waitFilter(value), "\(value.rawValue) opens its own list at \(w) × \(h)")
                    local.go(.dashboard)
                }
            }
            local.go(.dashboard)
        }
        try await present(WaitSheet(panel: .edit(board, board.items[0])), 526, 472)
        try await capture("edit")
        try await present(WaitSheet(panel: .trial(board, board.items[1])), 526, 472)
        try await capture("trial")
        try expect(try db.get(WaitBoard.self, id: board.id) == board, "A trial alternative leaves the original untouched")

        func textField(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView { return text }
            for child in view.subviews {
                if let text = textField(child) { return text }
            }
            return nil
        }
        try await tap(81, 155)
        guard let host = panel.contentView, let text = textField(host) else {
            throw DaymarkError("Missing sample field in the hidden fixture.")
        }
        let sample = "Approved sketch"
        text.insertText(sample, replacementRange: NSRange(location: 0, length: text.string.utf16.count))
        try await capture("entered")
        try await tap(430, 448)
        try expect(try db.get(WaitBoard.self, id: board.id) == board, "Typing a sample cannot approve it")
        try await tap(28, env["DAYMARK_LONG"] == "1" ? 386 : 370)
        try await capture("approved")
        try await tap(430, 448)
        try await Task.sleep(for: .milliseconds(370))
        let reopened = try Database(url: db.url)
        guard let saved = try reopened.get(WaitBoard.self, id: board.id),
              let input = saved.items.last, input.title == sample else {
            throw DaymarkError("Missing approved sample.")
        }
        let changed = try saved.analysis()
        try expect(changed.current.contains(input.id), "Only the sample is received")
        try expect(changed.states[board.items[1].id] == .ready && changed.loops.isEmpty,
                   "An approved sketch frees the designer after reopening")
        try expect(changed.rows(.outside).count == 1 && changed.rows(.unknown).count == 1,
                   "Approving one sample cannot resolve an unrelated outside dependency")
        let updated = WaitService(reopened)
        try await present(WaitSheet(panel: .review(saved, saved.items[1], .record(board.items[1].id, using: nil),
                                                  "Record receipt")), 526, 472)
        try await capture("review")
        try await tap(442, 448)
        try await Task.sleep(for: .milliseconds(340))
        guard let received = try reopened.get(WaitBoard.self, id: board.id) else { throw DaymarkError("Missing board.") }
        try expect(try received.analysis().states[board.items[0].id] == .ready &&
                   received.items[1].receipt?.inputs.first?.id == input.id, "Receiving the cover binds the sketch and frees the editor")
        try await present(WaitSheet(panel: .review(received, received.items[1], .withdraw(board.items[1].id),
                                                  "Withdraw receipt")), 526, 472)
        let newest = try updated.apply(.rename("Saved elsewhere"), to: received)
        try await tap(442, 448)
        try await capture("stale")
        try expect(try db.get(WaitBoard.self, id: board.id) == newest, "A change from another connection stops an outdated review")
    }
}
#endif
