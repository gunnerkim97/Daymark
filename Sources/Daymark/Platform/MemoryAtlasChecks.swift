#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    /// Offscreen, entirely separate from the workspace in the preview.
    func memoryAtlasChecks(in folder: URL? = nil) async throws {
        guard model.isPreview, window is SnapshotWindow, NSApp.activationPolicy() == .accessory else {
            throw DaymarkError("Expected an invisible preview workspace.")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let db = try Database(url: directory.appendingPathComponent("Atlas.sqlite"))
        let service = MemoryService(database: db)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.statements]
        policy.embedding = .init(provider: .off)
        try service.configure(policy)

        let guide = "Field guide"
        let day = Date(timeIntervalSince1970: 1_704_067_200)
        let statements = [(guide, "includes", "Canal map"), (guide, "uses", "Ink"),
                          (guide, "needs", "Layout"), ("Layout", "printed by", "Aster")]
        for (i, words) in statements.enumerated() {
            try service.add(MemoryEntry(subject: words.0, predicate: words.1, object: words.2, category: .decision,
                                        details: "Approved during the morning proof.",
                                        now: day.addingTimeInterval(-Double(i) * 86_400)))
        }
        let facts = try service.timeline(filter: .current)
        guard let primary = facts.first, let group = MemoryAtlasGroup.partition(facts).first else {
            throw DaymarkError("Expected a connected neighborhood.")
        }
        let plot = AtlasPlot(group.scene(), selected: primary)
        let hub = plot.marks.first { $0.id == primary.subject.id }
        try expect(hub?.contextItem.id == primary.id && hub?.fact.id != primary.id,
                   "Atlas context actions retain the highlighted claim while a click advances")
        var inspected: MemoryFact?
        var carried: String?
        let size = NSSize(width: 1030, height: 810)
        func root(_ revision: Int64) -> some View {
            PageScroll {
                MemoryAtlas(service: service, project: nil, revision: revision, openSearch: { text, _ in carried = text }) { inspected = $0 }
            }
            .padding(12).environmentObject(model).foregroundStyle(.ink).tint(.brand)
            .frame(width: size.width, height: size.height).background(.canvas)
        }
        let host = NSHostingView(rootView: root(1))
        let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: size),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.contentView = host
        panel.setFrameOrigin(NSPoint(x: -13400, y: -13400))
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(460))
        func press(_ x: CGFloat, _ y: CGFloat) async throws {
            try await click(panel, x: x, y: size.height - y)
        }
        func verify(_ index: Int, _ name: String, y: CGFloat = 445) async throws {
            inspected = nil
            try await press(744, y)
            try expect(facts.indices.contains(index) && inspected == facts[index], name)
        }

        func sendKey(_ text: String, code: UInt16, flags: NSEvent.ModifierFlags = []) async throws {
            guard panel.frame.maxX < 0, panel.frame.maxY < 0, panel.alphaValue == 0 else {
                throw DaymarkError("Expected an invisible test window.")
            }
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                                   timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: panel.windowNumber, context: nil, characters: text,
                                                   charactersIgnoringModifiers: text, isARepeat: false,
                                                   keyCode: code) else { throw DaymarkError("Unable to create a test key.") }
                panel.sendEvent(event)
            }
            try await Task.sleep(for: .milliseconds(180))
        }

        try await verify(0, "Atlas opens the actual selected evidence")
        try await press(645, 91)
        try await press(48, 136)
        try await Task.sleep(for: .milliseconds(200))
        for _ in 0..<2 { try await sendKey("\u{f703}", code: 124, flags: [.function]) }
        try await press(274, 259)
        try await press(672, 91)
        try await verify(1, "Atlas keyboard pan and zoom keep node clicks aligned")
        inspected = nil
        try await press(314, 585)
        try await sendKey("\u{f701}", code: 125, flags: [.function])
        try await sendKey("\r", code: 36)
        try expect(facts.indices.contains(2) && inspected == facts[2], "Atlas keyboard row navigation and evidence")
        try await verify(2, "Atlas list and map share one selection")
        try await press(760, 115)
        try await press(182, 71)
        try await press(315, 702)
        try await verify(3, "Atlas two-step focus reaches the cited neighbor", y: 482)
        try await press(25, 30)
        try await verify(2, "Atlas Back restores the previous selection")
        try await press(232, 29)
        try await press(604, 222)
        try await verify(0, "Atlas date opens the exact source assertion", y: 438)

        inspected = nil
        policy = try MemoryPolicy.current(db)
        policy.enabled = false
        try service.configure(policy)
        try await press(744, 438)
        try expect(inspected == nil, "Atlas refuses a stale evidence click after revocation")
        host.rootView = root(2)
        try await Task.sleep(for: .milliseconds(360))
        try await press(744, 445)
        try expect(inspected == nil, "Atlas drops stale controls when its revision changes")
        policy = try MemoryPolicy.current(db)
        policy.enabled = true
        try service.configure(policy)
        host.rootView = root(3)
        try await Task.sleep(for: .milliseconds(460))
        try await verify(0, "Atlas reloads authorized records on a new revision")

        guard let folder else { return }
        func capture(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(550))
            host.layoutSubtreeIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw DaymarkError("Unable to capture atlas search") }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
        }
        try db.transaction {
            for i in 0..<MemoryAtlasRequest.pageSize {
                try db.save(MemoryEntry(subject: "Route", predicate: "includes", object: "Stop \(i)", category: .decision,
                                        now: day.addingTimeInterval(Double(i + 1))))
            }
            try db.save(MemoryEntry(subject: "Zinnia", predicate: "includes", object: "Café", category: .decision,
                                    now: day.addingTimeInterval(-1_000_000)))
        }
        host.rootView = root(4)
        try await Task.sleep(for: .milliseconds(850))
        try await press(841, 28)
        try await sendKey("z", code: 6)
        try await capture("empty")
        try await press(603, 269)
        try await capture("handoff")
        try expect(carried == "z", "Atlas transfers the original query to Search without executing it")
        try await press(432, 269)
        try await capture("older")
        inspected = nil
        try await press(749, 482)
        try expect(inspected?.subject.name == "Zinnia", "Find the exact evidence beyond the first 160 items")
        try await press(26, 29)
        try await capture("back")
    }
}
#endif
