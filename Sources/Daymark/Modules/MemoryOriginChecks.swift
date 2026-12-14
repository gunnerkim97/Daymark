#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func memoryOriginChecks(in folder: URL) async throws {
        guard model.isPreview, NSApp.activationPolicy() == .accessory, window is SnapshotWindow,
              window.alphaValue == 0, window.frame.maxX < 0, window.frame.maxY < 0,
              ProcessInfo.processInfo.environment["DAYMARK_EMPTY"] == "1",
              model.db.url.lastPathComponent == "Preview.sqlite",
              UUID(uuidString: model.db.url.deletingLastPathComponent().lastPathComponent) != nil,
              model.items(AgentProfile.self).isEmpty else { throw DaymarkError("Expected an empty origin fixture") }
        let memory = MemoryService(database: model.db)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.library]
        policy.embedding = .init(provider: .off)
        try memory.configure(policy)
        var ids = [UUID]()
        for (index, name) in ["Print shop estimate", "Planning meeting", "준비 회의에서 공유한 인쇄 사양 및 승인 과정 요약", "Production checklist"].enumerated() {
            var note = Note(title: name, body: "The catalogue uses recycled paper.")
            note.updatedAt = Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 86_400))
            note.createdAt = note.updatedAt
            try model.db.save(note)
            ids.append(note.id)
        }
        model.reload()
        guard let fact = try memory.timeline().first(where: { $0.evidenceCount == 4 }) else {
            throw DaymarkError("No four-source claim found")
        }
        let original = try memory.sourceOrigins(fact)
        try expect(original.passages.map(\.source.id) == ids && original.summary.firsthand == 0, "Four records begin with no confirmed origin")
        let root = MemoryOriginSheet(fact: fact)
            .environmentObject(model).foregroundStyle(.ink).tint(.brand).background(.canvas)
        let host = NSHostingView(rootView: root)
        let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: NSSize(width: 538, height: 464)),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.contentView = host
        panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }

        func snapshot(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(350))
            host.layoutSubtreeIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw DaymarkError("Unable to capture sources") }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
            print("Snapshot \(name)")
            fflush(stdout)
        }
        try await snapshot("overview")
        try await click(panel, x: 101, y: 196)
        try await snapshot("detail")
        try await click(panel, x: 85, y: 257)
        try await snapshot("firsthand")
        try await key(panel, "]", code: 30, flags: [.command])
        try await snapshot("second")
        try await click(panel, x: 191, y: 257)
        try await snapshot("choose")
        try await click(panel, x: 39, y: 176)
        try await snapshot("picked")
        try await key(panel, "\r", code: 36, flags: [])
        try await snapshot("copied")
        try await click(panel, x: 82, y: 24)
        try await snapshot("ready")
        let before = try memory.sourceOrigins(memory.fact(fact.id))
        try expect(before.choices.isEmpty, "Origin changes stay local to the draft until saved")
        try await key(panel, "\r", code: 36, flags: [])
        try await Task.sleep(for: .milliseconds(420))
        let other = MemoryService(database: try Database(url: model.db.url))
        let saved = try other.sourceOrigins(other.fact(fact.id))
        try expect(saved.choices[original.passages[0].id] == .firsthand, "A firsthand label survives reopening")
        try expect(saved.choices[original.passages[1].id] == .copied([original.passages[0].id]), "The checked source becomes the parent of the second passage")
        try expect(saved.summary.firsthand == 1 && saved.summary.unresolved == 2, "A copy adds no independent witness")
        try expect(saved.fact.trust == fact.trust && saved.fact.evidenceCount == 4, "Every citation and the original review state survive")
        try expect(try model.db.all(AgentRun.self).isEmpty, "Tracing source records needs no model")
    }
}
#endif
