#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

extension InteractionChecks {
    func proposalChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a proposal preview.") }
        let local = try ProposalFixture.workspace(model)
        let dir = local.db.url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }
        let read = try Database(url: local.db.url)
        let service = ProposalService(database: read)
        let items = ChangeProposal.sorted(try read.all(ChangeProposal.self)).filter { $0.state == .pending }
        guard items.count == 3, let first = items.first else { throw DaymarkError("Missing review fixture.") }

        func host<V: View>(_ view: V, width: CGFloat, height: CGFloat) async throws -> SnapshotWindow {
            let host = NSHostingView(rootView: view.frame(width: width, height: height)
                .environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(520))
            return panel
        }

        local.go(.dashboard)
        let widget = try await host(ProposalsWidget(), width: 254, height: 196)
        defer { widget.orderOut(nil) }
        try await click(widget, x: 61, y: 187)
        try expect(local.page == .proposals && local.location.id == nil, "Pending count opens all pending proposals")
        try await click(widget, x: 85, y: 102)
        try expect(local.location.id == items[1].id, "Second proposal opens its exact record")
        widget.orderOut(nil)

        let original = try read.all(WorkItem.self)
        var saved: ChangeProposal?
        let editor = try await host(ProposalImportSheet { saved = $0 }, width: 520, height: 490)
        defer { editor.orderOut(nil) }
        try await click(editor, x: 449, y: 456)
        try await click(editor, x: 447, y: 34)
        try expect(try read.all(ChangeProposal.self).count == 4, "Check draft only validates the JSON")
        try await click(editor, x: 436, y: 34)
        guard let example = saved else { throw DaymarkError("Expected the reviewed example in the local inbox.") }
        try expect(try read.all(WorkItem.self) == original && example.state == .pending,
                   "Saving the draft leaves tasks untouched")
        editor.orderOut(nil)

        var request: ProposalDecision?
        let inspector = try await host(ProposalInspector(value: first) { request = $0 }.padding(16),
                                       width: 588, height: 792)
        defer { inspector.orderOut(nil) }
        try await click(inspector, x: 40, y: 633)
        try await click(inspector, x: 522, y: 28)
        try await key(inspector, "\r", code: 36, flags: [.command])
        try expect(request == nil, "Excluding a required edit blocks mouse and keyboard confirmation")
        try await click(inspector, x: 40, y: 633)
        try await click(inspector, x: 40, y: 224)
        try await key(inspector, "\r", code: 36, flags: [.command])
        try expect(request?.included == ["review", "proof"], "Command-Return opens review for a valid selection")
        request = nil
        try await click(inspector, x: 522, y: 28)
        guard let selection = request, selection.action == .apply, selection.included == ["review", "proof"] else {
            throw DaymarkError("Missing partial proposal selection.")
        }
        try expect(try read.all(WorkItem.self) == original, "Opening final review leaves work untouched")
        inspector.orderOut(nil)

        let calendar = selection.review.impact(for: selection.included)
        var jumped: String?
        let days = try await host(ProposalImpactPanel(value: first, days: calendar) { jumped = $0 },
                                  width: 390, height: 322)
        defer { days.orderOut(nil) }
        try await click(days, x: 91, y: 162)
        try await click(days, x: 110, y: 146)
        try expect(jumped == "review", "The selected day reveals a link to its exact first change")
        days.orderOut(nil)

        var receipt: ChangeProposal?
        let confirm = try await host(ProposalDecisionSheet(request: selection) { receipt = $0 }, width: 520, height: 468)
        defer { confirm.orderOut(nil) }
        try await key(confirm, "\r", code: 36, flags: [])
        try await key(confirm, "\r", code: 36, flags: [.command])
        try expect(try read.all(WorkItem.self) == original && receipt == nil, "Return cannot approve a draft")
        try await click(confirm, x: 440, y: 34)
        guard let applied = receipt, applied.state == .applied, applied.isPartial else {
            throw DaymarkError("Missing approved proposal receipt.")
        }
        try expect(try read.all(WorkItem.self).count == original.count + 1,
                   "A deliberate confirmation applies just the selection")
        try expect(try read.get(Note.self, id: first.rows[2].recordID)?.body.contains("warm white") == false,
                   "Skipped note stays unchanged")
        confirm.orderOut(nil)

        request = nil
        let history = try await host(ProposalInspector(value: applied) { request = $0 }.padding(16),
                                     width: 588, height: 792)
        defer { history.orderOut(nil) }
        try await click(history, x: 505, y: 28)
        guard let undo = request, undo.action == .undo else { throw DaymarkError("Missing grouped reversal.") }
        history.orderOut(nil)
        let restore = try await host(ProposalDecisionSheet(request: undo) { receipt = $0 }, width: 520, height: 468)
        defer { restore.orderOut(nil) }
        try await click(restore, x: 445, y: 34)
        try expect(try Set(read.all(WorkItem.self).map(\.id)) == Set(original.map(\.id)) && receipt?.state == .undone,
                   "Undo removes the new task and restores edited work")
        try expect(try read.get(WorkItem.self, id: first.rows[0].recordID) == original.first { $0.id == first.rows[0].recordID },
                   "The original task matches exactly")
        restore.orderOut(nil)

        let review = try service.review(example.id)
        var staleApplied = false
        let stale = try await host(ProposalDecisionSheet(request: ProposalDecision(review, .apply, review.allKeys)) { _ in
            staleApplied = true
        }, width: 520, height: 468)
        defer { stale.orderOut(nil) }
        try service.decline(review)
        try await click(stale, x: 436, y: 34)
        try expect(try read.all(WorkItem.self).count == original.count && !staleApplied,
                   "A stale confirmation never applies a declined group")
        stale.orderOut(nil)
        local.prefs.disabled.insert(.tasks)
        try expect(first.missingModule(in: local) == .tasks, "Disabled source modules hide comparisons")
        local.prefs.disabled.insert(.proposals)
        try expect(local.page == .dashboard && local.items(ChangeProposal.self).count == 5,
                   "Turning off Proposals leaves its local records intact")
    }
}
#endif
