#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func canvasChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden canvas fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("canvas.sqlite"))
        let local = Workspace(database: db)
        let read = try Database(url: db.url)
        let board = try CanvasFixture.install(local)
        let project = board.cards[0], note = board.cards[1], sticky = board.cards[3], task = board.cards[4]
        func stored() throws -> CanvasBoard {
            guard let current = try read.get(CanvasBoard.self, id: board.id) else { throw DaymarkError("Missing canvas") }
            return current
        }
        func host<V: View>(_ view: V, width: CGFloat = 960, height: CGFloat = 704) async throws -> SnapshotWindow {
            let content = NSHostingView(rootView: view.frame(width: width, height: height)
                .environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = content
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(520))
            return panel
        }
        let widget = try await host(CanvasWidget(), width: 254, height: 196)
        defer { widget.orderOut(nil) }
        try await click(widget, x: 60, y: 184)
        try expect(local.page == .canvas && local.location.id == board.id, "Canvas widget opens the pictured board")
        try await click(widget, x: 127, y: 98)
        try expect(local.page == .projects && local.selection == project.reference?.id, "Canvas thumbnail opens the exact project")
        try await click(widget, x: 127, y: 146)
        try expect(local.location == Location(page: .canvas, id: board.id, section: .canvasCard(sticky.id)),
                   "A sticky thumbnail opens the exact card")
        try await click(widget, x: 43, y: 12)
        try expect(local.location == Location(page: .canvas, id: board.id, section: .canvasItems), "Canvas card count opens card list")
        try await click(widget, x: 118, y: 12)
        try expect(local.location == Location(page: .canvas, id: board.id, section: .canvasArrows), "Canvas arrow count opens connections")
        local.prefs.disabled.insert(.library)
        try await Task.sleep(for: .milliseconds(330))
        try await click(widget, x: 46, y: 125)
        try expect(local.location == Location(page: .canvas, id: board.id, section: .canvasCard(note.id)),
                   "A disabled note has no link to its original")
        local.prefs.disabled.remove(.library)
        widget.orderOut(nil)
        local.go(.canvas, id: board.id)
        let room = try await host(CanvasPage())
        defer { room.orderOut(nil) }
        try await click(room, x: 228, y: 505)
        try expect(local.page == .library && local.selection == note.reference?.id, "Open the linked note from a card")
        local.go(.canvas, id: board.id)
        try await Task.sleep(for: .milliseconds(360))
        try await click(room, x: 480, y: 353)
        try await canvasDrag(room, from: .init(x: 480, y: 353), to: .init(x: 536, y: 321))
        try expect(try stored().card(project.id)?.position == .init(56,32), "Drag commits the snapped center once")
        try await key(room, "z", code: 6, flags: .command)
        try expect(try stored().cards == board.cards, "Command-Z restores the earlier arrangement")
        try await click(room, x: 480, y: 353)
        if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: room.windowNumber, context: nil,
            characters: "\u{f703}", charactersIgnoringModifiers: "\u{f703}", isARepeat: false, keyCode: 124) {
            room.sendEvent(event)
        }
        try await Task.sleep(for: .milliseconds(350))
        try expect(try stored().card(project.id)?.position == .init(8,0), "Right Arrow nudges the selected card")
        try await key(room, "z", code: 6, flags: .command)
        try expect(try stored().cards == board.cards, "Undo restores a keyboard move")
        room.orderOut(nil)
        var pair: (UUID, UUID)?
        var camera: CanvasCamera?
        let surface = try await host(CanvasSourceView(board: board) { cards in
            CanvasSurface(board: board, cards: cards, selected: project.id, connecting: nil,
                          camera: Binding(get: { camera }, set: { camera = $0 })) { command in
                if case .link(let start, let end, _) = command { pair = (start, end) }
            }
        }, height: 656)
        defer { surface.orderOut(nil) }
        try await canvasDrag(surface, from: .init(x: 582, y: 353), to: .init(x: 816, y: 465))
        try expect(pair?.0 == project.id && pair?.1 == task.id, "Draw an arrow between two exact cards")
        try await canvasDrag(surface, from: .init(x: 300, y: 550), to: .init(x: 364, y: 478))
        try expect(camera?.center == CGPoint(x: -64, y: -72), "Dragging empty space pans without moving cards")
        surface.orderOut(nil)
        let current = try stored()
        let arrow = CanvasBoard.Arrow(from: note.id, to: sticky.id, label: "Inspiration")
        var applied: CanvasBoard?
        let confirm = try await host(CanvasSheet(request: CanvasRequest(.arrow(arrow), current)) { applied = $0; _ = $1 })
        defer { confirm.orderOut(nil) }
        try await key(confirm, "\r", code: 36, flags: [])
        try expect(try stored().arrows.contains(arrow) && applied?.arrows.last == arrow, "Return saves a labeled arrow")
        confirm.orderOut(nil)
        let reopened = Workspace(database: read)
        reopened.reload()
        try expect(reopened.item(CanvasBoard.self, id: board.id)?.arrows.last == arrow,
                   "Relaunch keeps canvas arrows")
    }

    private func canvasDrag(_ target: SnapshotWindow, from: CGPoint, to: CGPoint) async throws {
        guard target.frame.maxX < 0, target.frame.maxY < 0, target.alphaValue == 0 else {
            throw DaymarkError("Expected a hidden test window")
        }
        let now = ProcessInfo.processInfo.systemUptime
        func event(_ type: NSEvent.EventType, _ progress: CGFloat) throws -> NSEvent {
            let point = NSPoint(x: from.x + (to.x - from.x) * progress, y: from.y + (to.y - from.y) * progress)
            guard let result = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: now + progress * 0.2, windowNumber: target.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1) else { throw DaymarkError("Unable to create test drag") }
            return result
        }
        target.sendEvent(try event(.leftMouseDown, 0))
        for fraction: CGFloat in [0.25, 0.5, 0.75, 1] {
            try await Task.sleep(for: .milliseconds(50))
            target.sendEvent(try event(.leftMouseDragged, fraction))
        }
        target.sendEvent(try event(.leftMouseUp, 1))
        try await Task.sleep(for: .milliseconds(560))
    }
}
#endif
