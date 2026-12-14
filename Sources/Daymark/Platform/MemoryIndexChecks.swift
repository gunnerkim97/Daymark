#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

private final class CapturedPhase: @unchecked Sendable {
    private let lock = NSLock()
    private var records: MemoryIndexProgress?
    func receive(_ value: MemoryIndexProgress) {
        guard value.phase == .records else { return }
        lock.withLock { records = value }
    }
    var status: MemoryIndexProgress? { lock.withLock { records } }
}

extension InteractionChecks {
    func memoryIndexChecks(in output: URL) async throws {
        guard model.isPreview, window is SnapshotWindow, NSApp.activationPolicy() == .accessory else {
            throw DaymarkError("Use an invisible preview workspace.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Index.sqlite"))
        let service = MemoryService(database: db)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.statements]
        policy.embedding = .init(provider: .appleEnglish)
        try service.configure(policy)
        let items = try (1...24).map { i in
            try MemoryEntry(subject: "Workshop number \(i)", predicate: "requires", object: "Paper \(i)",
                            category: .decision, details: "We need samples of paper for the exhibition.")
        }
        for item in items { try db.save(item) }
        let sink = CapturedPhase()
        let initial = try service.synchronize { sink.receive($0) }
        guard let stage = sink.status, let removed = items.first else {
            throw DaymarkError("The synthetic workspace has no projection.")
        }
        try expect(stage.processed == items.count && stage.total == items.count &&
                   initial.pendingEmbeddings == items.count, "The real source meter counts all fixture records")
        let local = Workspace(database: db)
        let shelf = local.memoryShelf
        shelf.pauseEmbeddings()
        func settled() async throws -> MemoryStats {
            for iteration in 0..<1200 {
                if iteration > 0 && iteration.isMultiple(of: 100) {
                    print("Index wait", iteration, "working", shelf.updating, "paused", shelf.embeddingsPaused, "remaining", shelf.progress ?? -1, "phase", shelf.indexing?.phase.rawValue ?? "none", "revision", shelf.revision)
                    fflush(stdout)
                }
                if !shelf.updating {
                    if let error = shelf.message { throw DaymarkError(error) }
                    if let stats = shelf.overview?.stats { return stats }
                }
                try await Task.sleep(for: .milliseconds(100))
            }
            throw DaymarkError("Automatic semantic processing is still running.")
        }
        let paused = try await settled()
        try expect(shelf.embeddingsPaused && paused.pendingVectors == items.count && paused.vectors == 0,
                   "Pausing before the first batch spends no vectors")
        let second = try Database(url: db.url)
        try second.delete(MemoryEntry.self, id: removed.id)
        local.reload()
        let refreshed = try await settled()
        try expect(refreshed.pendingVectors == items.count - 1 && refreshed.vectors == 0 && shelf.embeddingsPaused,
                   "A deleted source leaves the index while automatic embeddings remain paused")
        let visible = try await service.retrieve(.init("Workshop number 2"))
        try expect(!visible.facts.isEmpty && visible.receipt.model == nil &&
                   !visible.facts.contains { $0.evidence.contains { $0.source.id == removed.id } },
                   "Text search still works and cannot retrieve the retired source")
        local.refreshMemory(scheduled: true)
        _ = try await settled()
        try expect(shelf.embeddingsPaused && shelf.progress == nil, "A scheduled check respects pause")
        let narrow = ProcessInfo.processInfo.environment["DAYMARK_LONG"] == "1"
        let size = NSSize(width: narrow ? 495 : 775, height: 392)
        let content = VStack(alignment: .leading, spacing: 18) {
            MemoryIndexActivity(shelf: shelf)
            MemorySourceProgress(status: stage).panel()
            Spacer(minLength: 0)
        }.padding(16).environmentObject(local)
            .foregroundStyle(.ink).tint(.brand)
            .frame(width: size.width, height: size.height).background(.canvas)
        let host = NSHostingView(rootView: content)
        let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: size),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        panel.alphaValue = 0
        panel.isReleasedWhenClosed = false
        panel.workspace = local
        panel.setFrameOrigin(NSPoint(x: -14800, y: -14800))
        panel.contentView = host
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(880))
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            throw DaymarkError("Missing offscreen preview frame.")
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("paused.png"))
        let tapped = ContinuousClock.now
        try await click(panel, x: size.width - 77, y: size.height - (narrow ? 117 : 109))
        try await Task.sleep(for: .milliseconds(180))
        try expect(!shelf.embeddingsPaused, "The Resume button reactivates background work")
        let done = try await settled()
        try expect(!shelf.embeddingsPaused && done.pendingVectors == 0 && done.vectors > 0,
                   "Resuming completes remaining relationships with local Apple vectors")
        print("Resumed in", tapped.duration(to: .now))
        let reference = try await service.retrieve(.init("Paper for the exhibition"))
        try expect(reference.receipt.model != nil, "The next search uses the indexed vectors")
        shelf.pauseEmbeddings()
        var settings = try MemoryPolicy.current(db)
        settings.enabled = false
        try service.configure(settings)
        local.reload()
        try expect(!shelf.embeddingsPaused && shelf.overview == nil && shelf.progress == nil && shelf.indexing == nil,
                   "Turning Memory off clears all progress and stops updates")
        try await Task.sleep(for: .milliseconds(320))
        try expect(shelf.overview == nil && !shelf.updating, "A previous worker cannot restore a withdrawn overview")
    }
}
#endif
