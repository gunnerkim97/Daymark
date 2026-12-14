#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func firstTaskChecks() async throws {
        guard model.isPreview, window is SnapshotWindow, NSApp.activationPolicy() == .accessory else {
            throw DaymarkError("First task checks require an isolated preview.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("First.sqlite"))
        let local = Workspace(database: db)

        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let root = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: root.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.workspace = local
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.contentView = root
            panel.setFrameOrigin(NSPoint(x: -15000, y: -15000))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(360))
            return panel
        }
        func card(_ text: String, width: CGFloat = 234) async throws -> SnapshotWindow {
            try await host(FirstTask(initial: text).frame(width: width, height: 200))
        }
        func submit(_ panel: SnapshotWindow, y: CGFloat = 114) async throws {
            try await click(panel, x: 55, y: y)
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                    characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) else {
                throw DaymarkError("Couldn’t synthesize Return")
            }
            panel.sendEvent(event)
            try await Task.sleep(for: .milliseconds(200))
        }
        let plain = try await card("Read the proof")
        try await submit(plain, y: 97)
        try expect(local.tasks.count == 1 && local.tasks.first?.title == "Read the proof" &&
                   local.tasks.first?.day == Calendar.current.startOfDay(for: Date()), "Return adds one ordinary title for today")
        local.undoNotice()
        try expect(local.tasks.isEmpty, "Undo removes the task created on the Today card")
        plain.orderOut(nil)

        let korean = "교정본 검토 내일 오후 3시 45m #인쇄"
        let dated = try await card(korean)
        try await submit(dated)
        guard case .todayCapture(let received) = local.modal else { throw DaymarkError("Expected the shortcut review.") }
        try expect(received == korean && local.tasks.isEmpty, "Today passes Korean shortcuts to review without saving")
        dated.orderOut(nil)
        local.modal = nil
        let review = try await host(QuickCapture(initial: received, fromToday: true))
        try await key(review, "\r", code: 36, flags: [])
        let tomorrow = Planner().addingDays(1, to: local.now)
        let saved = local.tasks.first
        try expect(saved?.day == tomorrow && saved?.minute == 900 && saved?.title == "교정본 검토" &&
                   saved?.duration == 45 && saved?.tags == ["인쇄"], "Review preserves the chosen date, time, estimate and Korean tag")
        local.undoNotice()
        review.orderOut(nil)

        let pasted = "Review tomorrow 45m\n  - Read the caption\nSend to Mina"
        let list = try await card(pasted, width: 612)
        try await submit(list)
        guard case .batch(nil, let batch) = local.modal else { throw DaymarkError("The lines must enter batch review.") }
        try expect(batch == pasted && local.tasks.isEmpty, "Checklist indentation reaches list review unchanged")
        local.modal = nil
        list.orderOut(nil)

        let tag = try await host(QuickCapture(initial: "Proof #print", fromToday: true))
        try await key(tag, "\r", code: 36, flags: [])
        try expect(local.tasks.first?.day == Calendar.current.startOfDay(for: local.now) && local.tasks.first?.tags == ["print"],
                   "A tag without a date keeps the Today card destination")
        local.undoNotice()
        tag.orderOut(nil)
        let deadline = try await host(QuickCapture(initial: "Proof due tomorrow", fromToday: true))
        try await key(deadline, "\r", code: 36, flags: [])
        try expect(local.tasks.first?.deadline == tomorrow && local.tasks.first?.day == nil, "A deadline alone still belongs in Inbox")
        local.undoNotice()
        deadline.orderOut(nil)

        let literal = try await card("Discuss Friday")
        try await click(literal, x: 146, y: 34)
        try expect(local.tasks.first?.title == "Discuss Friday" && local.tasks.first?.day == Calendar.current.startOfDay(for: local.now),
                   "Keep as title retains a literal weekday")
        literal.orderOut(nil)
        let reader = try Database(url: db.url)
        try expect(try reader.all(WorkItem.self).count == 1, "Only the confirmed task survives reopening")
    }
}
#endif
