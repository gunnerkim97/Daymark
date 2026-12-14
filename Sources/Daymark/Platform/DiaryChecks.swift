#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

extension InteractionChecks {
    static func checkDiaryRefresh(in folder: URL) throws {
        let db = try Database(url: folder.appendingPathComponent("clock.sqlite"))
        let day = Calendar.current.startOfDay(for: Date())
        let tick = day.addingTimeInterval(12 * 3600)
        var task = WorkItem(title: "초판 부수 확인")
        task.day = day
        try db.save(task)
        let local = Workspace(database: db)
        local.now = tick
        let book = DiaryNotebook { _ in tick.addingTimeInterval(30) }
        book.open(day, in: local)
        guard book.timeline(in: local).planned.map(\.link.sourceID) == [task.id] else {
            throw DaymarkError("Expected the open task in Planned.")
        }

        _ = try Triage(database: db).toggle(task, now: tick.addingTimeInterval(20))
        var focus = FocusSession(task: task, minutes: 1, now: tick.addingTimeInterval(-40))
        focus.finish(at: tick.addingTimeInterval(20))
        try db.save(focus)
        var later = WorkItem(title: "Send proof")
        later.completedAt = tick.addingTimeInterval(31)
        try db.save(later)
        local.reload()
        let refreshed = book.timeline(in: local)
        guard refreshed.planned.isEmpty,
              Set(refreshed.happened.map(\.link.sourceID)) == [task.id, focus.id] else {
            throw DaymarkError("Diary should show recent work before the next minute tick and exclude future events.")
        }
    }

