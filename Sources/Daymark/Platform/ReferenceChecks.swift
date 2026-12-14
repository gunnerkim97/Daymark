#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func referenceChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden fixture.") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let db = try Database(url: directory.appendingPathComponent("links.sqlite"))
        let writer = try Database(url: db.url)
        let notes = ReferenceFixture.records()
        let source = notes[0], target = notes[1]
        for note in notes { try db.save(note) }
        let local = Workspace(database: db)
        let audit = ReferenceAudit(notes: notes)
        let review = try audit.preview(source: source.id, title: target.title, target: target.id)
        var opened: UUID?
        func panel(_ change: ReferenceChange? = nil) async throws -> SnapshotWindow {
            let view = ReferenceDesk(initial: audit, focus: change?.entry.id, review: change) { opened = $0 }
            let content = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand))
            let window = SnapshotWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                        styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            window.workspace = local
            window.contentView = content
            window.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            window.orderBack(nil)
            try await Task.sleep(for: .milliseconds(350))
            return window
        }

        let queue = try await panel()
        defer { queue.orderOut(nil) }
        try await click(queue, x: 490, y: 319)
        try await click(queue, x: 474, y: 269)
        try await key(queue, "\r", code: 36, flags: [])
        try expect(try writer.get(Note.self, id: source.id)?.referenceChoices == nil, "Return leaves the proposed link unsaved")
        try await key(queue, "s", code: 1, flags: .command)
        let saved = try writer.get(Note.self, id: source.id)
        try expect(saved?.referenceChoices == ["proof notes": target.id] && saved?.body == source.body,
                   "Choose a matching note by identity and save without editing either occurrence")
        try await click(queue, x: 517, y: 31)
        try expect(try writer.get(Note.self, id: source.id)?.referenceChoices == nil, "Undo the reviewed link choice")
        try await click(queue, x: 86, y: 307)
        try expect(opened == source.id, "Open the exact source from the link queue")
        queue.orderOut(nil)

        let stale = try await panel(review)
        defer { stale.orderOut(nil) }
        local.prefs.disabled.insert(.library)
        try await key(stale, "s", code: 1, flags: .command)
        try expect(try writer.get(Note.self, id: source.id)?.referenceChoices == nil, "Library off blocks the open review shortcut")
        local.prefs.disabled.remove(.library)
        try await Task.sleep(for: .milliseconds(210))
        var edited = source
        edited.body = "A new draft without the reference."
        try writer.save(edited)
        try await click(stale, x: 490, y: 31)
        let latest = try writer.get(Note.self, id: source.id)
        try expect(latest?.body == edited.body && latest?.referenceChoices == nil, "A reviewed link cannot overwrite a later draft")
    }
}
#endif
