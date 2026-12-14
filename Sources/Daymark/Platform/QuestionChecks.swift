#if DEBUG
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func questionChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected an invisible question fixture.") }
        let sample = try QuestionLesson.make()
        let local = sample.workspace
        defer { try? FileManager.default.removeItem(at: sample.folder) }
        let db = try Database(url: local.db.url)
        let service = QuestionService(database: db)
        func host<V: View>(_ capture: V) async throws -> SnapshotWindow {
            let content = NSHostingView(rootView: capture.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = content
            panel.setFrameOrigin(NSPoint(x: -13500, y: -13500))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(510))
            return panel
        }
        let index = local.questionIndex
        try expect(index.waiting.count == 2 && index.recipients == 4, "The local example separates page size from press sheet size")
        guard let first = index.waiting.first, let shared = index.waiting.first(where: { $0.posts.count == 3 }) else {
            throw DaymarkError("A sample question is missing.")
        }
        for width: CGFloat in [234, 300, 530, 950] {
            let card = try await host(QuestionsWidget().frame(width: width, height: 200))
            defer { card.orderOut(nil) }
            local.go(.dashboard)
            try await click(card, x: 82, y: 116)
            try expect(local.location == Location(page: .questions, id: first.first.id), "Questions widget opens the first group at \(width) points")
            try await click(card, x: width / 2, y: 178)
            try expect(local.location == Location(page: .questions, section: .questions(.outbox)), "Replied count opens the outbox even at zero")
        }
        local.go(.questions)
        let sheet = try await host(QuestionReply(shared))
        defer { sheet.orderOut(nil) }
        try await click(sheet, x: 437, y: 397)
        try await click(sheet, x: 377, y: 32)
        try await key(sheet, "\r", code: 36, flags: [])
        try await key(sheet, "\r", code: 36, flags: [.command])
        try expect(try service.index().recipients == 4, "Return cannot post an unreviewed reply or decline")
        try await click(sheet, x: 466, y: 32)
        try expect(try service.index().outbox.count == 3, "Confirm decline saves exactly the selected group")
        try expect(try service.index().recipients == 1, "Other choices stay open")
        sheet.orderOut(nil)
        local.notice?.undo?()
        try expect(try service.index().outbox.isEmpty && local.questionIndex.recipients == 4, "Undo withdraws the entire uncollected group")
        let audience = Array(shared.posts.prefix(2))
        let review = try QuestionReview(selected: audience, answer: "A5")
        try local.sendReplies(review)
        try sample.collect()
        try expect(local.questionIndex.collected == 2 && local.questionIndex.recipients == 2, "Example collection leaves unselected workers waiting")
        let firstReply = try service.poll(id: audience[0].id, runID: audience[0].runID, receive: true)
        try expect(firstReply.text == "A5", "A second connection reads the original delivery")
        try expect(local.menuAgents.waiting.count == 2 && local.menuAgents.working.allSatisfy { $0.source.status == .awaitingWorker }, "Collection clears attention without claiming the workers resumed")
        try AgentService(database: db).cancel(shared.posts[2].runID)
        local.tick()
        try expect(local.questionIndex.recipients == 1, "A cancelled worker leaves the cached waiting count")
        local.prefs.disabled.insert(.questions)
        try expect(local.questionIndex.byID.isEmpty, "Turning off Questions hides the full mailbox")
        var blocked = false
        do { _ = try service.index() } catch { blocked = true }
        try expect(blocked, "An external client respects a disabled Questions module")
        local.prefs.disabled.remove(.questions)
        local.prefs.disabled.insert(.agents)
        try expect(local.questionIndex.byID.isEmpty, "Disabling Agents hides linked questions")
        local.prefs.disabled.remove(.agents)
        try expect(local.questionIndex.byID.count == 4, "Re-enabling both modules preserves questions and receipts")
    }
}
#endif
