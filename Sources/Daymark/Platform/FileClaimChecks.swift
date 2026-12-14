#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

extension InteractionChecks {
    func fileClaimChecks() async throws {
        guard model.isPreview, window is SnapshotWindow, NSApp.activationPolicy() == .accessory else {
            throw DaymarkError("File claim checks require an invisible preview workspace.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("claims.sqlite"))
        let service = try FileClaimService(database: Database(url: db.url))
        try db.storeTask(WorkItem(title: "Prepare the release"))
        let local = Workspace(database: db)
        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let content = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = content
            panel.setFrameOrigin(NSPoint(x: -13500, y: -13500))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(440))
            return panel
        }

        let empty = try await host(FileClaimWidget(glance: true).frame(width: 234, height: WidgetSize.glance.bodyHeight))
        defer { empty.orderOut(nil) }
        try await click(empty, x: 117, y: 28)
        try expect(local.location == Location(page: .claims, section: .claims(.newRepository)),
                   "An empty glance links to repository setup")
        empty.orderOut(nil)
        let initial = try FileClaimFixture.install(local)
        guard let oak = initial.blocked.first, let first = oak.conflicts.first,
              let atlas = initial.entry(first.ownerID), let run = atlas.run else {
            throw DaymarkError("Missing file claim fixture.")
        }
        let board = initial.board
        let item = BoardItem(.claims)
        let saved = local.prefs.widgets
        try expect(ModuleRoute(local.prefs).compactTabs(610, active: .claims).contains(.claims),
                   "Condensed tabs keep File claims visible at minimum width")
        local.prefs.bookmark(.claims)
        try expect(ModuleRoute(local.prefs).primary.firstIndex(of: .claims) == 1 && local.prefs.widgets == saved,
                   "A starred module keeps the saved dashboard order")
        local.prefs.show(item, visible: true)
        try expect(local.prefs.sizes(item) == WidgetSize.allCases, "Both file claim styles support all five sizes")
        for width: CGFloat in [234, 300, 530, 950] {
            let widget = try await host(FileClaimWidget().frame(width: width, height: 200))
            defer { widget.orderOut(nil) }
            local.go(.dashboard)
            try await click(widget, x: width / 6, y: 177)
            try expect(local.location == Location(page: .claims, section: .claims(.blocked)),
                       "Blocked count opens its filter at \(width) points")
            try await click(widget, x: width / 2, y: 177)
            try expect(local.location.section == .claims(.ready), "A zero retry count opens the matching empty filter")
            try await click(widget, x: width * 5 / 6, y: 177)
            try expect(local.location.section == .claims(.review), "Review count opens the stale worker")
            try await click(widget, x: width / 3, y: 128)
            try expect(local.location == Location(page: .claims, id: board.id,
                                                  section: .claims(.dispute(owner: first.ownerID, path: first.held))),
                       "A file row opens precisely the competing requests for that path")
            let owners = try await host(FileClaimWidget(owners: true).frame(width: width, height: 200))
            defer { owners.orderOut(nil) }
            try await click(owners, x: width / 3, y: 128)
            try expect(local.location == Location(page: .claims, id: board.id, section: .claims(.worker(atlas.id))),
                       "A file owner opens the exact run at \(width) points")
        }
        let tall = try await host(WidgetBody(item: item, style: .standard, size: .tall).frame(width: 234))
        defer { tall.orderOut(nil) }
        try await click(tall, x: 74, y: 226)
        try expect(local.location == Location(page: .claims, section: .claims(.owners)), "Tall section opens file owners")
        try await click(tall, x: 74, y: 128)
        try expect(local.location == Location(page: .claims, id: board.id, section: .claims(.worker(atlas.id))),
                   "Tall second section retains direct owner targets")
        tall.orderOut(nil)
        let glance = try await host(FileClaimWidget(glance: true).frame(width: 234, height: WidgetSize.glance.bodyHeight))
        defer { glance.orderOut(nil) }
        try await click(glance, x: 120, y: 29)
        try expect(local.location.section == .claims(.blocked), "Glance opens the highest priority queue")
        let link = try await host(FileClaimWorkerLink(run: run).frame(width: 310, height: 32))
        defer { link.orderOut(nil) }
        try await click(link, x: 75, y: 15)
        try expect(local.location == Location(page: .claims, id: board.id, section: .claims(.worker(run.id))),
                   "Agent status opens the corresponding worker")
        let peer = try AgentService(database: db).beginExternal(title: "Check accessibility", agent: "Finch", taskID: run.taskID)
        local.reload()
        let invite = try await host(FileClaimWorkerLink(run: peer).frame(width: 310, height: 32))
        defer { invite.orderOut(nil) }
        try await click(invite, x: 75, y: 15)
        try expect(local.location == Location(page: .claims, id: board.id, section: .claims(.compose(peer.id))),
                   "A teammate can propose a plan for the same repository")
        invite.orderOut(nil)
        let plan = FileClaimDialog(kind: .plan, board: board, worker: oak.slot.worker)
        let edit = try await host(FileClaimEditor(dialog: plan))
        defer { edit.orderOut(nil) }
        try await key(edit, "\r", code: 36, flags: [.command])
        try await key(edit, "\r", code: 36, flags: [])
        try expect(try db.get(FileClaimBoard.self, id: board.id) == board, "Reviewing a plan cannot submit it")
        edit.orderOut(nil)

        let transfer = FileClaimDialog(kind: .review(.handoff), board: board, worker: oak.slot.worker)
        let old = try await host(FileClaimEditor(dialog: transfer))
        defer { old.orderOut(nil) }
        let refreshed = try service.apply(.confirm, on: board, to: atlas.slot.worker)
        local.tick()
        try expect(local.fileClaimIndexes.first?.review.isEmpty == true, "Review follows a confirmation from a second connection")
        try await click(old, x: 445, y: 31)
        try expect(try db.get(FileClaimBoard.self, id: board.id) == refreshed, "A stale handoff cannot overwrite another client's change")
        old.orderOut(nil)

        let staleDraft = try await host(FileClaimEditor(dialog: plan))
        defer { staleDraft.orderOut(nil) }
        try await key(staleDraft, "\r", code: 36, flags: [.command])
        try await key(staleDraft, "\r", code: 36, flags: [.command])
        try expect(try db.get(FileClaimBoard.self, id: board.id) == refreshed, "A stale plan cannot replace current claims")
        if let size = staleDraft.contentView?.fittingSize { staleDraft.setContentSize(size) }
        try await click(staleDraft, x: 65, y: 31)
        try await key(staleDraft, "\r", code: 36, flags: [.command])
        try expect(try db.get(FileClaimBoard.self, id: board.id) == refreshed, "Refreshing the proposal requires a new review")
        try await key(staleDraft, "\r", code: 36, flags: [.command])
        guard let retried = try db.get(FileClaimBoard.self, id: board.id) else { throw DaymarkError("Missing claims.") }
        try expect(retried.revision != refreshed.revision && retried.slot(oak.id)?.waiting?.paths == oak.slot.waiting?.paths,
                   "A fresh review preserves the draft and can submit it explicitly")
        staleDraft.orderOut(nil)

        let live = FileClaimDialog(kind: .review(.handoff), board: retried, worker: oak.slot.worker)
        let handoff = try await host(FileClaimEditor(dialog: live))
        defer { handoff.orderOut(nil) }
        try await key(handoff, "\r", code: 36, flags: [])
        try expect(try service.database.get(FileClaimBoard.self, id: board.id) == retried, "Return alone cannot transfer files")
        try await click(handoff, x: 445, y: 31)
        guard let moved = try db.get(FileClaimBoard.self, id: board.id) else { throw DaymarkError("Missing board after handoff.") }
        try expect(moved.slot(oak.id)?.held?.paths == oak.slot.waiting?.paths && moved.slot(atlas.id)?.held?.paths.count == 1,
                   "Checked handoff moves the requested paths and preserves unrelated claims")
        handoff.orderOut(nil)

        let release = FileClaimDialog(kind: .review(.request(.release)), board: moved, worker: oak.slot.worker)
        let releasing = try await host(FileClaimEditor(dialog: release))
        defer { releasing.orderOut(nil) }
        try await key(releasing, "\r", code: 36, flags: [.command])
        try expect(try db.get(FileClaimBoard.self, id: board.id)?.slot(oak.id) == nil, "Command-Return commits the reviewed release")
        releasing.orderOut(nil)
        guard let remaining = try db.get(FileClaimBoard.self, id: board.id) else { throw DaymarkError("Missing board.") }
        let grant = FileClaimDialog(kind: .access, board: remaining, worker: atlas.slot.worker)
        let authorize = try await host(FileClaimEditor(dialog: grant))
        defer { authorize.orderOut(nil) }
        try await click(authorize, x: 445, y: 31)
        guard let allowed = try db.get(FileClaimBoard.self, id: board.id) else { throw DaymarkError("Missing board.") }
        try expect(allowed.slot(atlas.id)?.hasGrant == true, "Issuing CLI access needs a specific reviewed run")
        authorize.orderOut(nil)
        let revoke = FileClaimDialog(kind: .review(.revoke), board: allowed, worker: atlas.slot.worker)
        let revoking = try await host(FileClaimEditor(dialog: revoke))
        defer { revoking.orderOut(nil) }
        try await click(revoking, x: 445, y: 31)
        try expect(try db.get(FileClaimBoard.self, id: board.id)?.slot(atlas.id)?.hasGrant == false,
                   "The desktop can revoke access while retaining the file")
        revoking.orderOut(nil)
        local.showClaims(.worker(oak.id), board: board.id)
        try expect(FileClaimDestination.worker(oak.id).rows(local.fileClaimIndexes[0]).isEmpty,
                   "An obsolete worker shortcut does not fall back to another run")
        local.prefs.disabled.insert(.claims)
        try expect(local.fileClaimIndexes.isEmpty && !local.prefs.visibleBoard.contains(item) && local.page == .dashboard,
                   "Disabling File claims hides linked views, navigation and dashboard")
        try expect(!local.prefs.favorites.contains(.claims), "Disabled claims leave Favorites")
        local.prefs.disabled.remove(.claims)
        try expect(local.prefs.favorites.first == .claims, "Re-enabling claims restores the favorite")
        local.prefs.disabled.insert(.agents)
        try expect(local.fileClaimIndexes.isEmpty, "Disabling Agents prevents worker access")
        local.prefs.disabled.remove(.agents)
        let reopened = try Workspace(database: Database(url: db.url))
        try expect(reopened.fileClaimIndexes.first?.files == 1, "Relaunch preserves the remaining file and the reviewed release")
        try service.database.delete(AgentRun.self, id: run.id)
        reopened.tick()
        try expect(reopened.fileClaimIndexes.first?.review.first?.id == run.id,
                   "Deleting a run leaves its remaining file for manual review")
    }
}
#endif
