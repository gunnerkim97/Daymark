#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func connectionHistoryChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected an isolated preview window.") }
        try expect(ConnectionFormat.duration(59.99) == "1m 0s" && ConnectionFormat.duration(119.99) == "2m 0s",
                   "Rounding a timing sample carries sixty seconds into the next minute")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try Database(url: dir.appendingPathComponent("history.sqlite"))
        let local = Workspace(database: db)
        let sample = try ConnectionReportFixture.add(to: local)
        let runs = local.items(AgentRun.self)
        let profiles = local.items(AgentProfile.self)
        let report = ConnectionReport(runs: runs, profiles: profiles, now: local.now)
        guard let group = report.groups.first, group.id == sample.profile.id else {
            throw DaymarkError("Missing history fixture.")
        }
        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let root = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: root.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = root
            panel.setFrameOrigin(NSPoint(x: -13300, y: -13300))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(390))
            return panel
        }

        var edited: UUID?
        let connections = try await host(AgentConnections(profiles: profiles) { edited = $0.id }
            .frame(width: 840, height: 704))
        defer { connections.orderOut(nil) }
        try await click(connections, x: 100, y: 704 - 83)
        try expect(edited == profiles.first?.id, "First saved connection opens its editor")
        edited = nil
        try await click(connections, x: 772, y: 704 - 30)
        try await click(connections, x: 100, y: 704 - 83)
        try expect(edited == nil, "History replaces the saved connection list")
        try await key(connections, "[", code: 33, flags: .command)
        try await click(connections, x: 100, y: 704 - 83)
        try expect(edited == profiles.first?.id, "Keyboard back from history restores saved connections")
        connections.orderOut(nil)

        var selection: ConnectionSelection?
        let card = try await host(ConnectionOutcomeCard(group: group, longest: report.longestMedian,
                                                        width: 910) { selection = $0 }.frame(width: 910))
        defer { card.orderOut(nil) }
        try await click(card, x: 860, y: card.frame.height - 35)
        try expect(selection == .init(group.id), "History total selects all attempts for that connection")
        try await click(card, x: 782, y: card.frame.height - 35)
        try expect(selection == .init(group.id, .completed), "Completed count selects completed attempts")
        try await click(card, x: 104, y: card.frame.height - 110)
        try expect(selection == .init(group.id, .timed, model: "gemini-4-neon"), "First model opens its timed Neon sample")
        try await click(card, x: 104, y: card.frame.height - 146)
        try expect(selection == .init(group.id, .timed, model: "gemini-4-carbon"), "Second model opens its timed Carbon sample")
        try await click(card, x: 43, y: 28)
        try expect(selection == .init(group.id, .failed), "Failure count opens only failed attempts")
        card.orderOut(nil)

        var task: UUID?
        let chooser = try await host(ConnectionTaskChooser(lastUsed: [sample.task.id: local.now]) { task = $0 })
        defer { chooser.orderOut(nil) }
        try await click(chooser, x: 76, y: 266 - 91)
        let sameTask = ConnectionReport(runs: runs, profiles: profiles, taskID: task, now: local.now)
        try expect(task == sample.task.id && sameTask.attempts == 6 && sameTask.groups.count == 2,
                   "Task filter selects the same assignment across connections")
        chooser.orderOut(nil)

        var opened: UUID?
        var back = false
        let details = try await host(ConnectionAttempts(group: group, selection: .init(group.id, .failed),
            role: nil, period: .month, length: .all,
            index: Dictionary(uniqueKeysWithValues: runs.map { ($0.id, $0) }),
            runID: Binding(get: { opened }, set: { opened = $0 }), back: { back = true })
            .frame(width: 508, height: 455))
        defer { details.orderOut(nil) }
        try await click(details, x: 90, y: 455 - 194)
        try expect(opened == sample.failure, "Compact failed row opens the exact failed run")
        opened = nil
        local.prefs.disabled.insert(.agents)
        try await click(details, x: 90, y: 455 - 194)
        try expect(opened == nil, "Turning off Agents prevents a hidden report from opening a run")
        local.prefs.disabled.remove(.agents)
        try await Task.sleep(for: .milliseconds(250))
        try await click(details, x: 30, y: 455 - 18)
        try expect(back, "Connection details return to comparison")
        back = false
        try await key(details, "[", code: 33, flags: .command)
        try expect(back, "Command-left bracket also returns to comparison")
        let read = try Database(url: db.url)
        try expect(try read.all(AgentRun.self) == runs && read.all(AgentProfile.self) == profiles,
                   "Connection report leaves every stored attempt and profile unchanged")
    }
}
#endif
