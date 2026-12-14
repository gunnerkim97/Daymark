import SwiftUI
import DaymarkCore

enum CanvasAction {
    case choose(UUID?), open(UUID), locate(UUID), edit(UUID), remove(UUID), useMap(UUID)
    case move(UUID, CanvasBoard.Point, UUID)
    case startArrow(UUID), link(UUID, UUID, UUID), editArrow(CanvasBoard.Arrow)
    case sticky(CanvasBoard.Point), add
}

struct CanvasSurface: View {
    @EnvironmentObject private var model: Workspace
    let board: CanvasBoard
    let cards: [CanvasCardData]
    let selected: UUID?
    let connecting: UUID?
    @Binding var camera: CanvasCamera?
    let action: (CanvasAction) -> Void
    @State private var hover: UUID?
    @State private var movement: Movement?
    @State private var wire: Wire?
    @FocusState private var focused: Bool

    private struct Movement {
        let revision: UUID
        let id: UUID
        let origin: CGPoint
        let zoom: CGFloat
        var point: CGPoint
    }
    private struct Wire {
        let revision: UUID
        let id: UUID
        var point: CGPoint
    }
    private var chosen: CanvasCardData? { cards.first { $0.id == selected } }

    var body: some View {
        GeometryReader { frame in
            let size = CGSize(width: frame.size.width, height: max(1, frame.size.height - 50))
            let view = camera ?? CanvasCamera.fit(board.cards, in: size, margin: 32)
            VStack(spacing: 0) {
                drawing(view, size: size)
                    .focusable().focused($focused).focusEffectDisabled()
                    .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                        nudge(press, view: view)
                    }
                    .onKeyPress(.return) {
                        if let selected { action(.open(selected)); return .handled }
                        return .ignored
                    }
                    .onKeyPress(.escape) {
                        guard selected != nil || connecting != nil else { return .ignored }
                        movement = nil
                        wire = nil
                        action(.choose(nil))
                        return .handled
                    }
                    .onChange(of: selected) { if selected != nil { focused = true } }
                Divider().frame(height: 1)
                dock(view: view, width: size.width)
                    .frame(maxWidth: .infinity).frame(height: 49).background(.paper)
            }
        }
        .background(Color.mutedInk.opacity(0.035))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.line).allowsHitTesting(false))
    }


    private func drawing(_ view: CanvasCamera, size: CGSize) -> some View {
        let boxes = Dictionary(uniqueKeysWithValues: cards.map { item -> (UUID, CGRect) in
            let p = movement.flatMap { $0.id == item.id ? $0.point : nil } ?? item.card.position.cg
            return (item.id, view.rect(p, in: size))
        })
        let links = CanvasConnection.links(in: boxes, arrows: board.arrows, zoom: view.zoom)
        let drop = wire.flatMap { hit($0, boxes: boxes) }
        let stage = CGRect(origin: .zero, size: size).insetBy(dx: -20, dy: -20)
        return ZStack(alignment: .topLeading) {
            CanvasPad { input in
                switch input {
                case .drag: break
                case .pan(let shift): camera = (camera ?? view).pan(shift)
                case .magnify(let factor, let point):
                    camera = (camera ?? view).magnify(factor, at: point, in: size)
                case .click(let point, let twice):
                    focused = true
                    action(.choose(nil))
                    if twice { action(.sticky(CanvasBoard.Point(view.world(point, in: size), snap: 8))) }
                }
            }.frame(width: size.width, height: size.height)
            CanvasDots(camera: view)
            CanvasWires(links: links, zoom: view.zoom, selected: movement?.id ?? connecting ?? selected)
            if let wire, let origin = boxes[wire.id] {
                Path { path in
                    path.move(to: CGPoint(x: origin.midX, y: origin.midY))
                    path.addLine(to: wire.point)
                }.stroke(Color.tide, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [5,5]))
                    .allowsHitTesting(false)
            }
            ForEach(links) { link in
                if stage.contains(link.label), view.zoom >= 0.48, link.space >= 32,
                   !link.arrow.label.isEmpty || (selected != nil && (link.arrow.from == selected || link.arrow.to == selected)) {
                    arrowButton(link)
                }
            }
            ForEach(cards) { item in
                if let box = boxes[item.id], stage.intersects(box) || item.id == movement?.id {
                    tile(item, box: box, view: view, size: size, boxes: boxes, drop: drop)
                }
            }
        }
        .frame(width: size.width, height: size.height).clipped()
    }

    private func hit(_ wire: Wire, boxes: [UUID: CGRect]) -> UUID? {
        cards.reversed().first { $0.id != wire.id && boxes[$0.id]?.contains(wire.point) == true }?.id
    }

    private func arrowButton(_ link: CanvasConnection) -> some View {
        let active = link.arrow.from == selected || link.arrow.to == selected
        return Button { action(.editArrow(link.arrow)) } label: {
            Group {
                if link.arrow.label.isEmpty { Image(systemName: "pencil") }
                else { Text(link.arrow.label).lineLimit(1) }
            }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(active ? Color.brand : Color.mutedInk)
            .padding(.horizontal, 7).frame(height: 21)
            .background(.paper, in: Capsule())
            .overlay(Capsule().strokeBorder(active ? Color.brand.opacity(0.48) : Color.line))
            .contentShape(Capsule())
        }.buttonStyle(.plain)
            .frame(maxWidth: max(22, link.space)).position(link.label)
            .accessibilityLabel(link.arrow.label.isEmpty ? "Edit arrow" : "Edit arrow \(link.arrow.label)")
            .help(link.arrow.label.isEmpty ? "Edit arrow" : link.arrow.label)
    }

    private func tile(_ data: CanvasCardData, box: CGRect, view: CanvasCamera, size: CGSize,
                      boxes: [UUID: CGRect], drop: UUID?) -> some View {
        let active = selected == data.id || movement?.id == data.id
        let highlighted = drop == data.id || (connecting != nil && connecting != data.id && hover == data.id)
        let full = view.zoom >= 0.45
        return ZStack {
            Group {
                if view.zoom >= 0.79 {
                    CanvasCardTile(data: data, selected: active, accented: highlighted, hovering: hover == data.id)
                        .scaleEffect(view.zoom)
                } else if full {
                    CanvasSmallTile(data: data, size: box.size, selected: active, accented: highlighted, hovering: hover == data.id)
                } else {
                    CanvasMiniTile(card: data.card, tint: data.color, size: box.size)
                        .overlay(RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(active || highlighted ? Color.brand : .clear, lineWidth: 2))
                }
            }
            .frame(width: box.width, height: box.height)
            .contentShape(Rectangle())
            .overlay {
                CanvasPad(card: true) { input in
                    switch input {
                    case .click(_, let twice):
                        focused = true
                        if connecting == nil, twice { action(.open(data.id)) }
                        else { action(.choose(data.id)) }
                    case .drag(_, let delta, let ended):
                        moveCard(data, delta, view, ended: ended)
                    case .pan(let delta): camera = (camera ?? view).pan(delta)
                    case .magnify(let factor, let point):
                        let cursor = CGPoint(x: box.minX + point.x, y: box.minY + point.y)
                        camera = (camera ?? view).magnify(factor, at: cursor, in: size)
                    }
                }
            }
            .accessibilityAction { action(.choose(data.id)) }
            .accessibilityAction(named: "Open") { action(.open(data.id)) }
            .accessibilityAction(named: "Move") { action(.edit(data.id)) }
            .accessibilityAction(named: "Connect") { action(.startArrow(data.id)) }
            if full && !data.unavailable && connecting == nil && wire == nil {
                Button { action(.open(data.id)) } label: {
                    Color.clear.frame(width: max(22, 27 * view.zoom), height: max(22, 27 * view.zoom)).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .offset(x: box.width / 2 - max(14, 20 * view.zoom), y: -box.height / 2 + max(14, 20 * view.zoom))
                    .help(data.card.reference == nil ? "Edit sticky note" : "Open \(data.kind.lowercased())")
                    .accessibilityLabel("Open \(data.title)")
            }
            if full && active && connecting == nil && movement == nil {
                Circle().fill(.tide).frame(width: 20, height: 20)
                    .overlay(Image(systemName: "arrow.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.paper))
                    .overlay(Circle().strokeBorder(.paper, lineWidth: 1.4))
                    .frame(width: 26, height: 26).contentShape(Circle())
                    .overlay {
                        CanvasPad(card: true) { input in
                            switch input {
                            case .click: action(.startArrow(data.id))
                            case .drag(let start, let delta, let ended):
                                let point = CGPoint(x: box.maxX - 15 + start.x + delta.width,
                                                    y: box.midY - 13 + start.y + delta.height)
                                drawWire(data, point, boxes, ended: ended)
                            case .pan(let delta): camera = (camera ?? view).pan(delta)
                            case .magnify(let factor, _): camera = (camera ?? view).magnify(factor)
                            }
                        }
                    }
                    .offset(x: box.width / 2 - 2)
                    .help("Drag to another card or click to connect")
                    .accessibilityLabel("Draw an arrow").accessibilityAddTraits(.isButton)
            }
        }
        .frame(width: box.width, height: box.height)
        .contextMenu { CanvasItemMenu(data: data, action: action) }
        .onHover { if $0 { hover = data.id } else if hover == data.id { hover = nil } }
        .position(x: box.midX, y: box.midY).zIndex(active ? 3 : hover == data.id ? 2 : 1)
    }

    private func moveCard(_ data: CanvasCardData, _ delta: CGSize, _ view: CanvasCamera, ended: Bool) {
        guard connecting == nil, wire == nil else { return }
        if movement == nil, !ended {
            camera = view
            movement = Movement(revision: board.revision, id: data.id, origin: data.card.position.cg,
                                zoom: view.zoom, point: data.card.position.cg)
        }
        guard var current = movement, current.id == data.id else { return }
        current.point = CGPoint(x: current.origin.x + delta.width / current.zoom,
                                y: current.origin.y + delta.height / current.zoom)
        if ended {
            movement = nil
            action(.move(data.id, CanvasBoard.Point(current.point, snap: 8), current.revision))
            focused = true
        } else { movement = current }
    }

    private func drawWire(_ data: CanvasCardData, _ point: CGPoint, _ boxes: [UUID: CGRect], ended: Bool) {
        if wire == nil, !ended { wire = Wire(revision: board.revision, id: data.id, point: point) }
        guard var draft = wire, draft.id == data.id else { return }
        draft.point = point
        if ended {
            wire = nil
            if let drop = hit(draft, boxes: boxes) { action(.link(data.id, drop, draft.revision)) }
        } else { wire = draft }
    }

    private func nudge(_ key: KeyPress, view: CanvasCamera) -> KeyPress.Result {
        guard movement == nil, wire == nil, connecting == nil else { return .ignored }
        let amount = key.modifiers.contains(.shift) ? 32 : 8
        let dx = key.key == .leftArrow ? -amount : key.key == .rightArrow ? amount : 0
        let dy = key.key == .upArrow ? -amount : key.key == .downArrow ? amount : 0
        if let item = chosen {
            camera = view
            action(.move(item.id, item.card.position.shifted(dx, dy), board.revision))
        } else {
            camera = view.pan(CGSize(width: -dx * 4, height: -dy * 4))
        }
        return .handled
    }

    private func dock(view: CanvasCamera, width: CGFloat) -> some View {
        return HStack(spacing: 8) {
            if connecting != nil || wire != nil {
                Label("Choose another card", systemImage: "arrow.right").foregroundStyle(.tide).lineLimit(1)
                Button("Cancel") { wire = nil; action(.choose(nil)) }
            } else if let item = chosen {
                if !item.unavailable {
                    Button(item.card.reference == nil ? "Edit note" : "Open", systemImage: item.card.reference == nil ? "pencil" : "arrow.up.right") {
                        action(.open(item.id))
                    }
                }
                Button("Connect", systemImage: "arrow.right") { action(.startArrow(item.id)) }
                    .disabled(cards.count < 2)
                    .help("Choose another card for this arrow")
                Menu { CanvasItemMenu(data: item, action: action) } label: { Image(systemName: "ellipsis") }
                    .menuIndicator(.hidden).fixedSize().accessibilityLabel("More card actions")
            } else if width < 700 {
                Label("Drag to pan", systemImage: "hand.draw").foregroundStyle(.mutedInk)
            } else {
                Label("Drag to pan. Double-click for a sticky note.", systemImage: "hand.draw")
                    .foregroundStyle(.mutedInk).lineLimit(1)
            }
            Spacer(minLength: 4)
            HStack(spacing: 3) {
                IconButton("Zoom out", "minus.magnifyingglass") { camera = view.magnify(0.8) }.disabled(view.zoom <= 0.01)
                Button { camera = CanvasCamera(center: view.center, zoom: 1) } label: {
                    Text("\(Int((view.zoom * 100).rounded()))%").monospacedDigit().lineLimit(1).frame(width: 43)
                }.buttonStyle(.plain).help("Actual size")
                IconButton("Zoom in", "plus.magnifyingglass") { camera = view.magnify(1.25) }.disabled(view.zoom >= 1.85)
                Divider().frame(height: 16).padding(.horizontal, 4)
                IconButton("Fit all cards", "arrow.up.left.and.arrow.down.right") { camera = nil }
            }
        }.padding(.horizontal, 12)
    }
}
