#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

extension InteractionChecks {
    func memoryChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Use an isolated Memory preview.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("memory.sqlite"))
        let local = Workspace(database: db)
        let shelf = local.memoryShelf
        let service = MemoryService(database: db)
        let desk = MemoryDesk()

        func ready() async throws {
            for _ in 0..<240 {
                if !shelf.updating, shelf.overview != nil { return }
                if let message = shelf.message { throw DaymarkError(message) }
                try await Task.sleep(for: .milliseconds(45))
            }
            throw DaymarkError("The memory shelf did not settle in time.")
        }

        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let canvas = view.environmentObject(local).environmentObject(desk).environmentObject(shelf)
                .foregroundStyle(.ink).tint(.brand).background(.canvas)
            let root = NSHostingView(rootView: canvas)
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: root.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.alphaValue = 0
            panel.isReleasedWhenClosed = false
            panel.workspace = local
            panel.contentView = root
            panel.setFrameOrigin(NSPoint(x: -14800, y: -14800))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(350))
            return panel
        }

        try expect(local.memoryPolicy == nil && !shelf.updating && shelf.overview == nil,
                   "Memory stays opt-in in a new workspace")
        let setup = try await host(MemoryWidget(glance: true).frame(width: 234, height: 64))
        try await click(setup, x: 118, y: 32)
        try expect(local.page == .memory && local.location.section == .memorySettings,
                   "Glance on an unconfigured workspace opens source settings")
        setup.orderOut(nil)
        local.go(.dashboard)
        try await MemoryFixture.install(local, long: true)
        try await ready()
        guard let overview = shelf.overview, let first = overview.recent.first else {
            throw DaymarkError("Expected real indexed statements in the fixture.")
        }
        try expect(overview.stats.conflicts == 1 && overview.stats.pendingReview == 1, "Competing owners and the unverified statement are separate counts")
        try expect(overview.receipts.count == 3 && overview.stats.sessions == 1, "Session and search receipts share a history with distinct labels")
        let before = shelf.revision
        local.refreshMemory(scheduled: true)
        try await ready()
        try expect(shelf.revision == before, "An unchanged clock refresh preserves the Atlas selection and camera identity")
        let glance = try await host(MemoryWidget(glance: true).frame(width: 234, height: 64))
        try await click(glance, x: 78, y: 32)
        try expect(local.page == .memory && local.location.section == .memoryConflicts, "The memory Glance opens unresolved claims")
        glance.orderOut(nil)
        for width in [234.0, 300, 530, 950] {
            let card = try await host(MemoryWidget().frame(width: width, height: 200))
            for (index, section) in [PageSection.memorySources, .memoryReview, .memoryConflicts].enumerated() {
                local.go(.dashboard)
                try await click(card, x: width * (CGFloat(index) + 0.5) / 3, y: 170)
                try expect(local.location.section == section, "Memory count \(index + 1) opens its exact filter at \(width) points")
            }
            try await click(card, x: width / 2, y: 114)
            try expect(local.location.section == .memoryFact(first.id), "Recently learned opens the exact claim at \(width) points")
            card.orderOut(nil)
        }

        guard let latest = overview.receipts.first else { throw DaymarkError("Missing retrieval receipt.") }
        let activityGlance = try await host(MemoryActivityWidget(glance: true).frame(width: 234, height: 64))
        try await click(activityGlance, x: 72, y: 32)
        try expect(local.location.section == .memoryReceipt(latest.id), "Briefing Glance shows the most recent receipt")
        activityGlance.orderOut(nil)
        for width in [234.0, 530, 950] {
            let card = try await host(MemoryActivityWidget().frame(width: width, height: 200))
            try await click(card, x: 95, y: 180)
            try expect(local.location.section == .memoryLog, "The token comparison opens history at \(width) points")
            for (i, receipt) in overview.receipts.prefix(3).enumerated() {
                let positions = [67, width - 45, width - 5]
                try await click(card, x: positions[i], y: 99 - 27 * Double(i))
                try expect(local.location.section == .memoryReceipt(receipt.id), "History row \(i + 1) opens its own evidence at \(width) points")
            }
            card.orderOut(nil)
        }

        let home = try await host(MemoryHome(overview: overview).frame(width: 912, height: 850, alignment: .top))
        try await click(home, x: 142, y: 828)
        try expect(desk.page == .find, "The overview search target opens memory search")
        try await click(home, x: 845, y: 828)
        try expect(desk.page == .atlas, "The overview opens the relationship Atlas")
        try await click(home, x: 458, y: 742)
        try expect(desk.page == .timeline && desk.filter == .current, "The relationship count opens the current timeline")
        home.orderOut(nil)

        let start = try service.nameChoices("warm").first
        let finish = try service.nameChoices("cotton").first
        guard let start, let finish else { throw DaymarkError("Missing path endpoints.") }
        let steps = try service.trace(from: start.id, to: finish.id)
        try expect(steps.count == 3 && steps[1].contested, "The example path exposes competing owners")
        desk.open(.trace)
        let trace = try await host(MemoryTracePage(start: start, end: finish)
            .frame(width: 804, height: 1020, alignment: .top))
        try await click(trace, x: 133, y: 662)
        try expect(desk.panel?.id == MemoryPanel.fact(steps[0].id).id, "The first reverse link opens its named evidence")
        desk.panel = nil
        try await click(trace, x: 402, y: 940)
        try await Task.sleep(for: .milliseconds(240))
        try await click(trace, x: 135, y: 662)
        try expect(desk.panel?.id == MemoryPanel.fact(steps[2].id).id, "Swapping endpoints reverses evidence order")
        desk.panel = nil
        try await click(trace, x: 745, y: 746)
        try expect(desk.page == .timeline && desk.entity?.id == finish.id, "A path stop opens its own timeline")
        trace.orderOut(nil)
        desk.open(.trace)
        let related = try await host(MemoryRelatedEntities(fact: steps[0].fact, edit: { _ in })
            .frame(width: 478, height: 125, alignment: .top))
        try await click(related, x: 362, y: 90)
        try expect(desk.page == .trace && desk.entity?.id == steps[0].fact.subject.id, "An evidence endpoint becomes the start of a path")
        related.orderOut(nil)
        desk.open(.trace)
        let selection = try await host(MemoryNameChoices(prompt: "Choose a starting point", other: finish.id,
                                                          cancel: nil, choose: { desk.entity = $0 })
            .frame(width: 620, height: 465, alignment: .top))
        func editor(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView { return text }
            for sub in view.subviews { if let field = editor(sub) { return field } }
            return nil
        }
        try await click(selection, x: 70, y: 425)
        guard let root = selection.contentView, let field = editor(root) else { throw DaymarkError("Missing name search field.") }
        field.insertText("war", replacementRange: NSRange(location: 0, length: 0))
        try await Task.sleep(for: .milliseconds(440))
        field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await Task.sleep(for: .milliseconds(320))
        try expect(desk.entity?.id == start.id, "Typing a unique prefix and pressing Return selects the exact entity")
        selection.orderOut(nil)
        desk.open(.overview)

        let another = try Database(url: db.url)
        let entry = try MemoryEntry(subject: "Willow", predicate: "uses", object: "Slate", category: .semantic)
        local.refreshMemory()
        try another.save(entry)
        local.tick()
        local.refreshMemory()
        try expect(shelf.overview == nil, "A change during indexing clears old text immediately")
        try await ready()
        try expect(shelf.overview?.stats.sources == overview.stats.sources + 1, "Queued indexing includes the late source without losing earlier work")
        let revised = try MemoryPolicy.current(another).excluding(.init(entry))
        try MemoryService(database: another).configure(revised)
        local.tick()
        try expect(shelf.overview == nil, "Revoking a source clears its shelf before the next refresh")
        try await ready()
        try expect(shelf.overview?.stats.sources == overview.stats.sources, "A revoked source remains absent after reindexing")
        try expect(try service.receipts().isEmpty, "Changing access clears earlier receipts")
        let plan = OutcomeGoal(title: "Prepare folio", start: Date(), end: Date(),
                               targets: [.init(name: "Pages", to: 24, unit: "pages")])
        try another.save(plan)
        var access = try MemoryPolicy.current(another)
        access.providers.insert(.goals)
        try MemoryService(database: another).configure(access)
        local.tick()
        try await ready()
        let source = try await host(MemorySheet(panel: .source(.init(plan))))
        try await click(source, x: 73, y: 25)
        try expect(local.page == .goals && local.location.id == plan.id, "Memory evidence opens the original goal")
        source.orderOut(nil)
        local.prefs.disabled.insert(.goals)
        try await ready()
        try expect(try service.nameChoices("Prepare folio").isEmpty, "Disabled goal plans leave Memory")
        guard let copy = try service.savedCopies(relatedTo: .init(entry)).first else {
            throw DaymarkError("Missing excluded Memory copy.")
        }
        var inspected = false
        var requested = false
        let row = try await host(MemoryStorageRow(item: copy, enabled: true, review: { inspected = true },
                                                   remove: { requested = true })
            .frame(width: 472, height: 130, alignment: .top))
        try await click(row, x: 311, y: 44)
        try expect(inspected && !requested, "The source check is separate from deleting a copy")
        try await click(row, x: 410, y: 44)
        try expect(requested && (try? another.get(MemoryEntry.self, id: entry.id)) != nil,
                   "Saved copy deletion requires a separate confirmation")
        row.orderOut(nil)
        let offRow = try await host(MemoryStorageRow(item: copy, enabled: false,
                                                     review: { inspected = true }, remove: { requested = true })
            .frame(width: 472, height: 130, alignment: .top))
        inspected = false
        requested = false
        try await click(offRow, x: 311, y: 44)
        try expect(!inspected && !requested, "Storage management cannot open evidence while Memory is off")
        offRow.orderOut(nil)
        let changes = try await MemoryFixture.changedReceipt(local, long: false)
        try expect(changes.unchanged == 2 && changes.updated == 2 && changes.unavailable == 1,
                   "The receipt separates reusable claims, changes and unavailable evidence")
        let rows = changes.items.filter { $0.status != .current }
        var inspectedFact: String?
        let review = try await host(MemoryReceiptChanges(check: changes, inspect: { inspectedFact = $0.id })
            .frame(width: 496, height: 620, alignment: .top))
        for (index, item) in rows.enumerated() {
            inspectedFact = nil
            try await click(review, x: 160, y: 467 - CGFloat(index) * 53)
            try expect(inspectedFact == item.fact?.id, "Changed position \(item.id) only opens its own authorized evidence")
        }
        review.orderOut(nil)
        local.prefs.disabled.insert(.memory)
        try expect(shelf.overview == nil && !shelf.updating && !local.enabled(.memory), "Disabling Memory clears cards and stops the worker")
        try await Task.sleep(for: .milliseconds(260))
        let stillPresent = try another.get(MemoryEntry.self, id: entry.id)
        try expect(stillPresent != nil, "Disabling Memory preserves original personal entries")
    }
}
#endif
