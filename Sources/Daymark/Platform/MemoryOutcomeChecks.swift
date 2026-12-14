#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func memoryOutcomeChecks(in output: URL) async throws {
        guard model.isPreview, window is SnapshotWindow, NSApp.activationPolicy() == .accessory else {
            throw DaymarkError("Use an invisible preview workspace.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Outcomes.sqlite"))
        let service = MemoryService(database: db)
        var settings = MemoryPolicy()
        settings.enabled = true
        settings.allowTools = true
        settings.allowProposals = true
        settings.providers = [.statements, .projects]
        settings.embedding = .init(provider: .off)
        try service.configure(settings)
        let narrow = ProcessInfo.processInfo.environment["DAYMARK_LONG"] == "1"
        let project = Project(name: narrow ? "나무 활자 전시 준비" : "Print exhibition")
        try db.save(project)
        let subject = narrow ? "작업실" : "Studio"
        let first = try MemoryEntry(subject: subject, predicate: "requires",
                                    object: narrow ? "한지 원단" : "Hemp stock",
                                    category: .decision, projectID: project.id)
        try service.add(first)
        let tools = MemoryService(database: db, access: .tools)
        let initial = try await tools.retrieve(.init(subject, project: project.id, session: true))
        let session = initial.receipt.id
        let answers: [MemoryClass: String] = [
            .negative: narrow ? "습도 때문에 잉크가 번졌습니다" : "Humidity caused ink to smear",
            .prospective: narrow ? "종이 샘플을 요청하세요" : "Request a paper sample"
        ]
        _ = try tools.finish(session: session, subject: subject, outcomes: answers, project: project.id,
                             startingPoints: [.negative: 1])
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
        try await present(MemorySheet(panel: .receipt(session)))
        try await capture("session")
        try expect(try service.outcomes(session: session)?.pending == 2, "Opening the session changes no worker outcomes")
        try await present(MemoryOutcomeSheet(session: session))
        try await capture("initial")
        try expect(try service.receipts().count == 1, "A group review creates no receipt")
        try await tap(147, 301)
        try await capture("selected")
        try expect(try service.outcomes(session: session)?.pending == 2, "Selecting Confirm stages the choice without saving")
        try await tap(45, 461)
        try await capture("reset")
        try expect(try service.outcomes(session: session)?.pending == 2, "Reset leaves both outcomes undecided")
        try await tap(147, 301)
        try await tap(450, 461)
        var current: MemoryOutcomeReview?
        for _ in 0..<80 {
            try await Task.sleep(for: .milliseconds(100))
            current = try service.outcomes(session: session)
            if current?.pending == 1 { break }
        }
        try await capture("saved")
        try expect(current?.pending == 1 && current?.items.first?.fact.trust == .confirmed,
                   "Saving confirms the exact suggestion and leaves the other pending")
        try await present(MemorySheet(panel: .receipt(session)))
        try await capture("reopen")
        let next = try await tools.retrieve(.init(subject, project: project.id, session: true))
        try expect(next.facts.contains { $0.category == .negative && $0.trust == .confirmed },
                   "The next real worker session includes the confirmed setback")
        try expect(!next.facts.contains { $0.category == .prospective } && !next.context.contains(answers[.prospective] ?? ""),
                   "The unreviewed plan stays out of the next session")
    }
}
#endif
