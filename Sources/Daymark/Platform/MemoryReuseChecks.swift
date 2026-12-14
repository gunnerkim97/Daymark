#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

extension InteractionChecks {
    func memoryReuseChecks(in output: URL) async throws {
        guard model.isPreview, window is SnapshotWindow, NSApp.activationPolicy() == .accessory else {
            throw DaymarkError("Only run with a temporary preview workspace.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Handoff.sqlite"))
        let service = MemoryService(database: db)
        var options = MemoryPolicy()
        options.enabled = true
        options.providers = [.statements]
        options.embedding = .init(provider: .off)
        try service.configure(options)
        try service.add(MemoryEntry(subject: "Museum", predicate: "requires", object: "New labels",
                                    category: .decision, details: "The room numbers changed after the move."))
        try service.add(MemoryEntry(subject: "Museum", predicate: "uses", object: "Brass frames",
                                    category: .semantic, details: "Check with the conservation team before cleaning."))
        let request = MemoryRequest("Museum", session: true)
        let initial = try await service.retrieve(request)
        let korean = ProcessInfo.processInfo.environment["DAYMARK_LONG"] == "1"
        let latest = korean ? "전시장 안내문에 들어가는 관람 시간과 휴관일을 한국어와 영어로 다시 확인하기" : "Saturday opening hours"
        try service.add(MemoryEntry(subject: "Museum", predicate: "needs", object: latest, category: .prospective))
        var preview = request
        preview.recordReceipt = false
        let expected = try await service.resume(initial.receipt.id, with: preview)
        try expect(expected.added == 1 && expected.metrics.reused == 2 && expected.context.contains(latest),
                   "One addition joins two existing citations")
        let local = Workspace(database: db), desk = MemoryDesk()
        let panel = SnapshotWindow(contentRect: NSRect(x: 0, y: 0, width: 536, height: 485), styleMask: [.borderless],
                                   backing: .buffered, defer: false)
        panel.alphaValue = 0
        panel.isReleasedWhenClosed = false
        panel.workspace = local
        panel.setFrameOrigin(NSPoint(x: -14800, y: -14800))
        defer { panel.orderOut(nil) }
        func show<V: View>(_ content: V, height: CGFloat = 485) async throws {
            let view = content.environmentObject(local).environmentObject(desk).environmentObject(local.memoryShelf)
                .foregroundStyle(.ink).tint(.brand).frame(width: 536, height: height).background(.canvas)
            let canvas = NSHostingView(rootView: view)
            panel.setContentSize(CGSize(width: 536, height: height))
            panel.contentView = canvas
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(650))
        }
        func tap(_ x: CGFloat, _ y: CGFloat) async throws {
            try await click(panel, x: x, y: panel.frame.height - y)
        }
        func enter(_ value: String) async throws {
            guard let field = panel.firstResponder as? NSTextView, field.isFieldEditor else {
                throw DaymarkError("Expected the comparison field.")
            }
            field.insertText(value, replacementRange: NSRange(location: 0, length: field.string.utf16.count))
            try await Task.sleep(for: .milliseconds(200))
        }
        func capture(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(550))
            guard panel.alphaValue == 0, panel.frame.maxX < 0, panel.frame.maxY < 0, let host = panel.contentView,
                  let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                throw DaymarkError("Missing invisible preview.")
            }
            host.layoutSubtreeIfNeeded()
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent(name + ".png"))
        }

        try await show(MemoryReceiptView(id: initial.receipt.id))
        try await capture("original")
        try await tap(240, 84)
        try await capture("compare")
        try await tap(165, 157)
        try await enter("Museum")
        try await tap(453, 193)
        try await capture("result")
        try expect(try service.receipts().count == 1, "Comparing evidence creates no new receipt")
        var inspected: MemoryFact?
        try await show(MemorySheetFrame("Comparison") {
            MemoryCompareBriefing(receipt: initial.receipt) { inspected = $0 }
        }, height: 740)
        try await tap(110, 116)
        try await enter("Museum")
        try await tap(450, 158)
        try await capture("details")
        try await tap(198, 353)
        try expect(inspected?.object.name == latest, "A comparison result opens the new passage")
        inspected = nil
        try await tap(29, 274)
        try await capture("expanded")
        // BM25 and novelty can put the new claim ahead of either old
        // passage. Target the actual position of the first reused line.
        guard let rank = expected.order.firstIndex(of: 1) else { throw DaymarkError("No reused line.") }
        try await tap(152, 354 + CGFloat(rank) * 110)
        try expect(inspected?.id == initial.facts.first?.id, "Show reusable claims opens the original first source")
        inspected = nil
        try await tap(114, 121)
        try await enter("NoResultForThisTerm")
        try await capture("cleared")
        try await tap(203, 353)
        try expect(inspected == nil, "Changing the question clears the previous answers")
        try await tap(450, 156)
        try await capture("none")
        try await tap(114, 121)
        try await enter("Museum")
        try await tap(451, 158)
        try await capture("again")
        try expect(try service.receipts().count == 1, "Repeated comparisons never create retrieval history")
        let resumed = try await service.resume(initial.receipt.id, with: request)
        try await show(MemoryHistory().padding(18), height: 680)
        try await capture("history")
        try await tap(112, 524)
        if case .receipt(let target) = desk.panel {
            try expect(target == resumed.briefing.receipt.id, "Returning-client row opens its exact receipt")
        } else { throw DaymarkError("Missing handoff receipt action.") }
        desk.panel = nil
        try expect(try service.stats().transfers?.requests == 1, "Agent history includes only the completed handoff")
        try await show(MemoryReceiptView(id: resumed.briefing.receipt.id))
        try await capture("receipt")
        try await tap(129, 84)
        try await capture("changes")

        var short = request
        short.numberedCitations = true
        short.contextByteLimit = 1_500
        let numbered = try await service.retrieve(short)
        guard numbered.facts.count == 3, let first = numbered.facts.first?.evidence.first?.source.id else {
            throw DaymarkError("Expected all three numbered claims.")
        }
        try db.delete(MemoryEntry.self, id: first)
        let left = try service.explain(numbered.receipt.id)
        try expect(left.facts.first?.id == numbered.facts[1].id && left.context.contains("\"id\":\"2\""),
                   "Withdrawing number one leaves number two in its original position")
        try await show(MemorySheetFrame("Remaining evidence") {
            MemoryBriefingView(result: left) { inspected = $0 }
        }, height: 880)
        try await capture("numbered")
        try expect(try service.citation(receipt: numbered.receipt.id, position: 2).fact == left.facts.first,
                   "The client and desktop show the same citation after a deletion")
    }
}
#endif
