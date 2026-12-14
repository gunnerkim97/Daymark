#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func memoryImpactChecks(in output: URL) async throws {
        guard model.isPreview, window is SnapshotWindow, NSApp.activationPolicy() == .accessory else {
            throw DaymarkError("Use an invisible preview workspace.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Impact.sqlite"))
        let service = MemoryService(database: db)
        var settings = MemoryPolicy()
        settings.enabled = true
        settings.providers = [.statements, .projects]
        settings.embedding = .init(provider: .off)
        try service.configure(settings)
        let narrow = ProcessInfo.processInfo.environment["DAYMARK_LONG"] == "1"
        let project = Project(name: narrow ? "나무 활자 전시 준비" : "Print exhibition")
        try db.save(project)
        let subject = narrow ? "작업실" : "Studio"
        let first = try MemoryEntry(subject: subject, predicate: "uses storage",
                                    object: narrow ? "한지 원단" : "Hemp stock",
                                    category: .decision, projectID: project.id)
        try service.add(first)
        let initial = try await service.retrieve(.init(subject, project: project.id, session: true))
        guard let fact = initial.facts.first(where: { $0.subject.name == subject }) else {
            throw DaymarkError("The briefing is missing the workshop decision.")
        }
        try service.correct(fact, object: narrow ? "면지 원단" : "Cotton paper",
                            details: narrow ? "도서관에서 확인했습니다." : "Confirmed by the library.")
        _ = try await service.retrieve(.init(subject, project: project.id, session: true))
        let local = Workspace(database: db), desk = MemoryDesk()
        let size = NSSize(width: 536, height: 485)
        let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                                   backing: .buffered, defer: false)
        panel.alphaValue = 0
        panel.isReleasedWhenClosed = false
        panel.workspace = local
        panel.setFrameOrigin(NSPoint(x: -14800, y: -14800))
        defer { panel.orderOut(nil) }
        func present<V: View>(_ view: V) async throws {
            let content = view.environmentObject(local).environmentObject(desk).environmentObject(local.memoryShelf)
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
        desk.project = project.id
        try await present(MemorySheet(panel: .impact(nil)))
        try await capture("sessions")
        try expect(try service.affectedSessions(project: project.id).pending == 1, "Only one session needs review")
        try await present(MemorySheet(panel: .impact(fact.id)))
        try await capture("selected")
        try await tap(240, 255)
        try await capture("detail")
        try await tap(454, 459)
        try await capture("reviewed")
        try expect(try service.affectedSessions(project: project.id).pending == 0, "Marking this change reviewed clears the pending session")
        try await present(MemorySheet(panel: .impact(nil)).id(UUID()))
        try await capture("after")
        try await tap(200, 265)
        try await capture("read")
        try await tap(456, 459)
        try await capture("reopened")
        try expect(try service.affectedSessions(project: project.id).pending == 1, "Reopening the review brings the changed session back")
        try expect(try service.receipts().count == 2, "Looking up a claim creates no receipt")
    }
}
#endif
