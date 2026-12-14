#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func memoryIntervalChecks(in output: URL) async throws {
        guard model.isPreview, window is SnapshotWindow, NSApp.activationPolicy() == .accessory else {
            throw DaymarkError("Use an invisible preview workspace.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Dates.sqlite"))
        let service = MemoryService(database: db)
        var settings = MemoryPolicy()
        settings.enabled = true
        settings.providers = [.statements, .projects]
        settings.embedding = .init(provider: .off)
        try service.configure(settings)
        let narrow = ProcessInfo.processInfo.environment["DAYMARK_LONG"] == "1"
        let project = Project(name: narrow ? "나무 활자 전시 준비" : "Print exhibition")
        try db.save(project)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        guard let date = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8)) else {
            throw DaymarkError("No local day.")
        }
        func day(_ n: Int) -> Date {
            calendar.date(byAdding: .day, value: n, to: date) ?? date
        }
        let subject = narrow ? "나무 활자 전시" : "Exhibition"
        let names = narrow ? ["디자인팀", "운영팀", "인쇄공방"] : ["Design", "Production", "Studio"]
        for (index, window) in [(-15, -4), (-8, 0), (4, 16)].enumerated() {
            let entry = try MemoryEntry(subject: subject, predicate: "has owner", object: names[index],
                                        category: .decision, projectID: project.id, starts: day(window.0),
                                        ends: day(window.1))
            try service.add(entry)
        }
        guard let anchor = try service.timeline(project: project.id).first(where: { $0.subject.name == subject }) else {
            throw DaymarkError("Missing anchor.")
        }
        let result = try service.compareDates(fact: anchor.id, project: project.id, from: day(-15), until: day(16))
        try expect(result.spans.map(\.coverage) == [.covered, .conflict, .covered, .gap, .covered],
                   "A single owner, overlap and uncovered dates occupy separate periods")
        try expect(result.gapSeconds == day(4).timeIntervalSince(day(0)),
                   "The chart uses elapsed hours across a change of clocks")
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
        try await present(MemorySheet(panel: .intervals(anchor.id, date)))
        try await capture("conflict")
        try await tap(358, 459)
        try await capture("gap")
        try await tap(448, 459)
        try await capture("return")
        try await tap(442, 207)
        try await capture("marker")
        var chosen = 0
        let chart = MemoryIntervalChart(value: result, offset: Binding(get: { chosen }, set: { chosen = $0 }))
        try await present(chart.padding(20))
        try await capture("chart")
        try await tap(165, 226)
        try expect(chosen == 1, "A marked disagreement selects the exact conflicting interval")
        try await tap(286, 226)
        try expect(chosen == 3, "Clicking the gap reaches the period without a claim")
        try await tap(410, 226)
        try expect(chosen == 4, "The final period opens the last owner")
        try expect(try service.receipts().isEmpty, "Reading the chart creates no session history")
    }
}
#endif
