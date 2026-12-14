#if DEBUG
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func proofChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected an offscreen fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("proof.sqlite"))
        let read = try Database(url: db.url)
        let local = Workspace(database: db)
        let proof = try ProofFixture.install(local)
        let pin = proof.issues[0], second = proof.issues[1], third = proof.issues[2]
        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let content = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = content
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(470))
            return panel
        }
        func stored() throws -> VisualProof {
            guard let proof = try read.get(VisualProof.self, id: proof.id) else { throw DaymarkError("Lost proof") }
            return proof
        }
        for width: CGFloat in [234, 530] {
            let widget = try await host(ProofsWidget().frame(width: width, height: 200))
            defer { widget.orderOut(nil) }
            try await click(widget, x: 46, y: 179)
            try expect(local.location == Location(page: .proofs, id: proof.id, section: .proofIssue(pin.id)), "Verify opens the first unchecked revision at \(width) points")
            try await click(widget, x: width - 45, y: 180)
            let previousVisit = local.pageVisit
            let historyCount = local.history.count
            local.go(.proofs, id: proof.id, section: .proofIssue(third.id))
            try expect(previousVisit != local.pageVisit && local.history.count == historyCount,
                       "Reopening a selected pin restores that marker without a duplicate history entry")
            try expect(local.location == Location(page: .proofs, id: proof.id, section: .proofIssue(third.id)), "Open issues selects the open pin at \(width) points")
            try await click(widget, x: 83, y: 132)
            try expect(local.location.section == .proofIssue(pin.id), "The first row opens its precise issue")
            widget.orderOut(nil)
        }
        var selected: UUID?
        var region: ProofRegion?
        let board = try await host(ProofBoard(proof: proof, issue: pin, version: proof.current,
                                               select: { selected = $0 }, mark: { region = $0 }).frame(width: 840, height: 430))
        defer { board.orderOut(nil) }
        try await click(board, x: 635, y: 284)
        try expect(selected == second.id, "Clicking a marked location selects its pin")
        try await fixtureDrag(board, from: .init(x: 205, y: 286), to: .init(x: 137, y: 321))
        try expect(region == ProofRegion(x: 137, y: 109, width: 68, height: 35), "Reverse dragging a rectangle records exact top-left pixels")
        try expect(try stored() == proof, "Drawing stages the issue without saving it")
        board.orderOut(nil)
        let review = try await host(ProofReview(proof: proof, issue: pin, move: { _ in }).frame(width: 592))
        defer { review.orderOut(nil) }
        let prior = try read.all(WorkItem.self)
        try await key(review, "\r", code: 36, flags: [])
        try await key(review, "\r", code: 36, flags: .command)
        try expect(try stored() == proof, "Return and Command-Return never accept a visual change")
        try await click(review, x: 537, y: 29)
        try expect(try stored().issues[0].state(at: proof.current) == .accepted, "Accept records a verdict on this revision")
        try expect(try read.all(WorkItem.self) == prior, "Accept leaves task completion to the user")
        local.undoNotice()
        try expect(try stored() == proof, "Undo restores the prior verdict")
        local.prefs.disabled.insert(.proofs)
        local.go(.tasks)
        local.go(.proofs, id: proof.id)
        try expect(local.page == .tasks && (try? stored()) == proof, "Disabling Proofs keeps its copies and blocks navigation")
    }
}
#endif
