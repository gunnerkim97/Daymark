#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func playbookChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden fixture.") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try Database(url: dir.appendingPathComponent("test.sqlite"))
        let local = Workspace(database: db)
        let read = try Database(url: db.url)
        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let content = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = content
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(390))
            return panel
        }
        var received: AgentRequest?
        let draft = AgentRequest(prompt: "Initial", profileID: UUID(), taskID: UUID(), noteIDs: [UUID()])
        let book = Playbook.examples[0]
        let inputs = ["Goal": "표지 선정", "Minutes": "30"]
        let form = try await host(PlaybookShelf(draft: draft, example: book, inputs: inputs) { received = $0 })
        defer { form.orderOut(nil) }
        try await click(form, x: 103, y: 314)
        try await key(form, "\r", code: 36, flags: .command)
        try expect(received == nil, "Switching playbooks requires the newly selected inputs")
        try await click(form, x: 98, y: 358)
        local.prefs.disabled.insert(.agents)
        try await key(form, "\r", code: 36, flags: .command)
        try expect(received == nil, "Agents off blocks the open playbook shortcut")
        local.prefs.disabled.remove(.agents)
        try await Task.sleep(for: .milliseconds(230))
        try await key(form, "\r", code: 36, flags: .command)
        try expect(try received == book.request(values: inputs, replacing: draft),
                   "Command-Return keeps task, attachments and connection in an unsent request")
        try expect(try read.all(AgentRun.self).isEmpty, "Using a playbook creates no runs")
        form.orderOut(nil)
        let recipe = Playbook(title: "맞춤 요청", role: .writer, body: "Review this week")
        var saved: Playbook?
        let editor = try await host(PlaybookEditor(edit: .init(draft: recipe)) { saved = $0 })
        defer { editor.orderOut(nil) }
        try await key(editor, "s", code: 1, flags: .command)
        try expect(try saved == recipe && read.all(Playbook.self) == [recipe], "Save a personal playbook and reopen it from SQLite")
        editor.orderOut(nil)
        let stale = try await host(PlaybookShelf(draft: draft, example: recipe) { received = $0 })
        defer { stale.orderOut(nil) }
        received = nil
        var changed = recipe
        changed.body = "New instructions"
        try read.save(changed)
        try await click(stale, x: 642, y: 29)
        try expect(received == nil, "A stale playbook cannot replace the current prompt")
    }
}
#endif
