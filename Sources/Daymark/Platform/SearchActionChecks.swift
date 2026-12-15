#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func searchActionChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden preview.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("actions.sqlite"))
        let writer = try Database(url: db.url)
        let local = Workspace(database: db)
        local.tick()
        let name = "Riverside sample"
        var task = WorkItem(title: name)
        task.day = Planner().addingDays(2, to: local.now)
        task.minute = 630
        var project = Project(name: name)
        project.milestones = [RoadmapMilestone(title: name, day: local.now, taskID: task.id)]
        task.projectID = project.id
        var note = Note(title: name)
        note.taskID = task.id
        let question = ResearchQuestion(title: name, taskID: task.id)
        let routine = Routine(title: name, action: .dayPlan, schedule: .daily(minute: 550))
        var agent = AgentRun(title: name, agent: "Writer", provider: .omlx)
        agent.taskID = task.id
        let view = TaskViewRule(name: name)
        try db.save(project)
        try db.storeTask(task)
        try db.save(note)
        try db.save(question)
        try db.save(routine)
        try db.save(agent)
        try db.save(view)
        local.reload()
        let data = WorkspaceSearch(tasks: [task], notes: [note], projects: [project], questions: [question],
                                   routines: [routine], runs: [agent], views: [view])
        let hits = data.matches(name)
        try expect(Set(hits.map(\.kind)) == Set(WorkspaceSearch.Kind.allCases), "Search actions have all eight result types")
        for hit in hits {
            let list = SearchActions(hit, in: local)?.actions ?? []
            try expect(list.first?.id == "o" && Set(list.map(\.key)).count == list.count &&
                       list.count <= 12 && list.contains { $0.id == "c" }, "Distinct valid actions for \(hit.kind.name)")
        }
        guard let match = hits.first(where: { $0.kind == .task }) else { throw DaymarkError("No task match") }
        let prior = local.prefs
        var prefs = prior
        prefs.disabled.formUnion([.planner, .focus, .agents, .workspaceMap, .library])
        local.prefs = prefs
        let hidden = Set(SearchActions(match, in: local)?.actions.map(\.id) ?? [])
        try expect(hidden == ["o","h","g","p","c"], "Disabled modules remove their search actions")
        local.prefs = prior
        func present() async throws -> SnapshotWindow {
            local.go(.dashboard)
            local.modal = .search
            let view = CommandPalette(initial: name, scope: .task)
                .environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas)
            let host = NSHostingView(rootView: view)
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13300, y: -13300))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(580))
            return panel
        }

        let panel = try await present()
        defer { panel.orderOut(nil) }
        try await key(panel, "j", code: 38, flags: .command)
        try await key(panel, "f", code: 3, flags: [])
        try expect(local.page == .focus && local.selection == task.id, "Command-J then F opens Focus for the search result")
        try expect(local.currentSession == nil, "Search never starts the clock")
        let target = try await present()
        defer { target.orderOut(nil) }
        // The Connections row only appears while Memory is enabled.
        let firstRow = local.enabled(.memory) ? 128.0 : 89.0
        try await click(target, x: target.frame.width - 35, y: target.frame.height - firstRow)
        try await key(target, "\u{1b}", code: 53, flags: [])
        try expect(local.modal?.id == "search", "Esc returns from actions to the original search")
        try await key(target, "j", code: 38, flags: .command)
        try await key(target, "p", code: 35, flags: [])
        let pin = BoardItem(taskID: task.id)
        try expect(local.prefs.shown(pin), "Pin uses the restored result")
        local.undoNotice()
        try expect(!local.prefs.shown(pin), "Search pin can be undone")
        let previousRuns = try writer.all(AgentRun.self)
        let request = try await present()
        defer { request.orderOut(nil) }
        try await key(request, "j", code: 38, flags: .command)
        try await key(request, "a", code: 0, flags: [])
        let runs = try writer.all(AgentRun.self)
        try expect(local.page == .agents && local.selection == task.id, "Ask routes the specific task into the composer")
        try expect(runs == previousRuns && runs.count == 1, "Ask opens a draft without starting or modifying any run")
        let stale = try await present()
        defer { stale.orderOut(nil) }
        try await key(stale, "j", code: 38, flags: .command)
        try writer.delete(WorkItem.self, id: task.id)
        try await key(stale, "p", code: 35, flags: [])
        try expect(local.page == .dashboard && !local.prefs.shown(pin) && SearchActions(match, in: local) == nil,
                   "Deleted result cannot be pinned by a stale action")
    }
}
#endif
