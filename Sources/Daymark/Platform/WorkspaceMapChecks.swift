#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func workspaceMapChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a preview workspace") }
        func mount<Content: View>(_ view: Content, _ size: NSSize) async throws -> SnapshotWindow {
            let host = NSHostingView(rootView: view.environmentObject(model).foregroundStyle(.ink).tint(.brand)
                .frame(width: size.width, height: size.height).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: size),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13400, y: -13400))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(420))
            return panel
        }
        let prefs = model.prefs
        defer {
            model.modal = nil
            model.go(.dashboard)
            model.prefs = prefs
        }
        model.prefs.disabled.removeAll()
        let stamp = model.mapCache.stamp(in: model)
        let graph = await model.mapCache.graph(for: stamp, in: model)
        guard let root = graph.suggestedRoot, let first = graph.neighbors(of: root.id).first else {
            throw DaymarkError("Expected graph neighbors")
        }
        let card = try await mount(WorkspaceMapWidget(), NSSize(width: 264, height: 200))
        defer { card.orderOut(nil) }
        try await click(card, x: 63, y: 183)
        try expect(model.page == .workspaceMap && model.location.section == .mapItem(root.id),
                   "Map widget opens its actual root")
        try await click(card, x: 85, y: 140)
        try expect(model.location.section == .mapItem(first.id), "Map widget branch opens that item")
        card.orderOut(nil)

        var center = WorkItem(title: "종이 샘플")
        let project = Project(name: "Local printer")
        center.projectID = project.id
        var note = Note(title: "Proof v2")
        note.taskID = center.id
        let centerRef = WorkReference(.task, center.id)
        let noteRef = WorkReference(.note, note.id)
        let projectRef = WorkReference(.project, project.id)
        let example = WorkspaceGraph(.init(tasks: [center], projects: [project], notes: [note]))
        let items = example.neighbors(of: centerRef)
        guard let vertex = example.vertices[centerRef], let end = example.vertices[noteRef] else {
            throw DaymarkError("Expected diagram source")
        }
        var picked: WorkReference?
        var listRequested = false
        let body = WorkspaceMapDiagram(root: vertex, links: items, total: items.count,
                                       select: { picked = $0 }, list: { listRequested = true })
        let panel = try await mount(body, NSSize(width: 746, height: 350))
        defer { panel.orderOut(nil) }
        try await click(panel, x: 80, y: 175)
        try expect(picked == items.first?.id, "Left map branch at layout threshold")
        try await click(panel, x: 640, y: 175)
        try expect(picked == items.last?.id, "Right map branch at layout threshold")
        try await click(panel, x: 445, y: 202)
        try expect(listRequested, "The map link count opens the list")
        panel.orderOut(nil)

        let compact = try await mount(body, NSSize(width: 492, height: 330))
        defer { compact.orderOut(nil) }
        picked = nil
        try await click(compact, x: 133, y: 84)
        try expect(picked == items.first?.id, "Narrow map centers the clicked neighbor")
        compact.orderOut(nil)
        picked = nil
        let route = WorkspaceMapRoute(graph: example, start: end, end: vertex,
                                      select: { picked = $0 }, close: {})
        let routePanel = try await mount(route, NSSize(width: 700, height: 330))
        defer { routePanel.orderOut(nil) }
        try await click(routePanel, x: 600, y: 253)
        try expect(picked == end.id, "Route exploration selects the requested endpoint")
        routePanel.orderOut(nil)
        try expect(example.route(from: noteRef, to: projectRef)?.count == 2,
                   "Join a project through the cited work item")

        model.prefs.disabled.insert(.tasks)
        let restricted = model.mapCache.stamp(in: model)
        let filtered = await model.mapCache.graph(for: restricted, in: model)
        try expect(!filtered.vertices.keys.contains(where: { $0.kind == .task }) &&
                   !filtered.vertices.keys.contains(where: { filtered.neighbors(of: $0).contains { $0.id.kind == .task } }),
                   "Disabled tasks disappear from every graph branch")
    }
}
#endif
