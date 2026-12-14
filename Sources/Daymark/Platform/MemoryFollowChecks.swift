#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func memoryFollowChecks(in output: URL) async throws {
        guard model.isPreview, window is SnapshotWindow, NSApp.activationPolicy() == .accessory else {
            throw DaymarkError("Use an invisible preview workspace.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Follow.sqlite"))
        let service = MemoryService(database: db)
        var settings = MemoryPolicy()
        settings.enabled = true
        settings.providers = [.statements]
        settings.embedding = .init(provider: .off)
        try service.configure(settings)
        let narrow = ProcessInfo.processInfo.environment["DAYMARK_LONG"] == "1"
        let topic = narrow ? "전시 계획" : "Spring exhibition"
        let question = narrow ? "전시 계획에 포함된 작품 보관 장소와 변경된 결정 사항을 다시 확인하기" : topic
        let original = try MemoryEntry(subject: topic, predicate: "uses storage", object: "Gallery B",
                                       category: .decision, details: "Use the cabinet away from the door.")
        try service.add(original)
        let local = Workspace(database: db), desk = MemoryDesk()
        let size = NSSize(width: narrow ? 554 : 900, height: narrow ? 710 : 880)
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
        try await present(MemoryFollowingPage())
        try await capture("empty")
        try await tap(size.width - 78, 28)
        try await capture("form")
        try await tap(108, 91)
        guard let field = panel.firstResponder as? NSTextView else {
            throw DaymarkError("Expected an editable question field.")
        }
        field.insertText(question, replacementRange: NSRange(location: 0, length: field.string.utf16.count))
        try await Task.sleep(for: .milliseconds(970))
        try expect(field.string == question, "The preview request matches the edited text")
        try await key(panel, "\r", code: 36, flags: .command)
        try await Task.sleep(for: .milliseconds(820))
        try await capture("preview")
        try expect(try service.savedFollows().isEmpty && service.receipts().isEmpty,
                   "Command Return previews without saving or sending a briefing")
        try await tap(size.width - 85, 27)
        try await capture("saved")
        guard let follow = try service.following().first else { throw DaymarkError("Missing saved question.") }
        try expect(follow.question == question, "Saving retains the question exactly once")
        try service.add(MemoryEntry(subject: topic, predicate: "uses storage", object: "Reserve collection",
                                    category: .decision, details: "A later proposal puts the originals upstairs."))
        local.reload()
        try await settled()
        try await tap(63, 96)
        try await capture("all")
        try await tap(122, 131)
        try await capture("review")
        let latest = try await service.checkFollow(follow)
        try expect(latest.conflicts == 2, "A second statement requires reviewing both sides")
        try expect(try service.following() == [follow], "Checking changes never advances the baseline")
        try await tap(size.width - 80, 26)
        try await capture("accepted")
        guard let updated = try service.following().first else { throw DaymarkError("Missing updated question.") }
        let again = try await service.checkFollow(updated)
        try expect(updated.id == follow.id && updated.version != follow.version && again.changed == 0,
                   "Use this comparison advances the saved question and clears the change count")
        try await settled()
        try await tap(115, 150)
        try await capture("unchanged")
        try await tap(154, narrow ? 371 : 359)
        if case .fact(let id) = desk.panel {
            try expect(again.rows.contains { $0.fact.id == id }, "A current claim opens its evidence inspector")
        } else {
            throw DaymarkError("Expected a current evidence inspector.")
        }
        desk.panel = nil
        local.reload()
        try await capture("stale")
        try await tap(size.width - 80, 26)
        try expect(try service.savedFollows() == [updated], "A reload prevents stale acceptance")
        settings = try MemoryPolicy.current(db)
        settings.enabled = false
        try service.configure(settings)
        local.reload()
        try await present(MemoryFollowCleanup())
        try await capture("cleanup")
        try await tap(117, 27)
        try await capture("manage")
        try service.stopFollowing(updated)
        try expect(try service.savedFollows().isEmpty && db.get(MemoryEntry.self, id: original.id) != nil,
                   "Disabled Memory still allows deletion and keeps the original entry")
    }
}
#endif
