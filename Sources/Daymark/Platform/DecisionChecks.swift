#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func decisionChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a preview workspace") }
        var source = Note(title: "Reference stock", body: "120 g")
        try model.db.save(source)
        model.reload()
        func draft() -> DecisionDraft {
            var value = DecisionDraft(evidence: [source])
            value.topic = "Edition size"
            value.title = "Start with 100 copies"
            value.rationale = "검토 중"
            value.reviewOn = model.now
            return value
        }
        func mount(_ value: DecisionDraft) async throws -> SnapshotWindow {
            let host = NSHostingView(rootView: DecisionEditor(value).environmentObject(model)
                .foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13900, y: -13900))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(450))
            return panel
        }
        let first = draft()
        let panel = try await mount(first)
        defer { panel.orderOut(nil) }
        let secondConnection = try Database(url: model.db.url)
        try await key(panel, "\r", code: 36, flags: .command)
        try await key(panel, "\r", code: 36, flags: .command)
        try expect(try secondConnection.get(Note.self, id: first.id) == nil,
                   "Decision review stays read-only on repeated Command-Return")
        try await key(panel, "s", code: 1, flags: .command)
        let item = try secondConnection.get(Note.self, id: first.id)
        try expect(item?.decision?.sources.first?.id == source.id && model.location.section == .decisionLog &&
                   model.selection == first.id && item?.body == first.rationale,
                   "Decision confirmation links the note and opens its history")
        try expect(model.briefing(model.now).pending.contains(where: { $0.source == first.id && $0.reason == .decisionReview }),
                   "Review date opens the decision from Briefing")
        model.undoNotice()
        try expect(try secondConnection.get(Note.self, id: first.id) == nil && model.selection != first.id,
                   "Undo returns to the decision log")
        panel.orderOut(nil)
        let second = draft()
        let stale = try await mount(second)
        defer { stale.orderOut(nil) }
        try await key(stale, "\r", code: 36, flags: .command)
        source.body = "150 g"
        try secondConnection.save(source)
        try await key(stale, "s", code: 1, flags: .command)
        try expect(try secondConnection.get(Note.self, id: second.id) == nil,
                   "Editing a source from another connection blocks decision confirmation")
        try secondConnection.delete(Note.self, id: source.id)
        model.reload()
        model.go(.dashboard)
    }
}
#endif
