#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func fieldGuideChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden fixture.") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try Database(url: dir.appendingPathComponent("guide.sqlite"))
        let local = Workspace(database: db)
        func panel(_ topic: FieldGuideTopic) async throws -> SnapshotWindow {
            local.go(.dashboard)
            local.modal = .guide
            let host = NSHostingView(rootView: FieldGuide(initial: topic).environmentObject(local))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(380))
            return panel
        }
        func open(_ view: SnapshotWindow) async throws {
            try await click(view, x: 517, y: 29)
            view.orderOut(nil)
        }
        try expect(FieldGuideTopic.sections.flatMap(\.topics) == FieldGuideTopic.allCases,
                   "The guide sidebar lists every topic exactly once in navigation order")
        for (term, topic) in [("task board", FieldGuideTopic.board), ("agenda", .meetings), ("playbook", .playbooks),
                              ("compare answers", .compare), ("reading list", .reading), ("mini focus", .focus),
                              ("daily briefing", .briefing), ("forecast", .forecast), ("streak", .habits), ("REVIEW", .review),
                              ("map", .map), ("workspace map", .map)] {
            try expect(FieldGuideTopic.matches(term).first == topic, "The guide finds \(term)")
        }
        let first = try await panel(.capture)
        defer { first.orderOut(nil) }
        try await click(first, x: 127, y: 27)
        try await click(first, x: 425, y: 368)
        try await open(first)
        try expect(local.page == .tasks && local.location.section == .progressBoard, "Next guide opens the task board")

        let meeting = try await panel(.meetings)
        defer { meeting.orderOut(nil) }
        try await click(meeting, x: 390, y: 332)
        try await open(meeting)
        try expect(local.modal?.id.hasPrefix("meeting-") == true, "Meeting practice opens a blank meeting draft")

        let compare = try await panel(.compare)
        defer { compare.orderOut(nil) }
        try await open(compare)
        try expect(local.page == .agents && local.location.section == .workerStatus, "Comparison goes to agent status")

        let playbooks = try await panel(.playbooks)
        defer { playbooks.orderOut(nil) }
        try await click(playbooks, x: 475, y: 360)
        try await open(playbooks)
        try expect(local.modal?.id == "playbooks", "A practice prompt leads to Playbooks")

        let reading = try await panel(.reading)
        defer { reading.orderOut(nil) }
        try await click(reading, x: 231, y: 303)
        try await click(reading, x: 354, y: 303)
        try await open(reading)
        try expect(local.page == .routines && local.location.section == .readingQueue, "Reading practice opens the local list")
        let examples: [(FieldGuideTopic, ModuleID, CGFloat, CGFloat)] = [
            (.briefing, .briefing, 211, 296), (.forecast, .forecast, 474, 365),
            (.habits, .habits, 525, 325), (.review, .review, 443, 365), (.map, .workspaceMap, 519, 365)
        ]
        for (topic, destination, x, y) in examples {
            let example = try await panel(topic)
            defer { example.orderOut(nil) }
            try await click(example, x: x, y: y)
            try await open(example)
            try expect(local.page == destination, "The guide opens \(topic.name)")
        }
        try expect(try db.all(BriefPlan.self).isEmpty && db.all(DailyRecord.self).isEmpty,
                   "Guide examples leave daily priorities and reflections untouched")
        try expect(try db.all(WorkItem.self).isEmpty && db.all(Note.self).isEmpty && db.all(AgentRun.self).isEmpty &&
                   db.all(ReadingReceipt.self).isEmpty && db.all(Playbook.self).isEmpty, "Guide exercises write no work or runs")
        local.prefs.disabled.insert(.library)
        let blocked = try await panel(.reading)
        defer { blocked.orderOut(nil) }
        try await open(blocked)
        try expect(local.page == .settings && local.location.section == .modules && !local.enabled(.library),
                   "Reading explains that Library is off and opens Modules without enabling it")
    }
}
#endif
