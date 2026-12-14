#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func memoryPriorityChecks(in output: URL) async throws {
        guard model.isPreview, window is SnapshotWindow, NSApp.activationPolicy() == .accessory else {
            throw DaymarkError("Use an invisible preview workspace.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Priority.sqlite"))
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
        let paper = narrow ? ["한지 원단", "면지 원단", "백지 원단"] : ["Hemp stock", "Flax stock", "Rice stock"]
        for kind in paper {
            try service.add(.init(subject: subject, predicate: "uses", object: kind, category: .decision,
                                  details: narrow ? "인쇄실에서 승인된 종이입니다." : "Approved by the print workshop.",
                                  projectID: project.id))
        }
        let result = try await service.tryPriorities(project: project.id)
        let materials = result.rows.filter { $0.fact.subject.name == subject }
        try expect(Set(materials.map { $0.fact.object.name }) == Set(paper) && materials.allSatisfy(\.eligible),
                   "The handoff includes three eligible materials alongside the project status")
        let local = Workspace(database: db), desk = MemoryDesk()
        let size = NSSize(width: narrow ? 554 : 900, height: narrow ? 1210 : 1200)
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
        desk.editPriorities(in: project.id)
        let target = MemoryDesk.PriorityTarget(project: project.id, receipt: nil)
        try await present(MemoryPriorityPage(target: target))
        try await capture("standard")
        try expect(try service.receipts().isEmpty, "A priorities preview creates no receipt")
        guard let status = result.rows.first(where: { $0.fact.subject.name == project.name })?.fact.evidence.first else {
            throw DaymarkError("The handoff is missing its project status.")
        }
        try expect(status.quote == "false" && status.previewText == "Listed as active in Projects",
                   "The status preview labels the Boolean without changing its evidence")
        let choice = result.rows[2]
        try await tap(237, narrow ? 904 : 873)
        try await capture("proposed")
        try expect(try service.priorityProjects().isEmpty, "Changing an order stays local to the preview")
        try await tap(narrow ? 355 : 702, narrow ? 236 : 221)
        try await capture("undone")
        try await tap(237, narrow ? 904 : 873)
        try await Task.sleep(for: .milliseconds(320))
        try await tap(narrow ? 471 : 818, narrow ? 236 : 221)
        for _ in 0..<200 {
            if try !service.priorityProjects().isEmpty { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        try await settled()
        try await capture("saved")
        let restored = try await service.tryPriorities(project: project.id)
        try expect(restored.choices == [choice.id: .prefer] && restored.moved > 0,
                   "Save applies only the preferred third claim and changes its position")
        try expect(try service.receipts().isEmpty, "Saving priorities creates no agent receipt")
        let other = try Database(url: db.url)
        guard let source = choice.fact.evidence.first?.source else { throw DaymarkError("Missing third source.") }
        try other.delete(MemoryEntry.self, id: source.id)
        local.reload()
        try await settled()
        try await capture("stale")
        let now = try await service.tryPriorities(project: project.id)
        try expect(now.choices.isEmpty && now.stale == 1 && !now.rows.contains { $0.id == choice.id },
                   "Deleting the source withdraws the preferred claim from the shortlist")
    }
}
#endif
