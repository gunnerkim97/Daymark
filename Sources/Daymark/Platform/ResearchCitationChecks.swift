#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func citationChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden preview.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("citations.sqlite"))
        let reader = try Database(url: db.url)
        let local = Workspace(database: db)
        local.tick()
        guard let (demo, _) = RenderFixtures.citationPane("citeReview", model: local) else {
            throw DaymarkError("Missing citation fixture")
        }
        let host = NSHostingView(rootView: demo.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
        let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.workspace = local
        panel.contentView = host
        panel.setFrameOrigin(NSPoint(x: -13400, y: -13400))
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(540))
        let before = try reader.all(ResearchQuestion.self).first
        try await key(panel, "s", code: 1, flags: .command)
        let after = try reader.all(ResearchQuestion.self).first
        try expect(before != nil && before == after, "A removed citation blocks Command-S")
        try await click(panel, x: 467, y: 139)
        try await key(panel, "\r", code: 36, flags: [])
        let draft = try reader.all(ResearchQuestion.self).first
        try expect(before == draft, "Removing one marker keeps the revision in the draft")
        try await key(panel, "s", code: 1, flags: .command)
        guard let question = try reader.all(ResearchQuestion.self).first,
              let latest = question.synthesisID, let previous = before?.synthesisID,
              let saved = try reader.get(Note.self, id: latest) else {
            throw DaymarkError("No saved answer")
        }
        try expect(latest != previous && saved.links.contains(previous), "Save adds a revision linked to the earlier answer")
        try expect(saved.body.contains("06:40 [1]") && saved.body.contains("landing [2, p. 4]") &&
                   !saved.body.contains("[?1]"), "Refresh updates both numbers and keeps the matching page")
        let prior = try reader.get(Note.self, id: previous)
        try expect(prior?.body.contains("foreground [1]") == true, "Old citations stay intact in the earlier answer")
    }
}
#endif
