#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func agentMenuChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("menu.sqlite"))
        let other = try Database(url: db.url)
        let local = Workspace(database: db)
        try expect(local.prefs.showAgentMenuBar != true && local.menuAgents.active == 0, "The menu bar indicator starts off")
        let task = WorkItem(title: "Review this draft")
        var working = AgentRun(title: "Verify the interview", agent: "Gemini CLI", provider: .geminiCLI)
        working.status = .running
        working.taskID = task.id
        working.summary = "Comparing two versions."
        var waiting = AgentRun(title: "Check print settings", agent: "Studio", provider: .external)
        waiting.taskID = task.id
        waiting.status = .blocked
        waiting.summary = "Please confirm the print size."
        try other.storeTask(task)
        try other.save(working)
        try other.save(waiting)
        for index in 0..<12 {
            var done = AgentRun(title: "Earlier attempt \(index)", agent: "Studio", provider: .external)
            done.status = .completed
            done.updatedAt = local.now.addingTimeInterval(-Double(index * 60))
            try other.save(done)
        }
        local.reload()
        let report = local.menuAgents
        try expect(report.active == 2 && report.menuCount == 1 && report.menuSymbol == "hand.raised" &&
                   report.waiting.first?.id == waiting.id, "The hand counts only requests for input")
        try expect(report.recent.count == 8 && report.recent.first?.source.title == "Earlier attempt 0",
                   "Recent workers are ordered by update and bounded")
        var selected: TodayAction?
        let content = NSHostingView(rootView: TodayPopover(agentsFirst: true) { selected = $0 }.environmentObject(local))
        let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        defer { panel.orderOut(nil) }
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.workspace = local
        panel.contentView = content
        panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
        panel.orderBack(nil)
        try await Task.sleep(for: .milliseconds(540))
        content.layoutSubtreeIfNeeded()
        try await click(panel, x: 182, y: panel.frame.height - 37)
        guard case .search = selected else { throw DaymarkError("Expected search from the Agents menu.") }
        print("Passed The Agents menu opens workspace search")
        selected = nil
        // The weekday can wrap above the list. Measure this fixed two-worker
        // fixture from the footer so the header height cannot shift the clicks.
        try await click(panel, x: 115, y: 364)
        guard case .run(let id) = selected else { throw DaymarkError("Expected a worker menu card.") }
        try expect(id == waiting.id, "The first worker opens the waiting run")
        local.openMenuAgent(id)
        try expect(local.page == .agents && local.location.id == waiting.id, "The menu action keeps the exact run")
        selected = nil
        try await click(panel, x: 91, y: 288)
        guard case .status(let goal) = selected else { throw DaymarkError("Expected a worker task link.") }
        try expect(goal == task.id, "The menu task link filters Status to this task")
        waiting.status = .completed
        try other.save(waiting)
        local.reload()
        try expect(local.menuAgents.waiting.isEmpty && local.menuAgents.menuCount == 1 &&
                   local.menuAgents.menuSymbol == "waveform", "An external completion clears the waiting indicator")
        local.prefs.disabled.insert(.agents)
        try expect(local.menuAgents.active == 0 && local.menuAgents.recent.isEmpty, "Disabling Agents hides activity from the menu")
        try expect(try other.all(AgentRun.self).count == 14, "Inspecting agent activity never starts a new run")
    }
}
#endif
