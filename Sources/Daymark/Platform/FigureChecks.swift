#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

extension InteractionChecks {
    func figureChecks(in output: URL? = nil) async throws {
        guard model.isPreview, NSApp.activationPolicy() == .accessory, window is SnapshotWindow, window.alphaValue == 0,
              window.frame.maxX < 0, window.frame.maxY < 0 else { throw DaymarkError("Use a hidden preview workspace.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("review.sqlite"))
        let local = Workspace(database: db)
        let service = local.figureService
        let desk = local.figureDesk
        let narrow = ProcessInfo.processInfo.environment["DAYMARK_LONG"] == "1"
        let width: CGFloat = narrow ? 522 : 890
        let height: CGFloat = narrow ? 676 : 846
        let panel = SnapshotWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.workspace = local
        panel.alphaValue = 0
        defer { panel.orderOut(nil) }

        func render<V: View>(_ view: V, _ size: NSSize = .zero) async throws {
            let content = view.environmentObject(local).environmentObject(desk)
                .environment(\.narrowPage, narrow).foregroundStyle(.ink).tint(.brand).background(.canvas)
            let root = NSHostingView(rootView: content)
            let size = size == .zero ? root.fittingSize : size
            panel.contentView = root
            panel.setContentSize(size)
            panel.setFrameOrigin(NSPoint(x: -13_600, y: -13_600))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(540))
        }
        func capture(_ name: String) async throws {
            guard let output else { return }
            try await Task.sleep(for: .milliseconds(390))
            guard panel.alphaValue == 0, panel.frame.maxX < 0, panel.frame.maxY < 0,
                  let view = panel.contentView else { throw DaymarkError("Use an invisible window.") }
            view.layoutSubtreeIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                throw DaymarkError("Could not create the review snapshot.")
            }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent(name + ".png"))
        }
        func waitFor(_ condition: () -> Bool) async throws -> Bool {
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: .seconds(15))
            while !condition() {
                if clock.now >= deadline { return false }
                try await Task.sleep(for: .milliseconds(100))
            }
            return true
        }
        func tap(_ x: CGFloat, _ top: CGFloat) async throws {
            try await click(panel, x: x, y: (panel.contentView?.bounds.height ?? 0) - top)
        }
        func editors(_ parent: NSView?) -> [NSTextView] {
            guard let parent else { return [] }
            if let editor = parent as? NSTextView, !editor.isFieldEditor { return [editor] }
            return parent.subviews.flatMap { editors($0) }
        }
        func replace(_ editor: NSTextView, with text: String) async throws {
            _ = panel.makeFirstResponder(editor)
            editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            try await Task.sleep(for: .milliseconds(210))
        }

        for symbol in [ModuleID.figures.symbol, "link.badge.plus", "notequal", "character.book.closed"] {
            try expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil,
                       "The \(symbol) symbol is available")
        }
        let board = BoardItem(.figures)
        try expect(local.prefs.sizes(board) == [.glance, .standard, .wide, .tall, .large],
                   "All five Bilingual figures widget sizes are offered")
        try expect(local.prefs.styles(board) == [.standard, .figureQueue] && !local.prefs.widgets.contains(.figures),
                   "The queue can be added without changing a new dashboard")
        try await render(FigureWidget(glance: true).frame(width: 234, height: 56))
        try await capture("empty")
        try await tap(97, 25)
        try expect(local.page == .figures && local.location.section == .figureNew, "Empty Glance opens a new comparison")
        local.openFigures()
        try await render(FigureEditor(current: nil, sample: true))
        let fields = editors(panel.contentView).filter(\.isEditable)
        guard let draft = fields.first(where: { $0.string.hasPrefix("First") }), fields.count == 2 else {
            throw DaymarkError("Expected two editable passages.")
        }
        let edited = "First printing 2,500 copies\nReprint 3,000 copies\nShelf width 800 mm\nFlyer 4 sheets"
        try await key(panel, "2", code: 19, flags: [.command, .option])
        try expect(panel.firstResponder === draft, "Keyboard focuses the draft editor")
        try await replace(draft, with: edited)
        try await capture("editor")
        try await key(panel, "\r", code: 36, flags: .command)
        guard try await waitFor({ desk.active != nil }), let value = desk.active else {
            throw DaymarkError("Command Return did not compare passages.")
        }
        try expect(value.draft.text == edited && value.counts.unmatched == 1 && value.counts.manual == 2,
                   "Command Return compares exactly the edited passages and leaves count translations unapproved")
        try expect(try db.all(FigureReview.self).isEmpty, "Comparison is private in memory until Save")
        try await render(FigureUnitChoices(value: value))
        try await capture("units")
        try await tap(45, 137)
        try await tap(435, 329)
        guard let approved = desk.active, approved.counts.different == 1 else {
            throw DaymarkError("Expected an explicit unit approval and the planted error.")
        }
        try expect(approved.counts.checked == 0 && approved.rows[0].result == .different(.copies, shortBy: true, difference: 22_500),
                   "Unit approval exposes a shortfall of 22,500 without accepting a pairing")
        try await render(FigureDetail(value: approved, stale: false, remove: {}).frame(width: width, height: height))
        try await capture("detail")
        try await key(panel, "\r", code: 36, flags: .command)
        try expect(desk.selected == approved.rows[0].id, "Keyboard opens the first occurrence")
        try await capture("reader")
        try await key(panel, "\u{f701}", code: 125, flags: [.option, .command])
        try expect(desk.selected == approved.rows[1].id, "Keyboard moves to the next occurrence")
        try await key(panel, "\r", code: 36, flags: .command)
        guard let checked = desk.active, checked.rows[1].checked else { throw DaymarkError("Expected a confirmed reprint.") }
        try expect(checked.counts.checked == 1, "Only the chosen reprint was confirmed")
        let first = checked.rows[0]
        guard let item = first.draft else { throw DaymarkError("Expected a draft figure.") }
        try await render(FigureCorrection(value: checked, row: first, item: item))
        try await capture("correction")
        try await tap(136, 253)
        guard let replacement = panel.firstResponder as? NSTextView, replacement.isFieldEditor else {
            throw DaymarkError("Expected the correction field.")
        }
        try await replace(replacement, with: "25,000 copies")
        try await tap(413, 401)
        guard try await waitFor({ desk.active?.rows[0].result == .same }), let corrected = desk.active else {
            throw DaymarkError("Expected rechecked values.")
        }
        try expect(corrected.rows[1].checked && !corrected.rows[0].checked && corrected.counts.unmatched == 1,
                   "Correcting one number preserves an independent checked reprint and one unpaired figure")
        try await render(FigureDetail(value: corrected, stale: false, remove: {}).frame(width: width, height: height))
        try await key(panel, "s", code: 1, flags: .command)
        let saved = try FigureService(database: Database(url: db.url)).load(corrected.review.id)
        try expect(saved.review == corrected.review && !desk.dirty, "Save survives reopening the workspace")
        try await render(FigurePairPicker(value: saved, row: saved.rows[0]))
        try await capture("pair")
        guard let picker = editors(panel.contentView).first(where: { $0.string == saved.draft.text }) else {
            throw DaymarkError("Expected a selectable draft.")
        }
        picker.setSelectedRange((picker.string as NSString).range(of: "Shelf width 800 mm"))
        try await Task.sleep(for: .milliseconds(230))
        try await capture("selection")
        try await tap(narrow ? 451 : 578, narrow ? 420 : 448)
        try expect(desk.selected == .init(original: 0, draft: 2) && desk.active?.rows[0].result == .unitMismatch,
                   "A clause selection maps an exact occurrence without equating unrelated units")
        desk.clear()
        local.go(.dashboard)
        try await render(FigureWidget(glance: true).frame(width: 234, height: 56))
        try await capture("glance")
        try await tap(95, 26)
        let route = PageSection.figureAt(saved.rows[0].id, saved.review.revision, .pending)
        try expect(local.selection == saved.review.id && local.location.section == route,
                   "Saved Glance opens the exact first pending row")
        await desk.follow(local.location, in: local)
        try expect(desk.selected == saved.rows[0].id && desk.filter == .pending, "The destination selects the saved revision")
        try await render(FigureWidget().frame(width: 234, height: 214))
        try await capture("compact")
        try await tap(41, 87)
        try expect(local.selection == saved.review.id && local.location.section == .figureRows(.unmatched),
                   "The unpaired column opens that review's matching filter")
        try await render(FigureWidget(queue: true).frame(width: 234, height: 214))
        try await capture("queue")
        try await tap(71, 111)
        try expect(local.selection == saved.review.id &&
                   local.location.section == .figureAt(saved.rows[2].id, saved.review.revision, .pending),
                   "The queue opens the exact second pending occurrence")
        let updated = try saved.check(saved.rows[2].id)
        try service.save(updated, replacing: saved.review)
        local.reload()
        await desk.follow(local.location, in: local)
        try expect(desk.selected == nil && desk.notice != nil, "An old route cannot select a row in a changed review")
        local.prefs.disabled.insert(.figures)
        try expect(!local.prefs.available(board) && desk.active == nil, "Disabling removes both widgets and clears the editor")
        local.prefs.disabled.remove(.figures)
        try expect(try service.load(saved.review.id).review == updated.review, "Enabling again shows saved work")
    }
}
#endif
