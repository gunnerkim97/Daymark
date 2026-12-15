#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func rehearsalChecks() async throws {
        guard model.isPreview, window is SnapshotWindow, window.alphaValue == 0,
              window.frame.maxX < 0, window.frame.maxY < 0 else {
            throw DaymarkError("Rehearsal needs an offscreen preview.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("study.sqlite"))
        let read = try Database(url: db.url)
        let local = Workspace(database: db)
        let service = RehearsalService(database: db)
        let today = Calendar.current.startOfDay(for: local.now)
        func day(_ offset: Int) -> Date { Planner().addingDays(offset, to: today) }
        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let host = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.workspace = local
            panel.alphaValue = 0
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(450))
            return panel
        }
        var older = Preferences()
        older.order.removeAll { $0 == .rehearsal }
        try db.save(older)
        local.reload()
        try expect(local.prefs.order.contains(.rehearsal), "Existing dashboard orders include Rehearsal")
        let welcome = try await host(RehearsalWidget().frame(width: 234, height: 200))
        defer { welcome.orderOut(nil) }
        try snapshot(welcome, "rehearsalWelcome")
        try await click(welcome, x: 117, y: 46)
        try expect(local.location.section == .rehearsalNew, "The empty Rehearsal widget starts card creation")
        welcome.orderOut(nil)
        local.go(.dashboard)
        let note = Note(title: "Hiddenanswer", body: "Aperturefixture contains Hiddenanswer in this passage.")
        try db.save(note)
        let passage = try RehearsalPassage(note, range: NSRange(location: 0, length: note.body.utf16.count))
        let blank = (passage.quote as NSString).range(of: "Hiddenanswer")
        let prompt = try RehearsalPrompt(deck: "Camera", passage: passage, blank: blank)
        guard let first = try service.save(prompt, now: day(-1)).after else { throw DaymarkError("Missing sample card.") }
        let proposal = try service.propose(RehearsalPrompt(deck: "Camera", question: "Proposed question",
                                                           answer: passage.quote, passage: passage), now: today)
        for i in 1...3 {
            try service.save(RehearsalPrompt(deck: "Words", question: "Question \(i)", answer: "Answer \(i)"),
                             now: today.addingTimeInterval(Double(i)))
        }
        let removed = Note(title: "Old brief", body: "The proof arrives tomorrow.")
        try db.save(removed)
        let old = try RehearsalPassage(removed, range: NSRange(location: 0, length: removed.body.utf16.count))
        try service.save(RehearsalPrompt(deck: "Camera", question: "When?", answer: "Tomorrow", passage: old))
        try db.delete(Note.self, id: removed.id)
        local.reload()
        local.saveRehearsalLimit(3, in: nil)
        local.saveRehearsalLimit(10, in: "Café")
        let reopened = Workspace(database: read)
        try expect(reopened.rehearsalCount(in: "Cafe\u{301}") == 10 && reopened.rehearsalCount(in: "Words") == 3,
                   "Deck limits survive relaunch and match canonical Unicode spelling")

        for width: CGFloat in [234, 300, 530, 950] {
            let widget = try await host(RehearsalWidget().frame(width: width, height: 200))
            defer { widget.orderOut(nil) }
            let chart: CGFloat = width >= 480 ? min(370, width * 0.46) : 0
            let left = width - (chart > 0 ? chart + 18 : 0)
            try await click(widget, x: 9, y: 184)
            try expect(local.location == Location(page: .rehearsal, section: .rehearsalScope(.due)),
                       "Rehearsal widget count opens eligible due cards at \(width)")
            try await click(widget, x: left - 42, y: 184)
            try expect(local.location.section == .rehearsalScope(.checkSource),
                       "Rehearsal widget separates broken sources at \(width)")
            try await click(widget, x: 55, y: 8)
            try expect(local.location.section == .rehearsalScope(.proposals),
                       "Rehearsal widget opens pending proposals at \(width)")
            if chart > 0 {
                try await click(widget, x: width - chart + chart * 1.5 / 7, y: 90)
                try expect(local.location.section == .rehearsalScope(.upcoming) && local.selectedDate == day(2),
                           "Rehearsal opens the exact zero-count future day at \(width)")
            }
            try await click(widget, x: 35, y: 105)
            try expect(local.location.section == .rehearsalStart && local.selection == first.id,
                       "Rehearsal starts with the earliest eligible card at \(width)")
        }

        func snapshot(_ panel: NSWindow, _ name: String) throws {
            guard let folder = ProcessInfo.processInfo.environment["DAYMARK_PREVIEW"], let content = panel.contentView else { return }
            content.layoutSubtreeIfNeeded()
            content.displayIfNeeded()
            guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return }
            content.cacheDisplay(in: content.bounds, to: bitmap)
            let data = bitmap.representation(using: .png, properties: [:])
            try data?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        }
        let page = try await host(RehearsalPage().frame(width: 520, height: 422))
        defer { page.orderOut(nil) }
        func saved() throws -> RehearsalCard? { try read.get(RehearsalCard.self, id: first.id) }
        try snapshot(page, "rehearsalQuestion")
        try await key(page, "2", code: 19, flags: [])
        try expect(try saved()?.reviews.isEmpty == true, "Numbers do not grade before reveal")
        try await key(page, "\r", code: 36, flags: [])
        try snapshot(page, "rehearsalAnswer")
        try await key(page, "1", code: 18, flags: [])
        try expect(try saved()?.reviews.last?.rating == .again && saved()?.due == day(1),
                   "Return reveals the question and one records Again for tomorrow")
        try await key(page, "z", code: 6, flags: [.option, .command])
        try expect(try saved() == first, "Undo rating restores the prior due day and removes its retry")
        try await key(page, "\r", code: 36, flags: [])
        try await key(page, "3", code: 20, flags: [])
        try expect(try saved()?.reviews.last?.rating == .easy && saved()?.due == day(3),
                   "An easy first rating advances to three days")
        try await key(page, "\u{1b}", code: 53, flags: [])
        try expect(local.location == Location(page: .rehearsal), "Escape ends the short session")
        page.orderOut(nil)

        local.location = Location(page: .rehearsal, section: .rehearsalLog(nil))
        let log = try await host(RehearsalPage().frame(width: 720, height: 620))
        defer { log.orderOut(nil) }
        try await click(log, x: 58, y: 484)
        try expect(local.selectedDate == day(-6), "Past practice chart opens the chosen day even at zero")
        try await click(log, x: 654, y: 484)
        try expect(local.selectedDate == today, "Study log returns to the recorded day")
        try snapshot(log, "rehearsalLog")
        try await click(log, x: 206, y: 311)
        try expect(local.selection == first.id, "A study log row opens the card that was rated")
        log.orderOut(nil)

        // Read-only AppKit selection traverses the same bindings as the note
        // reader and card editor. Do not use a pasteboard or a system event.
        func passageText(_ view: NSView?) -> NSTextView? {
            guard let view else { return nil }
            if let text = view as? NSTextView, text.isSelectable, !text.isEditable { return text }
            for child in view.subviews { if let found = passageText(child) { return found } }
            return nil
        }
        var fromNote: RehearsalCard?
        let picker = try await host(RehearsalEditor(RehearsalDraft(initialNote: note)) { fromNote = $0 })
        defer { picker.orderOut(nil) }
        guard let text = passageText(picker.contentView) else { throw DaymarkError("Expected the note text.") }
        let quote = "contains Hiddenanswer in this passage."
        text.setSelectedRange((text.string as NSString).range(of: quote))
        try await Task.sleep(for: .milliseconds(140))
        try await key(picker, "\r", code: 36, flags: [])
        guard let excerpt = passageText(picker.contentView) else { throw DaymarkError("Expected the selected passage.") }
        excerpt.setSelectedRange((excerpt.string as NSString).range(of: "Hiddenanswer"))
        try await Task.sleep(for: .milliseconds(140))
        try await key(picker, "s", code: 1, flags: .command)
        try expect(fromNote?.prompt.front == "contains _____ in this passage." && fromNote?.prompt.passage?.quote == quote,
                   "Two native selections bind the saved note passage and its exact blank")
        local.undoNotice()
        picker.orderOut(nil)

        var draft = RehearsalDraft(passage: passage)
        draft.blank = blank
        draft.deck = "New deck"
        var chosen: RehearsalCard?
        let editor = try await host(RehearsalEditor(draft) { chosen = $0 })
        defer { editor.orderOut(nil) }
        try await key(editor, "s", code: 1, flags: .command)
        try expect(chosen?.prompt.front == "Aperturefixture contains _____ in this passage." &&
                   chosen?.prompt.answer == "Hiddenanswer", "Command-S captures only the selected answer")
        local.undoNotice()
        editor.orderOut(nil)

        let approval = try await host(RehearsalEditor(RehearsalDraft(original: proposal)))
        defer { approval.orderOut(nil) }
        try expect(try read.get(RehearsalCard.self, id: proposal.id)?.pending == true, "Reviewing does not approve a proposal")
        try await key(approval, "s", code: 1, flags: .command)
        try expect(try read.get(RehearsalCard.self, id: proposal.id)?.pending == false, "Explicit approval enters the due queue")
        local.undoNotice()
        try expect(try read.get(RehearsalCard.self, id: proposal.id)?.pending == true, "Undo restores pending status")
        approval.orderOut(nil)

        let ready = try service.save(RehearsalPrompt(deck: "Alternate", question: "Second supported card", answer: "Yes", passage: passage), now: day(-1))
        guard let dueCard = ready.after else { throw DaymarkError("Expected a test card.") }
        local.reload()
        local.go(.rehearsal, id: dueCard.id, section: .rehearsalStart)
        let practice = try await host(RehearsalPage().frame(width: 690, height: 530))
        defer { practice.orderOut(nil) }
        for digit in ["1", "2", "2", "2"] {
            try await key(practice, "\r", code: 36, flags: [])
            try await key(practice, digit, code: digit == "1" ? 18 : 19, flags: [])
        }
        let attempts = try read.get(RehearsalCard.self, id: dueCard.id)?.reviews
        try expect(attempts?.map(\.retry) == [false, true] && attempts?.last?.due == day(1),
                   "A missed card returns after two intervening turns and stays due tomorrow")
        try snapshot(practice, "rehearsalSummary")
        try await key(practice, "\r", code: 36, flags: [])
        try expect(local.location == Location(page: .rehearsal), "Return closes the study summary")
        practice.orderOut(nil)

        let editable = try service.save(prompt, now: day(-2))
        guard let targeted = editable.after else { throw DaymarkError("Expected a linked test card.") }
        local.reload()
        local.go(.rehearsal, id: targeted.id, section: .rehearsalStart)
        let changed = try await host(RehearsalPage().frame(width: 660, height: 440))
        defer { changed.orderOut(nil) }
        var newVersion = note
        newVersion.body = "A new version of the source."
        try read.save(newVersion)
        try await key(changed, "\r", code: 36, flags: [])
        try await key(changed, "2", code: 19, flags: [])
        try expect(try read.get(RehearsalCard.self, id: targeted.id)?.reviews.isEmpty == true,
                   "A source change during practice prevents grading")
        changed.orderOut(nil)
        try read.save(note)
        try service.undo(editable)
        local.reload()

        local.prefs.disabled.insert(.library)
        local.prefs.hiddenWidgets.insert(.rehearsal)
        try expect(local.enabled(.rehearsal) && !local.prefs.widgets.contains(.rehearsal),
                   "Hiding Rehearsal's widget preserves the page")
        for term in ["Aperturefixture", "Hiddenanswer", "Aperturefixture"] {
            local.go(.dashboard)
            local.modal = .search
            let search = try await host(CommandPalette(initial: term))
            defer { search.orderOut(nil) }
            try await click(search, x: 110, y: firstSearchResultY(in: search, model: local))
            if term == "Aperturefixture" && local.enabled(.rehearsal) {
                try expect(local.page == .rehearsal && local.selection == first.id,
                           "Searching a question opens the exact card")
            } else {
                try expect(local.page != .rehearsal, "Search excludes hidden answers and disabled cards")
            }
            local.modal = nil
            if term == "Hiddenanswer" { local.prefs.disabled.insert(.rehearsal) }
        }
        var rejected = false
        do { _ = try local.editRehearsal({ try $0.remove(proposal) }, message: "Removed") }
        catch { rejected = true }
        try expect(try rejected && read.get(RehearsalCard.self, id: proposal.id) == proposal,
                   "Disabling Rehearsal blocks desktop writes and preserves all records")
    }
}
#endif
