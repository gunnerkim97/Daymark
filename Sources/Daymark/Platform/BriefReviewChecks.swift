#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

extension InteractionChecks {
    func briefReviewChecks(in output: URL? = nil) async throws {
        guard model.isPreview, NSApp.activationPolicy() == .accessory, window is SnapshotWindow, window.alphaValue == 0,
              window.frame.maxX < 0, window.frame.maxY < 0 else { throw DaymarkError("Use a hidden preview workspace.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("review.sqlite"))
        let local = Workspace(database: db)
        let service = local.briefService
        let desk = BriefDesk()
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

        for symbol in [ModuleID.briefReview.symbol, "character.cursor.ibeam", "text.badge.checkmark", "clock.badge.checkmark"] {
            try expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil,
                       "The \(symbol) symbol is available")
        }
        let board = BoardItem(.briefReview)
        try expect(local.prefs.sizes(board) == [.glance, .standard, .wide, .tall, .large],
                   "Check the brief offers all five card sizes")
        try expect(local.prefs.styles(board) == [.standard, .briefChecks] && !local.prefs.widgets.contains(.briefReview),
                   "A second view can be added without changing a new dashboard")
        try await render(BriefReviewWidget(glance: true).frame(width: 234, height: 56))
        // Wait for AppKit to install the very first view's click target.
        try await Task.sleep(for: .milliseconds(520))
        try await capture("empty")
        try await tap(98, 25)
        try expect(local.page == .briefReview && local.location.section == .briefNew, "Empty Glance opens a new brief")
        local.showBrief()
        let active: BriefReading
        if output == nil {
            active = try BriefReviewFixture.create(service, additional: false)
        } else {
            try await render(BriefReviewEditor(reading: nil))
            try await capture("create")
            try await tap(123, 96)
            guard let title = panel.firstResponder as? NSTextView, title.isFieldEditor else {
                throw DaymarkError("Expected the brief title field.")
            }
            try await replace(title, with: BriefReviewFixture.title)
            let fields = editors(panel.contentView).filter(\.isEditable)
            guard fields.count == 2 else { throw DaymarkError("Expected requirement and draft editors.") }
            try await replace(fields[0], with: BriefReviewFixture.criteria)
            try await replace(fields[1], with: BriefReviewFixture.text)
            try await capture("filled")
            try await key(panel, "\r", code: 36, flags: .command)
            guard let first = try db.all(BriefReview.self).first else { throw DaymarkError("No brief was created.") }
            try expect(first.title == BriefReviewFixture.title && first.requirements.count == 3 &&
                       first.draft.localText == BriefReviewFixture.text, "Command Return saves the three requests and the draft")
            let initial = try service.read(first.id)
            try expect(initial.counts == BriefCounts(linked: 0, checked: 0, missing: 3),
                       "Pasting text alone cannot link or verify the work")
            let caption = initial.rows[0].id
            let credit = initial.rows[1].id
            for (id, phrase) in [(caption, BriefReviewFixture.caption), (credit, BriefReviewFixture.credit)] {
                local.selectRequirement(id, in: first.id)
                let reading = try service.read(first.id)
                guard let row = reading.row(id) else { throw DaymarkError("Missing requirement.") }
                try await render(BriefReader(reading: reading, row: row).frame(width: width, height: height))
                guard let editor = editors(panel.contentView).first(where: { $0.string == BriefReviewFixture.text }),
                      !editor.isEditable, editor.isSelectable else { throw DaymarkError("Expected selectable draft text.") }
                let range = (editor.string as NSString).range(of: phrase)
                try await key(panel, "l", code: 37, flags: [.command, .option])
                try expect(panel.firstResponder === editor, "A keyboard shortcut focuses the draft")
                editor.setSelectedRange(NSRange(location: range.location, length: 0))
                for _ in phrase { editor.moveForwardAndModifySelection(nil) }
                try await Task.sleep(for: .milliseconds(280))
                try expect(editor.selectedRange() == range, "Keyboard selection preserves the exact occurrence")
                try await capture(id == caption ? "caption" : "credit")
                try await key(panel, "\r", code: 36, flags: .command)
                let saved = try service.read(first.id)
                try expect(saved.row(id)?.passage?.range == range && saved.row(id)?.check == nil,
                           "Command Return links the selected range without checking it")
                if id == caption {
                    try await render(BriefReader(reading: saved, row: saved.rows[0]).frame(width: width, height: height))
                    try await key(panel, "\r", code: 36, flags: .command)
                    guard let pending = desk.sheet, case .check(let target) = pending.form, target == id else {
                        throw DaymarkError("Expected the personal check dialog.")
                    }
                    try await render(BriefReviewForm(item: pending))
                    try await capture("verify")
                    try await key(panel, "\r", code: 36, flags: .command)
                    let verified = try service.read(first.id)
                    try expect(verified.counts.checked == 1 && verified.row(id)?.check != nil,
                               "A separate personal check applies to the current caption")
                }
            }
            active = try service.read(first.id)
        }
        local.reload()
        let brief = active.id
        let ids = active.rows.map(\.id)
        try expect(active.counts == BriefCounts(linked: 2, checked: 1, missing: 1),
                   "The portrait brief shows two linked, one checked and one missing")
        let primary = BoardItem(.briefReview)
        let widths: [CGFloat] = output == nil ? [530] : [234, 300, 530, 950]
        for w in widths {
            try await render(BriefReviewWidget().frame(width: w, height: 200))
            try await capture("widget-\(Int(w))")
            local.go(.dashboard)
            try await tap(44, 17)
            try expect(local.location == Location(page: .briefReview, section: .briefRows(.missing, nil)),
                       "Missing opens the exact workspace filter at \(Int(w)) points")
            if output != nil {
                for (i, filter) in BriefFilter.metrics.enumerated() {
                    let x = w < 370 ? CGFloat(i) * w / 3 + 20 : w - CGFloat(2 - i) * 59 - 18
                    try await tap(x, w < 370 ? 95 : 83)
                    try expect(local.location == Location(page: .briefReview, id: brief, section: .briefRows(filter, nil)),
                               "The \(filter.label) column selects the exact brief subset at \(Int(w)) points")
                }
            }
            try await render(BriefReviewWidget(awaiting: true).frame(width: w, height: 200))
            try await tap(40, 17)
            try expect(local.location == Location(page: .briefReview, section: .briefRows(.awaiting, nil)),
                       "Ready to check opens only unchecked links at \(Int(w)) points")
            try await tap(55, 67)
            try expect(local.location == Location(page: .briefReview, id: brief, section: .briefSelection(ids[1])),
                       "The row leads to the credit passage at \(Int(w)) points")
        }
        if output != nil {
            for (size, w) in [(WidgetSize.tall, CGFloat(234)), (.large, 530)] {
                local.go(.dashboard)
                try await render(WidgetBody(item: primary, style: .standard, size: size).frame(width: w))
                try await capture(size.rawValue)
                try await tap(53, size.bodyHeight - 134)
                try expect(local.location.section == .briefSelection(ids[1]), "Paired \(size.rawValue) opens the exact credit")
            }
            local.go(.dashboard)
            try await render(BriefReviewWidget(glance: true).frame(width: 234, height: 56))
            try await tap(98, 29)
            try expect(local.location.section == .briefRows(.missing, nil), "Glance opens the missing list")
            try await render(BriefReviewWidget(glance: true, awaiting: true).frame(width: 234, height: 56))
            try await tap(98, 29)
            try expect(local.location.section == .briefRows(.awaiting, nil), "Companion Glance opens unchecked links")
            local.showBrief(brief)
            try await render(BriefReviewDetail(reading: active).frame(width: width, height: height))
            try await capture("detail")
            for (i, filter) in BriefFilter.metrics.enumerated() {
                try await tap(width * (CGFloat(i) + 0.5) / 3, 106)
                try expect(local.location.section == .briefRows(filter, nil), "The detail \(filter.label) count opens its own rows")
            }
            local.go(.briefReview, id: brief, section: .briefOutside)
            try await render(BriefOutside(reading: active).frame(width: width, height: height))
            try await capture("outside")
            try expect(active.uncovered().first?.text == BriefReviewFixture.promise,
                       "Reverse review isolates the extra Friday promise")
            try await tap(width - 90, 190)
            guard let pending = desk.sheet, case .adopt(let range) = pending.form else {
                throw DaymarkError("Expected a requirement for the uncovered passage.")
            }
            try expect(range == (BriefReviewFixture.text as NSString).range(of: BriefReviewFixture.promise),
                       "The action keeps the exact extra wording selected")
            desk.sheet = nil
            try await render(BriefSharing(reading: active))
            try await capture("share")
            let frame = panel.contentView?.bounds.size ?? .zero
            try await tap(frame.width - 75, frame.height - 33)
            try expect(try service.sharedCounts() == active.counts, "Count sharing exposes only the reviewed snapshot")
            guard let grant = local.briefGrant else { throw DaymarkError("Missing count permission.") }
            try await render(BriefGrantBanner(grant: grant).frame(width: width, height: 85))
            try await tap(width - 56, 41)
            try expect(try db.all(BriefAccess.self).isEmpty, "Revocation removes the permission")
            try await render(BriefReviewEditor(reading: active))
            guard let field = editors(panel.contentView).first(where: { $0.isEditable }) else {
                throw DaymarkError("Missing local draft editor.")
            }
            let replacement = BriefReviewFixture.text.replacingOccurrences(of: BriefReviewFixture.caption, with: "바닷가에서 보낸 하루")
            try await replace(field, with: replacement)
            try await key(panel, "\r", code: 36, flags: .command)
            try await capture("revision")
            try expect(try service.read(brief) == active, "Reviewing a revision changes no records")
            try await key(panel, "\r", code: 36, flags: .command)
            let changed = try service.read(brief)
            try expect(changed.review.draftNumber == 2 && changed.counts == BriefCounts(linked: 1, checked: 0, missing: 2),
                       "Correction reopens the caption and preserves the untouched credit link")
            let reopened = BriefReviewService(database: try Database(url: db.url))
            try expect(try reopened.read(brief) == changed, "Reopening the workspace preserves draft and review state")
        }
        if output != nil {
            let manuscriptSection = ManuscriptSection(title: "Proof", body: "Gallery proof for collectors")
            let manuscript = try Manuscript(draft: ManuscriptDraft(title: "Gallery", sections: [manuscriptSection]))
            try db.save(manuscript)
            let linkedDraft = BriefDraft.section(BriefSource(manuscript, section: manuscriptSection.id))
            let check = try BriefReview(title: "Printed page", draft: linkedDraft, requirements: BriefReview.expand("Proof"))
            var linked = try service.create(check)
            linked = try service.revise(linked, .link(linked.rows[0].id, range: NSRange(location: 0, length: 7)))
            local.reload()
            local.showBrief(linked.id)
            try await render(BriefReviewPage().frame(width: width, height: height))
            try await capture("writing")
            try expect(local.briefReading(linked.id)?.counts.linked == 1, "An authorized saved section supplies current text")
            local.prefs.disabled.insert(.writing)
            try await capture("withdrawn")
            try expect(local.briefReading(linked.id)?.text == nil && local.briefReading(linked.id)?.counts.missing == 1,
                       "Disabling Writing room hides the section and removes it from linked counts")
            local.prefs.disabled.remove(.writing)
            try await capture("available")
            let revised = try Manuscript(id: manuscript.id, draft: manuscript.draft)
            try db.save(revised)
            local.reload()
            try await capture("source-change")
            try expect(local.briefReading(linked.id)?.status == .changed,
                       "Another saved revision hides the previous section even when wording matches")

            let memory = MemoryService(database: db)
            var policy = MemoryPolicy()
            policy.enabled = true
            policy.providers = [.projects, .statements]
            policy.embedding = .init(provider: .off)
            let project = Project(name: "Aperture studio")
            try db.save(project)
            try memory.configure(policy)
            let details = "Proof by Mina Park"
            let source = try MemoryEntry(subject: "River folio", predicate: "has owner", object: "Mina Park",
                                         category: .decision, details: details, projectID: project.id)
            try memory.add(source)
            let request = BriefRequirement(text: "River folio")
            let index = try service.create(BriefReview(title: "Book cover", draft: .written(details), requirements: [request]))
            local.reload()
            let ready = try await waitFor { !local.memoryShelf.updating && local.memoryShelf.overview != nil }
            try expect(ready, "Local Memory published the project before search")
            var highlighted: NSRange?
            let lookup = BriefEvidencePanel(shelf: local.memoryShelf, reading: index, item: request, project: project.id) {
                highlighted = $0
            }
            try await render(lookup.frame(width: 484).padding(10))
            try await capture("lookup")
            guard let content = panel.contentView else { throw DaymarkError("Expected a Memory panel.") }
            let initialHeight = content.fittingSize.height
            try await key(panel, "f", code: 3, flags: [.option, .command])
            // While retrieval runs, the last button is Stop. Wait for the
            // evidence card to expand before clicking its Select action.
            let appeared = try await waitFor { content.fittingSize.height > initialHeight + 100 }
            panel.setContentSize(content.fittingSize)
            panel.setFrameOrigin(NSPoint(x: -13_600, y: -13_600))
            try await capture("matches")
            try expect(appeared, "A project search displays the matching evidence card")
            try await tap(89, content.bounds.height - 36)
            let selected = try await waitFor { highlighted != nil }
            try expect(selected && highlighted == NSRange(details.startIndex..., in: details),
                       "Select in draft rechecks the chosen project and highlights existing wording")
            try expect(try service.read(index.id).counts.missing == 1 && memory.receipts().isEmpty,
                       "A Memory suggestion creates no link, check or retrieval receipt")
            highlighted = nil
            try db.delete(MemoryEntry.self, id: source.id)
            local.reload()
            // A retry notice may replace the card when the source is removed.
            let hidden = try await waitFor { content.fittingSize.height < initialHeight + 90 }
            try await capture("expired")
            try expect(hidden && highlighted == nil, "Removing the source hides the previous selection action")
        }
        local.prefs.disabled.insert(.briefReview)
        try expect(!local.prefs.available(board) && local.briefReading(brief) == nil && local.briefInputs.records.isEmpty,
                   "Switching off Check the brief hides both widget views and records")
        local.prefs.disabled.remove(.briefReview)
        try expect(local.briefReading(brief) != nil, "Enabling it again reveals the saved work")
    }
}
#endif
