#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func memoryRouteChecks(in output: URL) async throws {
        guard model.isPreview, window is SnapshotWindow, NSApp.activationPolicy() == .accessory else {
            throw DaymarkError("Use an invisible preview workspace.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Route.sqlite"))
        let service = MemoryService(database: db)
        var settings = MemoryPolicy()
        settings.enabled = true
        settings.providers = [.statements]
        settings.embedding = .init(provider: .off)
        try service.configure(settings)
        let narrow = ProcessInfo.processInfo.environment["DAYMARK_LONG"] == "1"
        let subject = narrow ? "나무 활자 전시 준비" : "Print exhibition"
        let end = narrow ? "코발트 안료" : "Cobalt pigment"
        let stops = narrow ? ["리넨 인쇄본", "판화 제작 워크숍"] : ["Gallery proofs", "Workshop edition"]
        try service.add(.init(subject: subject, predicate: "uses", object: end,
                              category: .semantic, details: "A suggestion for the large prints.", method: .worker))
        for middle in stops {
            try service.add(.init(subject: subject, predicate: "includes", object: middle,
                                  category: .semantic, details: "Shown on the second floor."))
            try service.add(.init(subject: middle, predicate: "uses", object: end,
                                  category: .semantic, details: "Use the approved batch from the spring delivery."))
        }
        guard let a = try service.nameChoices(subject).first, let b = try service.nameChoices(end).first else {
            throw DaymarkError("Missing test endpoints")
        }
        let pair = try service.routes(from: a.id, to: b.id, trust: .sourced, forward: true, alternate: true)
        guard let other = pair.alternate, other.steps.count == 2, pair.primary.steps.count == 2 else {
            throw DaymarkError("Expected two routes")
        }
        let local = Workspace(database: db), desk = MemoryDesk()
        let size = NSSize(width: narrow ? 554 : 900, height: narrow ? 910 : 990)
        let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                                   backing: .buffered, defer: false)
        panel.alphaValue = 0
        panel.isReleasedWhenClosed = false
        panel.workspace = local
        panel.setFrameOrigin(NSPoint(x: -14800, y: -14800))
        defer { panel.orderOut(nil) }
        func present<V: View>(_ view: V) async throws {
            let content = PageScroll { view }
                .padding(14).environmentObject(local).environmentObject(desk).environmentObject(local.memoryShelf)
                .foregroundStyle(.ink).tint(.brand).environment(\.narrowPage, narrow)
                .frame(width: size.width, height: size.height).background(.canvas)
            panel.contentView = NSHostingView(rootView: content)
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(640))
        }
        func tap(_ x: CGFloat, _ y: CGFloat) async throws {
            try await click(panel, x: x, y: size.height - y)
        }
        func capture(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(720))
            guard panel.alphaValue == 0, panel.frame.maxX < 0, panel.frame.maxY < 0, let host = panel.contentView,
                  let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                throw DaymarkError("Missing offscreen preview frame.")
            }
            host.layoutSubtreeIfNeeded()
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent(name + ".png"))
        }
        func settled() async throws {
            for _ in 0..<160 {
                if local.memoryShelf.overview != nil && !local.memoryShelf.updating {
                    try await Task.sleep(for: .milliseconds(140))
                    return
                }
                try await Task.sleep(for: .milliseconds(100))
            }
            throw DaymarkError(local.memoryShelf.message ?? "The test shelf is still loading.")
        }
        try await settled()
        try await present(MemoryTracePage(start: a, end: b))
        try await capture("first")
        try await tap(size.width - 207, 46)
        try await capture("filters")
        try await tap(160, 160)
        try await capture("sourced")
        let shift: CGFloat = narrow ? 16 : 0
        try await tap(40, 215 + shift)
        try await tap(40, 242 + shift)
        try await capture("compare")
        try await tap(179, 394 + shift)
        try await capture("alternate")
        try await tap(162, 562 + shift)
        try expect(desk.panel?.id == MemoryPanel.fact(other.steps[0].id).id,
                   "The second sourced path opens evidence from the alternate records")
        desk.panel = nil
        try await tap(174, 353 + shift)
        try await tap(162, 562 + shift)
        try expect(desk.panel?.id == MemoryPanel.fact(pair.primary.steps[0].id).id,
                   "Returning to the first path inspects its original claim")
        desk.panel = nil
        try await tap(size.width / 2, 96)
        try await capture("forward")
        try await tap(162, 562 + shift)
        try expect(desk.panel == nil, "Swapping endpoints keeps the forward-only constraint")
        try await tap(40, 215 + shift)
        try await capture("reversed")
        try await tap(162, 562 + shift)
        let reversed = try service.routes(from: b.id, to: a.id, trust: .sourced, alternate: true)
        try expect(desk.panel?.id == reversed.primary.steps.first.map { MemoryPanel.fact($0.id).id },
                   "Allowing reverse links opens the claim with its original direction")
        try expect(try service.receipts().isEmpty, "Tracing a route sends no briefing")
    }
}
#endif
