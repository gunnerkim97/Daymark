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
        local.prefs.disabled.insert(.memory)
        try expect(shelf.overview == nil && !shelf.updating && !local.enabled(.memory), "Disabling Memory clears cards and stops the worker")
        try await Task.sleep(for: .milliseconds(260))
        let stillPresent = try another.get(MemoryEntry.self, id: entry.id)
        try expect(stillPresent != nil, "Disabling Memory preserves original personal entries")
    }
}
#endif
