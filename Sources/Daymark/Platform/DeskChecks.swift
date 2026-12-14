#if DEBUG
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func deskChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected an invisible desk fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("desk.sqlite"))
        let local = Workspace(database: db)
        let project = Project(name: "Research project")
        try db.save(project)
        try DeskFixture.install(local)
        guard let desk = local.recentDesks.first, desk.resources.count == 2, desk.start?.id == project.id,
              let layout = local.deskLayout(desk) else { throw DaymarkError("Missing example desk.") }
        let read = try Database(url: db.url)
        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let content = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = content
            panel.setFrameOrigin(NSPoint(x: -13500, y: -13500))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(510))
            return panel
        }
        for width: CGFloat in [234, 300, 530, 950] {
            let panel = try await host(DeskWidget().frame(width: width, height: 200))
            defer { panel.orderOut(nil) }
            local.go(.dashboard)
            try await click(panel, x: 82, y: 172)
            try expect(local.location == Location(page: .desks, id: desk.id), "Desk widget opens a review at \(width) points")
        }

        let reviews = desk.resources.map { $0.review() }
        var handedOff: [URL] = []
        let session = DeskSession(local, desk: desk) { url in handedOff.append(url) }
        local.prefs.disabled.insert(.projects)
        try expect(local.deskTitle(WorkReference(.project, project.id)) == nil, "A disabled project is hidden in Desks")
        var rejected = false
        do {
            _ = try await session.start(resources: reviews, selected: [reviews[0].id], apply: false, useTarget: true, goHome: false)
        } catch { rejected = true }
        try expect(rejected && handedOff.isEmpty && local.recentDesks.first == desk, "A disabled destination blocks external openings")
        local.prefs.disabled.remove(.projects)

        let panel = try await host(DeskReviewSheet(session))
        defer { panel.orderOut(nil) }
        try await key(panel, "\r", code: 36, flags: [])
        try await key(panel, "\r", code: 36, flags: [.command])
        try expect(try read.get(WorkDesk.self, id: desk.id) == desk && handedOff.isEmpty,
                   "Neither Return shortcut can launch a desk")
        try await click(panel, x: 39, y: 305)
        try await click(panel, x: 475, y: 32)
        try await Task.sleep(for: .milliseconds(340))
        try expect(handedOff.count == 1 && handedOff.first == reviews[0].url, "Desk review sends only the checked item to the test opener")
        try expect(local.page == .projects && local.selection == project.id, "A desk opens its project")
        try expect(local.prefs.visibleBoard == layout.applying(to: Preferences()).visibleBoard, "A desk applies the named layout")
        panel.orderOut(nil)
        guard let current = try read.get(WorkDesk.self, id: desk.id) else { throw DaymarkError("Missing desk.") }
        try expect(current.lastOpened != desk.lastOpened, "Opening a desk updates its recent position on disk")
        let failing = DeskSession(local, desk: current) { url in
            if url == reviews[1].url { throw DaymarkError("No application for this item.") }
        }
        let result = try await failing.start(resources: reviews, selected: Set(reviews.map(\.id)), apply: false, useTarget: false, goHome: false)
        try expect(result.skipped == [reviews[1].id] && result.opened == [reviews[0].id], "Partial launch reports each skipped item separately")
        local.go(.dashboard)
        local.prefs.disabled.insert(.desks)
        local.go(.desks, id: desk.id)
        try expect(local.page == .dashboard && local.recentDesks.count == 4, "Disabling Desks hides it and keeps local definitions")
    }
}
#endif
