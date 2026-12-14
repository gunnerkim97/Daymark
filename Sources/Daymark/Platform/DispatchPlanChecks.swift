#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

extension InteractionChecks {
    func dispatchPlanChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Use an isolated trip fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Errands.sqlite"))
        let local = Workspace(database: db)
        let other = try Database(url: db.url)
        let service = ErrandService(database: db)

        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let content = view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas)
            let root = NSHostingView(rootView: content)
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: root.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.alphaValue = 0
            panel.isReleasedWhenClosed = false
            panel.workspace = local
            panel.contentView = root
            panel.setFrameOrigin(NSPoint(x: -15400, y: -15400))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(390))
            return panel
        }

        func record(_ panel: SnapshotWindow, _ name: String) throws {
            guard ProcessInfo.processInfo.environment["DAYMARK_DISPATCH_CHECKS"] == "1",
                  let path = ProcessInfo.processInfo.environment["DAYMARK_PREVIEW"],
                  let content = panel.contentView, panel.alphaValue == 0, panel.frame.maxX < 0 else { return }
            content.layoutSubtreeIfNeeded()
            guard let image = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
                throw DaymarkError("Could not capture a Dispatch interaction.")
            }
            content.cacheDisplay(in: content.bounds, to: image)
            let uri = URL(fileURLWithPath: path).appendingPathComponent(name + ".png")
            try image.representation(using: .png, properties: [:])?.write(to: uri)
        }

        var oldBoard = Preferences()
        oldBoard.order.removeAll { $0 == .dispatch }
        oldBoard.hiddenWidgets.remove(.dispatch)
        try db.save(oldBoard)
        local.reload()
        try expect(local.prefs.order.contains(.dispatch) && !local.prefs.widgets.contains(.dispatch),
                   "Earlier workspaces gain the module without a surprise widget")
        let empty = try await host(DispatchPlanWidget(glance: true).frame(width: 234, height: 56))
        try await click(empty, x: 117, y: 28)
        try expect(local.page == .dispatch && local.location.section == .dispatchNew,
                   "An empty Dispatch Glance opens the trip editor")
        empty.orderOut(nil)
        local.go(.dashboard)
        try ErrandFixture.install(local, long: true)
        let plans = ErrandFixture.ordered(local)
        let board = BoardItem(.dispatch)
        try expect(local.prefs.sizes(board) == [.glance, .standard, .wide, .tall, .large],
                   "Dispatch supports five widget sizes")
        try expect(local.prefs.styles(board) == [.standard, .dispatchTrips] && !local.prefs.widgets.contains(.dispatch),
                   "Dispatch leaves an existing Dashboard unchanged and offers separate trips")
        guard let first = plans.first, let active = plans.first(where: { $0.booking != nil }),
              let next = active.booking?.next, let solution = try first.solve(tasks: local.tasks).best else {
            throw DaymarkError("Missing trip examples.")
        }
        let expired = ErrandShelf(plans, now: Planner().addingDays(7, to: active.day))
        try expect(expired.nextIsPast && expired.next?.id == plans.last?.id,
                   "Expired trips do not surface as upcoming visits")
        let glance = try await host(DispatchPlanWidget(glance: true).frame(width: 234, height: 56))
        try await click(glance, x: 114, y: 28)
        try expect(local.page == .dispatch && local.selection == active.id && local.location.section == .dispatchVisit(next.id),
                   "Trip Glance opens the exact reserved visit")
        glance.orderOut(nil)
        let listGlance = try await host(DispatchPlanWidget(glance: true, list: true).frame(width: 234, height: 56))
        try await click(listGlance, x: 117, y: 28)
        try expect(local.location.section == .dispatchTrips, "Trip count Glance opens all saved trips")
        listGlance.orderOut(nil)
        for width in [234.0, 300, 530, 950] {
            local.go(.dashboard)
            let card = try await host(DispatchPlanWidget().frame(width: width, height: 200))
            try await click(card, x: 86, y: 116)
            try expect(local.selection == active.id && local.location.section == .dispatchVisit(next.id),
                       "Next visit opens the matching stop at \(Int(width)) pt")
            try await click(card, x: 30, y: 10)
            try expect(local.selection == active.id && local.location.section == .main,
                       "Return time opens the complete trip at \(Int(width)) pt")
            card.orderOut(nil)
            let list = try await host(DispatchPlanWidget(list: true).frame(width: width, height: 200))
            for index in plans.indices {
                try await click(list, x: width - 34, y: 175 - Double(index * 50))
                try expect(local.selection == plans[index].id, "Trip \(index + 1) opens its own record at \(Int(width)) pt")
            }
            try await click(list, x: width - 24, y: 17)
            try expect(local.location.section == .dispatchTrips, "All trips opens the complete list at \(Int(width)) pt")
            list.orderOut(nil)
        }
        for spec: (WidgetSize, CGFloat) in [(.tall, 234), (.large, 530)] {
            let card = try await host(WidgetBody(item: board, style: .standard, size: spec.0).frame(width: spec.1))
            try await click(card, x: 85, y: 175)
            try expect(local.selection == first.id, "Paired Dispatch widget opens first draft at \(Int(spec.1)) pt")
            try await click(card, x: 85, y: 404)
            try expect(local.location.section == .dispatchVisit(next.id),
                       "Paired Dispatch widget opens next stop at \(Int(spec.1)) pt")
            card.orderOut(nil)
        }

        local.go(.dispatch, id: first.id)
        var selected: UUID?
        let table = try await host(ErrandRouteTable(plan: first, route: solution, simulated: false,
                                                   selected: .constant(nil), choose: { selected = $0 }, edit: { _ in },
                                                   mark: { _, _ in }, travel: {})
            .environment(\.narrowPage, true).frame(width: 518))
        try record(table, "routeTable")
        if let height = table.contentView?.bounds.height {
            for (index, row) in solution.visits.enumerated() {
                try await click(table, x: 132, y: height - 73 - Double(index * 61))
                try expect(selected == row.id, "Route row \(index + 1) expands its matching visit")
            }
        }
        table.orderOut(nil)
        selected = nil
        let summary = try await host(ErrandSummary(plan: first, route: solution) { selected = $0 }.frame(width: 518))
        try record(summary, "routeSummary")
        for row in solution.visits {
            let point = Double(row.start - solution.leave) + Double(row.service) * 0.5
            try await click(summary, x: 518 * point / Double(solution.duration), y: 34)
            try expect(selected == row.id, "A visit in the route timeline opens its stop")
        }
        summary.orderOut(nil)

        let report = try first.solve(tasks: local.tasks)
        var selectedOrder: ErrandRoute?
        let itinerary = try await host(ErrandItinerary(plan: first) { action in
            if case .review(_, let route) = action { selectedOrder = route }
        }.frame(width: 820, height: 740))
        try record(itinerary, "beforeDelay")
        try await click(itinerary, x: 413, y: 469)
        try await click(itinerary, x: 747, y: 660)
        try expect(selectedOrder != nil && selectedOrder == report.alternate, "Review uses the selected alternative order")
        selectedOrder = nil
        try await click(itinerary, x: 618, y: 660)
        try await Task.sleep(for: .milliseconds(240))
        try record(itinerary, "duringDelay")
        try await click(itinerary, x: 747, y: 660)
        try expect(selectedOrder == nil, "A delay scenario cannot be booked")
        try await key(itinerary, "\u{1b}", code: 53, flags: [])
        try await click(itinerary, x: 747, y: 660)
        try expect(selectedOrder != nil && selectedOrder == report.alternate, "Escape restores the selected trip after a delay")
        try await click(itinerary, x: 705, y: 470)
        try await click(itinerary, x: 747, y: 660)
        try expect(selectedOrder != nil && selectedOrder == report.shorter, "Earlier return opens the shorter itinerary")
        try expect(try other.get(DispatchPlan.self, id: first.id) == first, "Delay preview leaves the itinerary untouched")
        itinerary.orderOut(nil)

        guard let missed = plans.last else { throw DaymarkError("Missing a deadline example.") }
        var suggestion: Int?
        let overdue = try await host(ErrandItinerary(plan: missed) { action in
            if case .editor(_, _, _, let finish) = action { suggestion = finish }
        }.frame(width: 820, height: 740))
        try record(overdue, "overdue")
        try await click(overdue, x: 115, y: 580)
        try expect(suggestion == 855, "The missed deadline opens the exact earliest available finish")
        try expect(try other.get(DispatchPlan.self, id: missed.id) == missed, "Opening a suggested change preserves the old trip")
        overdue.orderOut(nil)
        let deadline = try await host(DispatchPlanEditor(missed, day: local.now, suggestedFinish: suggestion))
        try await click(deadline, x: 487, y: 28)
        guard let changed = try other.get(DispatchPlan.self, id: missed.id) else { throw DaymarkError("Lost saved trip.") }
        let updated = try changed.solve(tasks: local.tasks)
        try expect(changed.booking == nil && updated.best?.finish == 855 && changed.due == 855,
                   "Saving the suggested slot makes a feasible draft without reserving time")
        deadline.orderOut(nil)
        local.go(.dispatch, id: active.id)
        let visited = try await host(ErrandItinerary(plan: active) { _ in }.frame(width: 820, height: 740))
        try record(visited, "nextVisit")
        try await click(visited, x: 748, y: 466)
        guard let advanced = try other.get(DispatchPlan.self, id: active.id), advanced.booking?.visited == 1 else {
            throw DaymarkError("Mark visited must advance the selected trip.")
        }
        try expect(advanced.booking?.next?.id == active.booking?.route.visits.last?.id,
                   "Recording the first stop advances to the second stop")
        visited.orderOut(nil)
        try service.mark(advanced, visit: next.id, done: false)
        local.reload()
        let draft = try first.newDraft(on: Planner().addingDays(7, to: first.day))
        let repeatEditor = try await host(DispatchPlanEditor(nil, day: local.now, draft: draft))
        try await click(repeatEditor, x: 487, y: 28)
        guard let copy = try other.get(DispatchPlan.self, id: draft.id) else { throw DaymarkError("Repeated trip was lost.") }
        try expect(local.selection == copy.id && copy.stops.allSatisfy { $0.taskID == nil } && copy.booking == nil,
                   "Planning another day keeps the original and opens a separate unlinked draft")
        repeatEditor.orderOut(nil)
        try service.remove(copy)
        local.reload()
        local.go(.dispatch, id: first.id)
        let stale = try await host(ErrandReserveSheet(plan: first, route: solution))
        var competing = WorkItem(title: "Unexpected slot")
        competing.day = first.day
        competing.minute = first.leave + 1
        try other.storeTask(competing)
        try await click(stale, x: 472, y: 28)
        try await Task.sleep(for: .milliseconds(260))
        try record(stale, "busyReview")
        try expect(try other.get(DispatchPlan.self, id: first.id)?.booking == nil,
                   "A new meeting in another client cancels the whole reviewed booking")
        try other.delete(WorkItem.self, id: competing.id)
        stale.orderOut(nil)
        local.reload()
        let fresh = try await host(ErrandReserveSheet(plan: first, route: solution))
        try await key(fresh, "\r", code: 36, flags: [])
        for _ in 0..<60 {
            if try other.get(DispatchPlan.self, id: first.id)?.booking != nil { break }
            try await Task.sleep(for: .milliseconds(40))
        }
        guard let reserved = try other.get(DispatchPlan.self, id: first.id), let receipt = reserved.booking else {
            throw DaymarkError("Return should reserve the reviewed trip.")
        }
        try expect(receipt.route == solution, "Return reserves the exact previewed itinerary")
        let blocked = Planner().day(first.day, tasks: try other.all(WorkItem.self))
        try expect(blocked.bookedMinutes == solution.duration && blocked.conflictMinutes == 0,
                   "Planner counts waiting, travel and linked tasks once")
        fresh.orderOut(nil)
        let release = try await host(ErrandRemoveSheet(plan: reserved, release: true))
        try await click(release, x: 456, y: 28)
        try expect(try other.get(DispatchPlan.self, id: first.id)?.booking == nil, "Release returns a trip to a draft")
        release.orderOut(nil)
        local.reload()
        local.prefs.disabled.insert(.dispatch)
        local.go(.dispatch)
        try expect(local.page != .dispatch && !local.prefs.available(board), "A disabled trip module closes its page and widgets")
        do {
            _ = try service.counts()
            throw DaymarkError("Disabled trip counts should be unavailable.")
        } catch let error as DaymarkError {
            try expect(error.message.contains("Turn on"), "A disabled trip module also blocks tool access")
        }
        local.prefs.disabled.remove(.dispatch)
        let reopened = Workspace(database: other)
        try expect(reopened.items(DispatchPlan.self).count == 3 &&
                   reopened.item(DispatchPlan.self, id: active.id)?.booking == active.booking,
                   "Reopening after a module switch restores the other reserved trip")
    }
}
#endif
