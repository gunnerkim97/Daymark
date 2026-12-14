#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    /// A stand-in closure records follow-up drafts. No provider is started.
    func agentThreadChecks() async throws {
        guard model.isPreview else { throw DaymarkError("Expected a private fixture workspace.") }
        func display<V: View>(_ view: V) async throws -> SnapshotWindow {
            let host = NSHostingView(rootView: view.environmentObject(model).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.contentView = host
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.setFrameOrigin(NSPoint(x: -12500, y: -12500))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(420))
            return panel
        }
        let before = model.items(AgentRun.self).count
        let oldPrefs = model.prefs
        let rows = AgentThreadFixture.runs(model)
        try model.db.transaction {
            for run in rows { try model.db.save(run) }
        }
        model.reload()
        defer {
            model.go(.dashboard)
            model.prefs = oldPrefs
            try? model.db.transaction {
                for run in rows { try model.db.delete(AgentRun.self, id: run.id) }
            }
            model.reload()
        }
        var draft: AgentRequest?
        let view = AgentDetail(run: rows[2], back: {}, retry: { draft = $0 }).frame(width: 970, height: 710)
        let panel = try await display(view)
        defer { panel.orderOut(nil) }
        try await click(panel, x: 171, y: 710 - 18) // Conversation
        try await click(panel, x: 86, y: 710 - 442) // Second branch
        try await click(panel, x: 918, y: 710 - 18) // Follow up
        try expect(draft?.parentRunID == rows[4].id && draft?.profileID == rows[4].profileID,
                   "Branch selection opens the correct worker’s draft")
        try expect(draft?.prompt.isEmpty == true && draft?.noteIDs == rows[4].noteIDs && draft?.taskID == rows[4].taskID,
                   "Only the selected worker’s attachments are offered")
        draft = nil
        try await key(panel, "\u{F700}", code: 126, flags: [.option, .numericPad, .function])
        try await key(panel, "\u{F700}", code: 126, flags: [.option, .numericPad, .function])
        try await click(panel, x: 918, y: 710 - 18)
        try expect(draft?.parentRunID == rows[2].id, "Option-Up moves through the conversation")
        model.prefs.disabled.formUnion([.tasks, .library])
        draft = nil
        try await click(panel, x: 457, y: 710 - 79) // Parent
        try await click(panel, x: 918, y: 710 - 18)
        try expect(draft?.parentRunID == rows[1].id && draft?.taskID == nil && draft?.noteIDs.isEmpty == true,
                   "Reply to a parent without attachments from disabled modules")
        try await key(panel, "\u{F701}", code: 125, flags: [.option, .numericPad, .function])
        try await click(panel, x: 92, y: 710 - 361) // Blocked run
        try await click(panel, x: 920, y: 710 - 18) // Open run
        try expect(model.page == .agents && model.selection == rows[3].id,
                   "Open the selected worker that needs input")
        let available = try AgentThreadContext(endingAt: rows[2].id) { model.item(AgentRun.self, id: $0) }
        var cap: Int?
        let history = AgentThreadHistory(available: available, limit: Binding(get: { cap }, set: { cap = $0 }))
        let review = try await display(history)
        defer { review.orderOut(nil) }
        try await click(review, x: 139, y: 382 - 62)
        try expect(cap == 1 && available.selecting(cap).runs.map(\.id) == [rows[2].id],
                   "Choose a single exchange for the next answer")
        try expect(model.items(AgentRun.self).count == before + rows.count,
                   "Navigating and preparing drafts starts no model calls")
    }
}
#endif
