#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func memoryExampleChecks(in output: URL) async throws {
        guard model.isPreview, window is SnapshotWindow, NSApp.activationPolicy() == .accessory else {
            throw DaymarkError("Use an invisible preview workspace.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Examples.sqlite"))
        let service = MemoryService(database: db)
        var settings = MemoryPolicy()
        settings.enabled = true
        settings.providers = [.statements, .projects]
        settings.embedding = .init(provider: .appleEnglish)
        try service.configure(settings)
        let narrow = ProcessInfo.processInfo.environment["DAYMARK_LONG"] == "1"
        let project = Project(name: narrow ? "나무 활자 전시 준비" : "Print exhibition")
        try db.save(project)
        let items = [
            "Repair the wooden picture frame before the painting goes on display.",
            "Put up signs for the school visit to the museum exhibition.",
            "Use gold leaf to restore the damaged frame of the portrait.",
            "Ask the guide to meet the students at the exhibition.",
            "Display the portrait inside a newly painted frame.",
            "Arrange a group tour of the museum with the school teacher.",
            "Repair the wood supports around the canvas.",
            "The school children are meeting at the main entrance.",
            "Write the name of the painter on a card below the portrait.",
            "Prepare tickets for visitors without reservations.",
            "Call the carpenter for a new display case.",
            "The visiting group will need a bus back to school."
        ]
        for (i, item) in items.enumerated() {
            try db.save(MemoryEntry(subject: "Item \(i)", predicate: "needs", object: "Review \(i)",
                                    category: .semantic, details: item, projectID: project.id,
                                    method: i == 6 ? .worker : .person))
        }
        _ = try await service.embedLocally(batches: 18)
        let rows = try service.timeline(project: project.id, category: .semantic)
        guard let a = rows.first(where: { $0.subject.name == "Item 0" }),
              let b = rows.first(where: { $0.subject.name == "Item 1" }) else {
            throw DaymarkError("Two example claims required.")
        }
        let results = try service.matchExamples(toward: a.id, away: b.id, project: project.id)
        let ranked = results.ranked(.balanced)
        try expect(ranked.count >= 9 && !ranked.contains { $0.id == a.id || $0.id == b.id },
                   "Search by example excludes both example claims")
        try expect(ranked.allSatisfy { $0.separate && $0.toward > 0 },
                   "All suggestions come from other records with positive similarity to A")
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
        let pair = MemoryExamplePair(a, b, field: .passage, separate: true)
        var mode = MemoryExamples.Emphasis.nearest, anchor: String?, page = -1, ids = [String]()
        var view = MemoryExampleSheet(pair: pair)
        view.observed = { mode = $0; anchor = $1; page = $2; ids = $3 }
        try await present(view)
        try await capture("initial")
        try expect(mode == .balanced && ids == ranked.map(\.id), "Initial order matches the full stored-vector result")
        try await tap(292, 202)
        try await capture("distinct")
        try expect(mode == .distinct && ids == results.ranked(.distinct).map(\.id),
                   "Most distinct orders the exact matching claims by the difference")
        try await tap(68, 459)
        try await capture("swapped")
        try expect(anchor == b.id && page == 0, "Swap searches from B and resets paging")
        try await tap(497, 459)
        try await capture("next")
        try expect(page == 1, "Forward advances to the remaining matches")
        let policy = try MemoryPolicy.current(db)
        guard let source = a.evidence.first?.source else { throw DaymarkError("Missing source.") }
        try service.configure(policy.excluding(source))
        try await present(view)
        try await capture("withdrawn")
        try expect(anchor == nil && ids.isEmpty, "Revocation clears the two examples and all scored rows")
        try expect(try service.receipts().isEmpty, "Comparing examples creates no hidden receipt")
    }
}
#endif
