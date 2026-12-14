#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

@MainActor enum PlanBFixture {
    static func install(_ model: Workspace, long: Bool, bookings: Bool = true) throws {
        guard model.isPreview, model.items(PlanB.self).isEmpty else { return }
        let planner = Planner(), service = PlanBService(database: model.db)
        let first = planner.addingDays(44, to: model.now)
        var morning = PlanB.morning(day: first)
        if long {
            morning.title = "섬의 마지막 등대 사진전 국제 협업팀과 인쇄 일정 조율 통화 및 수정 검토"
            morning.jobs[0].title = "전시 포스터, 전단지와 초대장 최종 시안과 색상 견본 정리"
            morning.jobs[1].title = "Write Korean and English captions with complete image credits"
        }
        try service.save(morning)
        var limited = PlanB.morning(day: planner.addingDays(1, to: first), restricted: true)
        limited.title = "Publisher call"
        try service.save(limited)
        var three = PlanB(title: "Repair visit", day: planner.addingDays(2, to: first))
        three.decision = 645
        three.alternatives = [660,720,780]
        three.eventDuration = 45
        three.end = 840
        three.busy = [.init(600,615)]
        three.jobs = [.init("Prepare keys", minutes: 20, finishBy: 600),
                      .init("Record meter readings", minutes: 25, finishBy: 660),
                      .init("Review estimate", minutes: 30, finishBy: 840)]
        try service.save(three)
        // General page previews should not add tasks to other modules.
        guard bookings else { model.reload(); return }
        for offset in [3,4] {
            var draft = PlanB.morning(day: planner.addingDays(offset, to: first))
            draft.title = offset == 3 ? "Gallery meeting" : "Print review"
            let plan = try service.save(draft)
            guard let option = try service.compare(plan).options.first, option.shared else {
                throw DaymarkError("The comparison fixture needs an empty morning.")
            }
            let saved = try service.apply(service.review(plan, action: .reserve(option)))
            if offset == 4 {
                let outcome = try service.compare(saved).known[1]
                try service.apply(service.review(saved, action: .confirm(outcome)))
            }
        }
        model.reload()
    }

    static func route(_ name: String, model: Workspace) {
        let plans = model.items(PlanB.self).sorted { $0.day < $1.day }
        let index: Int = switch name {
        case "planBRestricted": 1
        case "planBThree": 2
        case "planBReserved": 3
        case "planBConfirmed": 4
        default: 0
        }
        if name == "planBList" { model.go(.planB, section: .planBList) }
        else { model.go(.planB, id: plans.indices.contains(index) ? plans[index].id : nil) }
    }
}

extension InteractionChecks {
    func planBChecks(in folder: URL) async throws {
        guard model.isPreview, window is SnapshotWindow, NSApp.activationPolicy() == .accessory,
              ProcessInfo.processInfo.environment["DAYMARK_PLAN_B_CHECKS"] == "1" else {
            throw DaymarkError("Use an isolated Plan B preview.")
        }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let db = try Database(url: temp.appendingPathComponent("Comparisons.sqlite"))
        let other = try Database(url: db.url)
        let local = Workspace(database: db)
        let service = PlanBService(database: db)
        func host<V: View>(_ view: V, _ name: String) async throws -> SnapshotWindow {
            let root = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: root.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.alphaValue = 0
            panel.isReleasedWhenClosed = false
            panel.workspace = local
            panel.contentView = root
            panel.setFrameOrigin(NSPoint(x: -15400, y: -15400))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(460))
            root.layoutSubtreeIfNeeded()
            guard panel.alphaValue == 0, panel.frame.maxX < 0, panel.frame.maxY < 0,
                  let image = root.bitmapImageRepForCachingDisplay(in: root.bounds) else {
                throw DaymarkError("The isolated Plan B preview was unavailable.")
            }
            root.cacheDisplay(in: root.bounds, to: image)
            try image.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
            return panel
        }

