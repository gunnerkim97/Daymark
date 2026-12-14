#if DEBUG
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func writingChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected an invisible writing fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let local = try Workspace(database: Database(url: folder.appendingPathComponent("Writing.sqlite")))
        let book = try WritingFixture.install(local, proposal: false)
        let secondary = try Database(url: local.db.url)
        let room = local.writingRoom
        let chapter = book.draft.sections[1]

        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let content = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = content
            panel.setFrameOrigin(NSPoint(x: -19000, y: -19000))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(410))
            return panel
        }

        for width: CGFloat in [234, 300, 530, 950] {
            local.go(.dashboard)
            let card = try await host(WritingWidget().frame(width: width, height: 200))
            defer { card.orderOut(nil) }
            try await click(card, x: 74, y: 86)
            try expect(local.location == Location(page: .writing, id: book.id, section: .writingSection(chapter.id)),
                       "Writing widget opens the exact unfinished section at \(width) points")
            try await click(card, x: 72, y: 160)
            try expect(local.location == Location(page: .writing, id: book.id, section: .writingRead),
                       "Writing totals open this manuscript at \(width) points")
        }

        local.go(.writing, id: book.id, section: .writingSection(chapter.id))
        let page = try await host(WritingPage().frame(width: 952, height: 678))
        defer { page.orderOut(nil) }
        guard let editor = room.editor, let shelf = room.draft?.sources.first else {
            throw DaymarkError("Missing native section editor or passage shelf")
        }
        try expect(editor.string == chapter.body && editor.section == chapter.id, "Writing deep link loads the selected text")
        room.firstUse(of: shelf)
        try await Task.sleep(for: .milliseconds(310))
        let active = editor.marker(at: editor.selectedRange().location)
        try expect(active?.key == shelf.key && editor.selectedRange() == active?.range,
                   "Passage navigation selects the exact marker")
        try await key(page, "g", code: 5, flags: [.option, .command])
        try expect(room.sourceFocus == shelf.id, "The citation shortcut opens the linked passage")
        editor.setSelectedRange(NSRange(location: 0, length: 3))
        room.insert(shelf, quotation: false)
        try await Task.sleep(for: .milliseconds(480))
        try expect(editor.string.hasPrefix("The" + shelf.citation), "Insert citation keeps the selected words")
        try expect(try secondary.get(Manuscript.self, id: book.id)?.draft.section(chapter.id)?.body == editor.string,
                   "Autosave commits native input for a second connection")
        editor.undoManager?.undo()
        try await Task.sleep(for: .milliseconds(450))
        try expect(editor.string == chapter.body, "A native undo removes the marker without removing prose")

        editor.setMarkedText("바다", selectedRange: NSRange(location: 2, length: 0),
                             replacementRange: NSRange(location: 0, length: 0))
        room.step(1)
        try await Task.sleep(for: .milliseconds(280))
        try expect(try secondary.get(Manuscript.self, id: book.id)?.draft.section(chapter.id)?.body.hasPrefix("바다") == true,
                   "Moving to another section commits marked Korean input")
        room.step(-1)
        try await Task.sleep(for: .milliseconds(300))
        try expect(room.editor?.string.hasPrefix("바다") == true, "Returning to a section restores its composed text")

        try await key(page, "\u{f701}", code: 125, flags: [.command, .option])
        try expect(room.index == 2 && room.sectionID == chapter.id, "Writing shortcut moves a section down without losing selection")
        try await key(page, "\u{f700}", code: 126, flags: [.command, .option])
        try expect(room.index == 1 && room.sectionID == chapter.id, "Writing shortcut moves a section up")
        try await key(page, "e", code: 14, flags: [.option, .command])
        try expect(room.mode == .compile, "Writing keyboard action opens the export review")
        room.show(.draft)
        try await Task.sleep(for: .milliseconds(300))

        let bad = String(repeating: "a", count: ManuscriptDraft.sectionLimit + 1)
        room.edit(bad, section: chapter.id)
        try expect(!room.flush() && room.pending?.section(chapter.id)?.body == bad, "Invalid input remains available after a failed save")
        room.step(1)
        try expect(room.sectionID == chapter.id, "A failed save prevents switching to another section")
        room.edit(chapter.body, section: chapter.id)
        try expect(room.flush(), "Corrected writing saves normally")

        guard let current = room.manuscript else { throw DaymarkError("Missing manuscript before the conflict check.") }
        let second = WritingService(database: secondary)
        var elsewhere = current.draft
        elsewhere.title = "Change from another editor"
        let external = try second.save(elsewhere, replacing: current)
        room.edit("Local work — 수정", section: chapter.id)
        try expect(room.flush() && room.recovered, "A concurrent edit creates a local recovery manuscript")
        try expect(try secondary.get(Manuscript.self, id: book.id) == external, "Recovered work leaves the other editor intact")
        guard let copy = room.manuscript else { throw DaymarkError("Missing recovered manuscript") }
        try expect(copy.id != book.id && copy.draft.section(chapter.id)?.body == "Local work — 수정", "Recovery retains Unicode text")
        let reopened = try Workspace(database: Database(url: secondary.url))
        try expect(reopened.item(Manuscript.self, id: copy.id) == copy, "Reopening the workspace retains the recovered manuscript")
        let matches = WritingMatch.search(reopened.items(Manuscript.self), query: "수정")
        try expect(matches.first?.document == copy.id && matches.first?.section == chapter.id, "Writing search targets the exact section")

        let invitation = try second.invite(copy, sectionID: chapter.id)
        local.prefs.disabled.insert(.writing)
        try expect(local.page == .dashboard && !local.prefs.widgets.contains(.writing), "Turning off Writing room removes the page and widget")
        var rejected = false
        do { _ = try second.readSection(invitation.token) } catch { rejected = true }
        try expect(rejected, "Disabled writing denies tool access")
        try expect(try secondary.get(Manuscript.self, id: copy.id) == copy, "Disabling writing preserves the manuscript")
    }
}
#endif
