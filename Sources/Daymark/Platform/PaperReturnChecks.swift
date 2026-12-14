#if DEBUG
import AppKit
import DaymarkCore
import PDFKit
import SwiftUI

extension InteractionChecks {
    func paperReturnChecks() async throws {
        guard model.isPreview, window is SnapshotWindow, window.alphaValue == 0,
              window.frame.maxX < 0, window.frame.maxY < 0 else {
            throw DaymarkError("Paper return checks require a hidden, isolated preview.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = try Database(url: folder.appendingPathComponent("checklist.sqlite"))
        let local = Workspace(database: database)
        let service = local.paperService

        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let content = view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas)
            let root = NSHostingView(rootView: content)
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: root.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.alphaValue = 0
            panel.isReleasedWhenClosed = false
            panel.workspace = local
            panel.contentView = root
            panel.setFrameOrigin(NSPoint(x: -14_800, y: -14_800))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(360))
            return panel
        }

        func record(_ panel: SnapshotWindow, _ name: String) throws {
            guard ProcessInfo.processInfo.environment["DAYMARK_PAPER_RETURN_CHECKS"] == "1",
                  let path = ProcessInfo.processInfo.environment["DAYMARK_PREVIEW"],
                  let content = panel.contentView, panel.alphaValue == 0, panel.frame.maxX < 0 else { return }
            content.layoutSubtreeIfNeeded()
            guard let image = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
                throw DaymarkError("Could not capture a Paper return interaction.")
            }
            content.cacheDisplay(in: content.bounds, to: image)
            let uri = URL(fileURLWithPath: path).appendingPathComponent(name + ".png")
            try image.representation(using: .png, properties: [:])?.write(to: uri)
        }

        // The alignment pad, unlike a tracking NSButton, handles both
        // halves of this click directly in its own hidden window.
        func tap(_ panel: SnapshotWindow, point: CGPoint) async throws {
            guard panel.frame.maxX < 0, panel.frame.maxY < 0, panel.alphaValue == 0 else {
                throw DaymarkError("Use a hidden alignment fixture.")
            }
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else {
                    throw DaymarkError("Couldn’t create a target tap.")
                }
                panel.sendEvent(event)
                try await Task.sleep(for: .milliseconds(90))
            }
        }

        func wait(_ flow: PaperReturnSession) async throws {
            for _ in 0..<140 {
                if flow.phase != .reading { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            throw DaymarkError("Timed out waiting for the private scan fixture.")
        }

        let board = BoardItem(.paperReturn)
        try expect(local.prefs.sizes(board) == [.glance, .standard, .wide, .tall, .large], "Paper return offers five widget sizes")
        try expect(!local.prefs.widgets.contains(.paperReturn), "A new workspace keeps its original starter cards")
        let empty = try await host(PaperReturnWidget(glance: true).frame(width: 234, height: 56))
        try await click(empty, x: 117, y: 28)
        try expect(local.page == .paperReturn && local.location.section == .newPaper, "Empty Glance opens the task chooser")
        empty.orderOut(nil)
        local.go(.dashboard)
        try PaperReturnFixture.install(local, long: false)
        guard let page = local.paperPages.first, let proof = try service.review(page.id).printable,
              let previous = local.paperPages.first(where: { !$0.batches.isEmpty }),
              let batch = previous.batches.first else { throw DaymarkError("Missing paper fixtures.") }
        let original = try database.all(WorkItem.self)
        for width: CGFloat in [234, 300, 530, 950] {
            let panel = try await host(PaperReturnWidget().frame(width: width, height: 200))
            try await click(panel, x: 34, y: 181)
            try expect(local.page == .paperReturn && local.location.section == .paperPending, "Waiting total opens its filter at \(Int(width)) pt")
            try await click(panel, x: 65, y: 132)
            try expect(local.page == .paperReturn && local.selection == page.id, "Checklist row opens the exact page at \(Int(width)) pt")
            panel.orderOut(nil)
            local.go(.dashboard)
            let receipts = try await host(PaperReturnWidget(history: true).frame(width: width, height: 200))
            try await click(receipts, x: 45, y: 181)
            try expect(local.page == .paperReturn && local.location.section == .paperConfirmed, "Confirmed total opens its filter at \(Int(width)) pt")
            try await click(receipts, x: 68, y: 129)
            try expect(local.selection == previous.id && local.location.section == .paperBatch(batch.id), "Paper receipt opens the exact group at \(Int(width)) pt")
            receipts.orderOut(nil)
            local.go(.dashboard)
        }
        let large = try await host(WidgetBody(item: board, style: .standard, size: .large).frame(width: 530))
        try await click(large, x: 63, y: 132)
        try expect(local.location.section == .paperBatch(batch.id), "Large paper widget opens a confirmation group")
        large.orderOut(nil)
        let tall = try await host(WidgetBody(item: board, style: .paperReceipts, size: .tall).frame(width: 234))
        try await click(tall, x: 65, y: 132)
        try expect(local.selection == page.id && local.location.section == .main, "Tall paper widget swaps its views")
        tall.orderOut(nil)
        let glance = try await host(PaperReturnWidget(glance: true, history: true).frame(width: 234, height: 56))
        try await click(glance, x: 117, y: 28)
        try expect(local.location.section == .paperConfirmed, "Glance confirmation total opens its matching filter")
        glance.orderOut(nil)
        local.go(.dashboard)
        local.prefs.disabled.insert(.tasks)
        try expect(local.paperPages.isEmpty && local.prefs.styles(board) == [.standard], "Disabled Tasks hides paper details")
        local.prefs.disabled.remove(.tasks)
        local.prefs.disabled.insert(.paperReturn)
        try expect(!local.prefs.available(board) && local.paperPages.isEmpty, "Disabled Paper return retains data and removes both cards")
        local.prefs.disabled.remove(.paperReturn)
        try expect(local.paperPages.count == 4, "Turning Paper return back on reveals the four saved pages")

        // Click the same command as Tasks → Edit in an isolated panel.
        // Avoid opening the live menu bar or a system print sheet.
        let pair = [proof.page.slots[1], proof.page.slots[0]].compactMap { slot in
            original.first { $0.id == slot.id }
        }
        let ids = Set(pair.map(\.id))
        var choice: PaperReturnSelection?
        let command = try await host(PaperReturnAction(rows: pair, selected: ids) { choice = $0 }
            .frame(width: 248, height: 48))
        try await click(command, x: 112, y: 23)
        command.orderOut(nil)
        guard let choice else { throw DaymarkError("Tasks did not hand off its selection.") }
        try expect(choice.tasks == pair && local.paperPages.count == 4, "Edit hands off the exact tasks in display order without saving")
        let ordered = try await host(PaperReturnComposer(day: choice.day, initial: choice.tasks))
        try record(ordered, "selected")
        try await key(ordered, "\r", code: 36, flags: [])
        try await Task.sleep(for: .milliseconds(420))
        try record(ordered, "selectedPreview")
        try await click(ordered, x: 465, y: 23)
        guard let pageFromTasks = local.paperPages.first, pageFromTasks.slots.map(\.id) == pair.map(\.id) else {
            throw DaymarkError("Expected two rows in display order from Tasks.")
        }
        try expect(local.paperPages.count == 5, "Keep page after a Tasks shortcut preserves order")
        ordered.orderOut(nil)
        try service.remove(service.review(pageFromTasks.id))
        local.reload()
        try expect((try? local.preparePaperSelection(pair, selected: ids.union([UUID()]))) == nil,
                   "Hidden rows can’t join a paper selection")
        try expect((try? local.preparePaperSelection([pair[0], pair[0]], selected: ids)) == nil,
                   "Duplicate rows cannot replace a selected task")
        try expect((try? local.preparePaperSelection(pair, selected: [pair[0].id, UUID()])) == nil,
                   "Unrelated IDs cannot substitute for a visible selection")
        for module in [ModuleID.tasks, .paperReturn] {
            local.prefs.disabled.insert(module)
            try expect((try? local.preparePaperSelection(pair, selected: ids)) == nil, "Disabled \(module.title) blocks a pending handoff")
            local.prefs.disabled.remove(module)
        }
        var revised = WorkItem(title: "Check the welcome sign")
        try database.storeTask(revised)
        local.reload()
        let saved = revised
        revised.title = "Check the new welcome sign"
        let editor = try Database(url: database.url)
        try editor.storeTask(revised)
        try expect((try? local.preparePaperSelection([saved], selected: [saved.id])) == nil,
                   "A second client’s revision blocks the shortcut before the chooser opens")
        revised.tags = ["비공개"]
        try editor.storeTask(revised)
        try expect((try? local.preparePaperSelection([revised], selected: [revised.id])) == nil,
                   "Private selections do not travel into the composer")
        revised.tags.removeAll()
        try editor.storeTask(revised)
        local.reload()
        let solo = try service.keep(service.proof(day: Date(), stock: .a4, tasks: [revised]))
        local.reload()
        let detail = try await host(PaperReturnDetail(id: solo.page.id, form: { _ in }, scan: {})
            .frame(width: 535, height: 385))
        try record(detail, "single")
        try await click(detail, x: 105, y: 212)
        guard case .task(let opened, let isNew, _) = local.modal else { throw DaymarkError("Expected the checklist’s exact task.") }
        try expect(opened.id == saved.id && !isNew, "A row opens its exact task")
        local.modal = nil
        try editor.delete(WorkItem.self, id: saved.id)
        try await click(detail, x: 105, y: 212)
        try expect(local.modal == nil, "A deleted task never opens from a stale row")
        try record(detail, "taskDeleted")
        try service.remove(solo)
        local.reload()
        try await Task.sleep(for: .milliseconds(200))
        try record(detail, "pageDeleted")
        detail.orderOut(nil)

        let url = folder.appendingPathComponent("scan.png")
        for stock in PaperChecklist.Stock.allCases {
            let alternate = try service.proof(day: Date(), stock: stock,
                                              tasks: Array(original.filter { !$0.isDone }.prefix(12)))
            let doc = try PaperReturnDocument(alternate)
            guard let pdf = PDFDocument(data: doc.bytes), pdf.pageCount == 1, let visible = pdf.string else {
                throw DaymarkError("Missing PDF text.")
            }
            try expect(visible.contains(alternate.page.label) && !visible.contains("PRIVATE_NOTE") &&
                       !alternate.page.slots.contains(where: { visible.contains($0.id.uuidString) }),
                       "\(stock.rawValue) prints the visible page code without task notes or IDs")
            let doubled = NSMutableData()
            var pageBounds = CGRect(origin: .zero, size: stock.points)
            guard let consumer = CGDataConsumer(data: doubled),
                  let output = CGContext(consumer: consumer, mediaBox: &pageBounds, nil) else {
                throw DaymarkError("Missing two-page PDF fixture.")
            }
            for _ in 0..<2 {
                output.beginPDFPage(nil)
                output.fill(CGRect(x: 25, y: 25, width: 20, height: 20))
                output.endPDFPage()
            }
            output.closePDF()
            try expect(PDFDocument(data: doubled as Data)?.pageCount == 2 &&
                       (try? PaperReturnFile.decode(doubled as Data)) == nil, "Reject a two-page \(stock.rawValue) scan")
            let blank = try PaperReturnFile.decode(doc.bytes).read()
            try expect(blank.layout == alternate.page.layout && blank.count(.blank) == 12, "Blank \(stock.rawValue) PDF round-trips twelve rows")
            let image = try PaperReturnMarking.marked(alternate)
            guard let drawn = PaperReturnFile.bitmap(image.pixels, width: image.width, height: image.height),
                  let jpeg = NSBitmapImageRep(cgImage: drawn).representation(using: .jpeg, properties: [.compressionFactor: 0.69]) else {
                throw DaymarkError("No JPEG fixture")
            }
            let marked = try PaperReturnFile.decode(jpeg).read()
            try expect(marked.layout == alternate.page.layout && marked.count(.marked) == 4 && marked.count(.uncertain) == 4 &&
                       marked.count(.blank) == 4, "Compressed \(stock.rawValue) image recognizes checks and uncertain marks")
        }
        let image = try PaperReturnMarking.marked(proof)
        guard let bitmap = PaperReturnFile.bitmap(image.pixels, width: image.width, height: image.height),
              let data = NSBitmapImageRep(cgImage: bitmap).representation(using: .png, properties: [:]) else {
            throw DaymarkError("No PNG fixture")
        }
        try data.write(to: url)
        let wrong = PaperReturnSession(file: url, expected: previous.id)
        wrong.start(local)
        try await wait(wrong)
        try expect(wrong.phase == .unavailable && wrong.image == nil, "A scan can’t be redirected to a different page")
        let link = folder.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        let rejected = (try? PaperReturnFile.read(link)) == nil
        try expect(rejected, "Reject a symbolic link in place of a scan")
        let bad = (try? PaperReturnFile.decode(Data("unrelated".utf8))) == nil
        try expect(bad, "Reject an unrelated file without reading a page")
        let adjustment = PaperReturnSession(align: image, review: try service.review(page.id), model: local)
        let manual = try await host(PaperReturnContent(session: adjustment))
        try record(manual, "alignment")
        for point in [CGPoint(x: 59, y: 380), CGPoint(x: 268, y: 380),
                      CGPoint(x: 268, y: 95), CGPoint(x: 59, y: 95)] {
            if point == CGPoint(x: 59, y: 95) {
                try await fixtureDrag(manual, from: CGPoint(x: 65, y: 95), to: point)
            } else {
                try await tap(manual, point: point)
            }
            try await click(manual, x: 357, y: 129)
            if point == CGPoint(x: 59, y: 380) { try record(manual, "firstTarget") }
        }
        try record(manual, "targets")
        try await click(manual, x: 489, y: 129)
        try record(manual, "aligned")
        try expect(adjustment.phase == .choose && adjustment.selected.isEmpty && adjustment.alignment == nil,
                   "Manual taps and a drag still verify page and row codes and leave all rows unselected")
        manual.orderOut(nil)
        adjustment.stop()

        let flow = PaperReturnSession(file: url, expected: nil)
        let panel = try await host(PaperReturnContent(session: flow))
        try await wait(flow)
        try await Task.sleep(for: .milliseconds(200))
        try record(panel, "choose")
        try expect(flow.review?.page.id == page.id && flow.phase == .choose && flow.selected.isEmpty, "A dropped page resolves its token without preselection")
        try expect(flow.alignment == nil && flow.image?.boxes.count == 5, "Release full scan after matching the five boxes")
        try await click(panel, x: 502, y: 310)
        try await click(panel, x: 502, y: 237)
        try await click(panel, x: 502, y: 164)
        try record(panel, "pick")
        try expect(flow.selected == Set(page.slots.prefix(2).map(\.id)), "Only chosen marks enter the group and a blank cannot enter")
        try expect(try database.all(WorkItem.self) == original, "Choosing an uncertain mark leaves every task unchanged")
        try await key(panel, "\r", code: 36, flags: [])
        try record(panel, "confirm")
        try expect(flow.phase == .confirm && flow.plan?.actions.compactMap(\.next).count == 1, "Return previews the one generated repeat")
        try await key(panel, "\u{1b}", code: 53, flags: [])
        try expect(flow.phase == .choose && flow.plan == nil, "Escape leaves the confirmation without changing tasks")
        try await click(panel, x: 462, y: 24)
        try expect(flow.phase == .confirm, "Click Review to inspect the same two selected tasks")
        try await key(panel, "\r", code: 36, flags: [.command])
        try record(panel, "completed")
        try expect(flow.phase == .finished && flow.latestBatch?.changes.count == 2, "Command-Return confirms only that group")
        try expect(try database.all(WorkItem.self).count == original.count + 1, "Completion created exactly one new occurrence")
        try await click(panel, x: 52, y: 24)
        try expect(flow.phase == .choose && flow.selected.isEmpty, "Undo clears approval and returns to the box list")
        let restored = try database.all(WorkItem.self)
        try expect(Set(restored.map(\.id)) == Set(original.map(\.id)) && restored.allSatisfy(original.contains), "Undo restores every task and removes the repeat")
        try await click(panel, x: 502, y: 310)
        try await click(panel, x: 462, y: 24)
        let other = try Database(url: database.url)
        try other.delete(WorkItem.self, id: page.slots[0].id)
        local.reload()
        try await Task.sleep(for: .milliseconds(270))
        try record(panel, "recheck")
        try expect(flow.phase == .choose && flow.selected.isEmpty && flow.review?.rows.first?.status == .unavailable,
                   "A deletion in another client withdraws the row and clears approval")
        panel.orderOut(nil)
        flow.stop()
        try expect(flow.image == nil && flow.review == nil, "Closing releases the crops and review")
        let reopening = PaperReturnService(database: try Database(url: database.url))
        try expect(try reopening.review(page.id).page.batches.first?.undone != nil, "The undo receipt survives reopening")

        local.go(.dashboard)
        let composer = try await host(PaperReturnComposer(day: Date()))
        try record(composer, "tasks")
        try await click(composer, x: 40, y: 311)
        try await key(composer, "\r", code: 36, flags: [])
        try await Task.sleep(for: .milliseconds(500))
        try record(composer, "proof")
        try expect(local.paperPages.count == 4, "Previewing a printable PDF creates no checklist")
        try await click(composer, x: 468, y: 23)
        try record(composer, "saved")
        try expect(local.paperPages.count == 5, "Keeping the preview registers exactly one page")
        composer.orderOut(nil)
        let share = try await host(PaperReturnSharing())
        try record(share, "share")
        try await click(share, x: 380, y: 28)
        try expect(try service.sharedTotals() == PaperReturnTotals(local.paperPages), "Only explicit approval shares aggregate totals")
        share.orderOut(nil)
        try service.setSharing(false, replacing: local.paperAccess)
        try expect((try? service.sharedTotals()) == nil, "Revoking access hides totals immediately")
    }
}
#endif