        var previous = Preferences()
        previous.hiddenWidgets = Set(ModuleID.features).subtracting([.tasks, .planner])
        previous.order.removeAll { $0 == .planB }
        previous.hiddenWidgets.remove(.planB)
        try db.save(previous)
        local.reload()
        let board = BoardItem(.planB)
        try expect(local.prefs.order.contains(.planB) && !local.prefs.widgets.contains(.planB),
                   "Upgrading adds Plan B without moving dashboard cards")
        try expect(local.prefs.widgets == [.tasks, .planner], "An old two-card board keeps its exact order")
        var layout = local.prefs
        layout.show(board, visible: true)
        try expect(layout.visibleBoard.contains(board), "Plan B is present in the widget chooser")
        layout.show(board, visible: false)
        try expect(!layout.visibleBoard.contains(board) && ModuleRoute(layout).all.contains(.planB),
                   "Hiding the card preserves navigation")
        for width: CGFloat in [610, 620, 905, 1110, 1220] {
            try expect(ModuleRoute(layout).compactTabs(width, active: .planB).contains(.planB),
                       "Horizontal navigation retains Plan B at \(Int(width)) points")
        }
        layout.bookmark(.planB)
        try expect(ModuleRoute(layout).primary.dropFirst().first == .planB, "A starred comparison module moves to Favorites")
        layout.disabled.insert(.planB)
        try expect(!ModuleRoute(layout).all.contains(.planB), "Disabled favorites stay hidden")
        layout.disabled.remove(.planB)
        try expect(ModuleRoute(layout).favorites == [.planB], "Re-enabling Plan B restores its favorite")
        try expect(local.prefs.sizes(board) == [.glance, .standard, .wide, .tall, .large],
                   "Plan B offers all five sizes")
        let empty = try await host(PlanBWidget(glance: true).frame(width: 234, height: 56), "empty")
        try await click(empty, x: 117, y: 28)
        try expect(local.page == .planB && local.location.section == .planBNew, "Empty glance opens the editor")
        empty.orderOut(nil)
        local.go(.dashboard)
        try PlanBFixture.install(local, long: true)
        let shelf = PlanBShelf(local.items(PlanB.self), now: local.now)
        guard let plan = shelf.next else { throw DaymarkError("Missing comparison.") }
        let report = try service.compare(plan)
        let option = report.options[0]
        let glance = try await host(PlanBWidget(glance: true).frame(width: 234, height: 56), "glance")
        try await click(glance, x: 120, y: 28)
        try expect(local.selection == plan.id, "Glance opens the next unresolved decision")
        glance.orderOut(nil)
        for (size, width): (WidgetSize, CGFloat) in [(.standard, 234), (.wide, 530), (.tall, 234), (.large, 530)] {
            local.go(.dashboard)
            let widget = try await host(WidgetBody(item: board, style: .standard, size: size).frame(width: width), size.rawValue)
            let height = size.bodyHeight
            for (index, row) in report.options.enumerated() {
                try await click(widget, x: width - 18, y: height - 86 - CGFloat(index * 29))
                try expect(local.selection == plan.id && local.location.section == .planBOption(row.id),
                           "\(size.rawValue) opens the exact first action and its witnesses")
            }
            if size.rows == 4 {
                try await click(widget, x: 110, y: 125)
                try expect(local.selection == shelf.plans[1].id, "Paired list opens the selected comparison")
            }
            widget.orderOut(nil)
        }
        let list = try await host(PlanBWidget(glance: true, list: true).frame(width: 234, height: 56), "listGlance")
        try await click(list, x: 117, y: 28)
        try expect(local.location.section == .planBList, "Comparison count opens the complete list")
        list.orderOut(nil)
        var selected: PlanBOption.Key?
        let choices = try await host(PlanBChoices(report: report, selection: option.id, expanded: .constant(false),
                                                 select: { selected = $0 }).frame(width: 398), "choices")
        try await click(choices, x: 161, y: 31)
        try expect(selected == report.options.last?.id, "A partial start opens its blocked outcome")
        choices.orderOut(nil)
        let sample = PlanB.morning(day: Planner().addingDays(31, to: model.now))
        let restriction = sample.copy(on: Planner().addingDays(1, to: sample.day))
        let editing = try await host(PlanBEditor(original: nil, draft: restriction, selected: restriction.jobs[1].id), "taskEditor")
        try await click(editing, x: 392, y: 166)
        try await key(editing, "\r", code: 36, flags: [])
        guard let edited = try other.get(PlanB.self, id: restriction.id) else {
            throw DaymarkError("Expected a saved excluded start.")
        }
        try expect(try edited.jobs[1].excluded == [600] && service.compare(edited).diverges,
                   "Excluding the ten o’clock caption start creates two incompatible schedules")
        editing.orderOut(nil)
        let repair = try await host(PlanBEditor(original: edited, draft: edited, selected: edited.jobs[1].id), "excludedEditor")
        try await click(repair, x: 392, y: 166)
        try await key(repair, "\r", code: 36, flags: [])
        guard let restored = try other.get(PlanB.self, id: edited.id) else {
            throw DaymarkError("Missing comparison after restoring a start.")
        }
        try expect(try restored.jobs[1].excluded.isEmpty && service.compare(restored).options.first?.shared == true,
                   "Restoring ten o’clock restores the common first action")
        repair.orderOut(nil)
        let cancel = try await host(PlanBEditor(original: nil, draft: sample), "cancelEditor")
        try await key(cancel, "\u{1b}", code: 53, flags: [])
        try expect(try other.get(PlanB.self, id: sample.id) == nil, "Escape leaves private drafts unsaved")
        cancel.orderOut(nil)
        let editor = try await host(PlanBEditor(original: nil, draft: sample), "eventEditor")
        try await key(editor, "\r", code: 36, flags: [])
        try expect(try other.get(PlanB.self, id: sample.id) != nil, "Return saves a comparison without booking work")
        editor.orderOut(nil)
        local.go(.planB, id: plan.id)
        let count = try db.all(WorkItem.self).count
        let stale = try await host(PlanBReviewSheet(plan: plan, action: .reserve(option)), "reservation")
        var meeting = WorkItem(title: "Changed availability")
        meeting.day = plan.day
        meeting.minute = 632
        try other.storeTask(meeting)
        try await click(stale, x: 475, y: 27)
        try expect(try db.all(WorkItem.self).count == count + 1 && db.get(PlanB.self, id: plan.id) == plan,
                   "A second writer blocks a stale approval")
        stale.orderOut(nil)
        try other.delete(WorkItem.self, id: meeting.id)
        local.reload()
        let fresh = try await host(PlanBReviewSheet(plan: plan, action: .reserve(option)), "fresh")
        try await click(fresh, x: 475, y: 27)
        let restart = try Database(url: db.url)
        guard let held = try restart.get(PlanB.self, id: plan.id), held.reserved.count == 1 else {
            throw DaymarkError("Expected one reservation.")
        }
        try expect(try restart.all(WorkItem.self).count == count + 1 && held.confirmed == nil,
                   "A fresh approval survives reconnect with only the shared prefix")
        fresh.orderOut(nil)
        let known = try service.compare(held).known[0]
        let resolution = try await host(PlanBReviewSheet(plan: held, action: .confirm(known)), "confirmation")
        try await key(resolution, "\r", code: 36, flags: [])
        try expect(try restart.get(PlanB.self, id: plan.id) == held, "Confirmation needs explicit acknowledgement")
        try await click(resolution, x: 24, y: 383)
        try await click(resolution, x: 475, y: 27)
        guard let decided = try restart.get(PlanB.self, id: plan.id), decided.confirmed == known.event else {
            throw DaymarkError("Expected the chosen event after confirming the checkbox.")
        }
        try expect(decided.finalBookings.map(\.slot.start) == [630], "Only the confirmed alternative reaches Planner")
        resolution.orderOut(nil)
        let tail = try await host(PlanBRemoveSheet(plan: decided, release: true), "releaseConfirmed")
        try await click(tail, x: 494, y: 27)
        tail.orderOut(nil)
        guard let remaining = try restart.get(PlanB.self, id: plan.id) else {
            throw DaymarkError("Missing shared reservation.")
        }
        try expect(remaining.confirmed == nil && remaining.reserved == held.reserved, "Release keeps the earlier stage")
        let release = try await host(PlanBRemoveSheet(plan: remaining, release: true), "release")
        try await click(release, x: 494, y: 27)
        try expect(try restart.all(WorkItem.self).count == count, "Release restores the prior Planner contents")
        release.orderOut(nil)
        var prefs = local.prefs
        prefs.disabled.insert(.planB)
        try db.save(prefs)
        local.reload()
        local.go(.dashboard)
        local.go(.planB, id: plan.id)
        try expect(local.page == .dashboard && !local.prefs.available(board) && local.item(PlanB.self, id: plan.id) != nil,
                   "Disabling Plan B removes entry points and retains its records")
    }
}
#endif