    func diaryChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected an invisible diary fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Self.checkDiaryRefresh(in: folder)
        let db = try Database(url: folder.appendingPathComponent("diary.sqlite"))
        let local = Workspace(database: db)
        let book = local.diaryNotebook
        let writer = DiaryWriter()
        let after = try Database(url: db.url)
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: local.now)
        let blank = DiaryEntry(day: day)
        func host<V: View>(_ value: V) async throws -> SnapshotWindow {
            let root = NSHostingView(rootView: value.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: root.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = root
            panel.setFrameOrigin(NSPoint(x: -14500, y: -14500))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(410))
            return panel
        }

        let empty = try await host(DiaryWidget().frame(width: 234, height: 200))
        try await click(empty, x: 45, y: 14)
        try expect(local.page == .diary && local.selectedDate == local.now, "Empty Diary opens directly on today")
        empty.orderOut(nil)
        try DiaryFixture.install(local, long: false)
        local.go(.dashboard)
        for width: CGFloat in [234, 300, 530, 950] {
            let widget = try await host(DiaryWidget().frame(width: width, height: 200))
            defer { widget.orderOut(nil) }
            for index in [0, 2, 6] {
                let x = width * (CGFloat(index) + 0.5) / 7
                try await click(widget, x: x, y: 132)
                let target = calendar.date(byAdding: .day, value: index - 6, to: day)
                try expect(local.selectedDate == target && local.page == .diary, "Diary day \(index + 1) at \(width) points")
            }
            try await click(widget, x: width - 14, y: 186)
            try expect(local.location.section == .diaryFind, "Diary search at \(width) points")
            try await click(widget, x: width - 14, y: 14)
            try expect(local.location.section == .diarySuggestions, "Diary writing help at \(width) points")
        }

        local.go(.diary, date: day)
        let page = try await host(DiaryPage().frame(width: 955, height: 694))
        defer { page.orderOut(nil) }
        let original = try db.get(DiaryEntry.self, id: blank.id)
        try expect(book.draft.entry == original, "Diary page loads the saved entry")
        func editor(_ surface: NSView?, containing text: String) -> NSTextView? {
            if let editor = surface as? NSTextView, editor.string == text { return editor }
            for child in surface?.subviews ?? [] {
                if let field = editor(child, containing: text) { return field }
            }
            return nil
        }
        guard let original, let prose = editor(page.contentView, containing: original.text) else {
            throw DaymarkError("Missing native diary editor")
        }
        let extra = "\n\n종이에 남은 작은 그림자 👩🏽‍💻"
        prose.insertText(extra, replacementRange: NSRange(location: prose.string.utf16.count, length: 0))
        try await Task.sleep(for: .milliseconds(780))
        try expect(try after.get(DiaryDraft.self, id: book.draft.id)?.entry.text == original.text + extra,
                   "Diary auto-checkpoints Korean text and a joined emoji in a native editor")
        let initial = book.timeline(in: local)
        guard let actual = initial.happened.first, let plan = initial.planned.first, let earlier = initial.earlier.first else {
            throw DaymarkError("Missing diary material")
        }
        try expect(actual.kind == .completed && plan.kind == .planned, "Recorded work is separate from planned work")
        writer.start(book.key, selected: [])
        writer.toggle(actual)
        writer.toggle(earlier)
        writer.local()
        try expect(writer.suggestions.count == 2, "Two selected moments give two local writing prompts")
        writer.edit(writer.suggestions[1])
        try expect(writer.evidence == [earlier], "The writing prompt retains only its own source")
        try book.append(writer.editing, moments: writer.evidence, in: local)
        try expect(try after.get(DiaryEntry.self, id: blank.id) == original, "Adding a prompt only checkpoints a draft")
        let resumed = Workspace(database: after)
        resumed.diaryNotebook.open(day, in: resumed)
        try expect(resumed.diaryNotebook.draft.entry.text.hasSuffix(writer.editing), "A new Workspace reopens the draft")
        try await click(page, x: 85, y: 480)
        guard let title = editor(page.contentView, containing: original.title) else {
            throw DaymarkError("Missing editable diary title")
        }
        title.insertText("겨울의 기록", replacementRange: NSRange(location: 0, length: title.string.utf16.count))
        try await Task.sleep(for: .milliseconds(300))
        try await key(page, "s", code: 1, flags: [.command])
        try expect(try after.get(DiaryEntry.self, id: blank.id)?.title == "겨울의 기록", "Command-S saves the updated diary entry")
        try expect(try after.get(DiaryDraft.self, id: resumed.diaryNotebook.draft.id) == nil, "A save removes only that draft")
        var picked: UUID?
        let find = try await host(DiaryFindSheet { _, id in picked = id })
        try await click(find, x: 65, y: 391)
        guard let query = editor(find.contentView, containing: "") else { throw DaymarkError("Missing diary search") }
        query.insertText("겨울의 기록", replacementRange: NSRange(location: 0, length: 0))
        try await Task.sleep(for: .milliseconds(280))
        query.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await Task.sleep(for: .milliseconds(300))
        try expect(picked == blank.id, "Return opens the exact matching saved entry from private search")
        find.orderOut(nil)
        book.selected = [actual]
        var inserted = false
        let companion = try await host(DiaryCompanionSheet(book: book, timeline: initial, inserted: { inserted = true }))
        try await click(companion, x: 350, y: 32)
        try await click(companion, x: 464, y: 334)
        let prompt = actual.writingPrompt(for: book.key)
        guard let line = editor(companion.contentView, containing: prompt) else {
            throw DaymarkError("Missing suggested paragraph editor")
        }
        let edited = "Which portrait changed my mind?"
        line.insertText(edited, replacementRange: NSRange(location: 0, length: line.string.utf16.count))
        try await Task.sleep(for: .milliseconds(250))
        try await click(companion, x: 478, y: 32)
        try expect(inserted && book.draft.entry.text.hasSuffix(edited), "A reviewed local prompt inserts only the edited words")
        try expect(try after.get(DiaryEntry.self, id: blank.id)?.text.hasSuffix(edited) == false,
                   "The reviewed suggestion awaits a separate entry save")
        companion.orderOut(nil)
        book.discard(in: local)

        let snapshot = try ArchiveIO.workspace(in: db)
        var exported = Set<ArchiveSection>()
        let archive = try await host(ArchiveExportReview(export: snapshot, disabled: []) { exported = $0 }
            .frame(width: 548, height: 540, alignment: .top))
        try await key(archive, "\r", code: 36, flags: [])
        try expect(exported == [.tasks], "Diary is unchecked when exporting a workspace")
        try await click(archive, x: 491, y: 540 - 96)
        try await click(archive, x: 491, y: 540 - 96)
        try await key(archive, "\r", code: 36, flags: [])
        try expect(exported == [.tasks], "Bulk selection leaves diary text outside the export")
        try await click(archive, x: 298, y: 540 - 142)
        try await key(archive, "\r", code: 36, flags: [])
        try expect(exported == [.tasks, .diary], "A direct selection includes saved diary entries")
        archive.orderOut(nil)

        let preview = DiaryWriter()
        preview.start(book.key, selected: [])
        preview.example()
        preview.acknowledged = true
        preview.suggest(in: local)
        preview.exampleResponse()
        try expect(preview.suggestions.count == 3 && preview.suggestions.last?.references == [1, 2], "The example shows two-source suggestions")
        try expect(try after.all(AgentRun.self).isEmpty, "Examples and local prompts create no agent history")
        local.prefs.disabled.insert(.tasks)
        try expect(book.timeline(in: local).happened.isEmpty && book.timeline(in: local).planned.isEmpty, "Diary hides disabled Task sources")
        try expect(actual.link.current(in: local) == nil, "Diary source inspection also respects disabled modules")
        local.prefs.disabled.remove(.tasks)
        let changed = try DiaryDraft(book.draft.entry).commit(in: after)
        do {
            try book.append("From an earlier page", moments: [earlier], in: local)
            book.save(in: local)
            try expect(book.conflicting(in: local), "A competing edit blocks saving and offers comparison")
            try expect(try after.get(DiaryEntry.self, id: blank.id) == changed, "A stale save preserves the competing version")
            book.discard(in: local)
        }
        earlier.link.open(in: local)
        try expect(local.location.id == earlier.link.sourceID, "An earlier source opens its exact saved entry")
        local.prefs.disabled.insert(.diary)
        try expect(local.page == .dashboard && !local.prefs.widgets.contains(.diary), "Disabling Diary removes its active route and widget")
        try expect(try after.get(DiaryEntry.self, id: blank.id) == changed, "Disabling Diary keeps saved prose")
    }
}
#endif
