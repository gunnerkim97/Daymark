import SwiftUI
import DaymarkCore

/// The diagram mirrors the real board coordinates. It is deliberately
/// title-free, so a disabled source cannot leak through a miniature.
struct CanvasOverview: View {
    let board: CanvasBoard
    var details: [CanvasCardData] = []
    var open: ((CanvasCardData) -> Void)?
    var background: (() -> Void)?

    var body: some View {
        GeometryReader { area in
            let size = area.size
            let camera = CanvasCamera.fit(board.cards, in: size, margin: size.width < 110 ? 5 : 12, maximum: 0.58)
            let boxes = Dictionary(uniqueKeysWithValues: board.cards.map { ($0.id, camera.rect($0.position.cg, in: size)) })
            let links = CanvasConnection.links(in: boxes, arrows: board.arrows, zoom: camera.zoom)
            let action = Dictionary(uniqueKeysWithValues: details.map { ($0.id, $0) })
            ZStack(alignment: .topLeading) {
                if let background {
                    Button(action: background) {
                        Color.clear.frame(width: size.width, height: size.height).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Open \(board.title)")
                }
                CanvasDots(camera: camera)
                CanvasWires(links: links, zoom: camera.zoom)
                if board.cards.isEmpty {
                    Label("Open board", systemImage: "arrow.up.right")
                        .font(.callout).foregroundStyle(.brand)
                        .frame(width: size.width, height: size.height)
                        .allowsHitTesting(false)
                }
                ForEach(board.cards) { card in
                    if let box = boxes[card.id] {
                        let item = action[card.id]
                        let tint: Color = item?.color ?? card.reference?.kind.tint ?? card.ink.color
                        let tile = CanvasMiniTile(card: card, tint: tint, size: box.size)
                        if let open, let item {
                            Button { open(item) } label: {
                                tile.contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help(item.title).accessibilityLabel(item.title)
                            .position(x: box.midX, y: box.midY)
                        } else {
                            tile.position(x: box.midX, y: box.midY).accessibilityHidden(true).allowsHitTesting(false)
                        }
                    }
                }
            }.frame(width: size.width, height: size.height)
        }
        .background(Color.mutedInk.opacity(0.055), in: RoundedRectangle(cornerRadius: 11))
        .clipShape(RoundedRectangle(cornerRadius: 11))
    }
}

struct CanvasMiniTile: View {
    let card: CanvasBoard.Card
    let tint: Color
    let size: CGSize
    @State private var hover = false
    var body: some View {
        let width = size.width, height = size.height
        let radius = width * 0.12
        let paper: Color = card.reference == nil ? card.ink.paper : .paper
        return Canvas { context, size in
            let box = CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)
            let path = Path(roundedRect: box, cornerRadius: radius)
            context.fill(path, with: .color(paper))
            context.stroke(path, with: .color(tint.opacity(hover ? 0.95 : 0.48)), lineWidth: hover ? 1.6 : 1)
            let x = width * 0.13, y = height * 0.19
            let dot = CGRect(x: x, y: y, width: width * 0.14, height: width * 0.14)
            context.fill(Path(ellipseIn: dot), with: .color(tint.opacity(0.88)))
            let top = CGRect(x: x + width * 0.2, y: y + width * 0.035, width: width * 0.49, height: height * 0.12)
            context.fill(Path(roundedRect: top, cornerRadius: height * 0.06), with: .color(tint.opacity(0.60)))
            let lower = CGRect(x: x, y: height * 0.6, width: width * 0.58, height: height * 0.1)
            context.fill(Path(roundedRect: lower, cornerRadius: height * 0.05), with: .color(tint.opacity(0.32)))
        }
        .frame(width: max(1, width), height: max(1, height))
        .onHover { hover = $0 }
    }
}

struct CanvasWidget: View {
    @EnvironmentObject private var model: Workspace
    @State private var creating = false
    var body: some View {
        let boards = model.items(CanvasBoard.self)
        return Group {
            if let board = model.preferredCanvas(boards) {
                CanvasSourceView(board: board) { cards in
                    GeometryReader { area in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 4) {
                                Button { model.go(.canvas, id: board.id) } label: {
                                    Text(board.title).font(.system(size: 15, weight: .semibold))
                                        .lineLimit(1).help(board.title)
                                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                if boards.count > 1 {
                                    Menu {
                                        ForEach(boards) { item in
                                            Button(item.title, systemImage: board.id == item.id ? "checkmark" : "square.on.square") {
                                                model.useCanvasWidget(item)
                                            }
                                        }
                                    } label: { Image(systemName: "chevron.up.chevron.down") }
                                        .menuIndicator(.hidden).fixedSize().accessibilityLabel("Choose canvas for Dashboard")
                                }
                            }.frame(height: 23)
                            HStack(spacing: 14) {
                                CanvasOverview(board: board, details: cards, open: { open($0, board: board) },
                                               background: { model.go(.canvas, id: board.id) })
                                if area.size.width >= 420, !cards.isEmpty {
                                    VStack(alignment: .leading, spacing: 8) {
                                        ForEach(cards.prefix(3)) { item in
                                            Button { open(item, board: board) } label: {
                                                HStack(spacing: 7) {
                                                    Image(systemName: item.symbol).foregroundStyle(item.color)
                                                        .frame(width: 18)
                                                    Text(item.title).lineLimit(2).multilineTextAlignment(.leading)
                                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                            }.buttonStyle(.plain).help(item.title)
                                        }
                                    }.frame(width: min(245, area.size.width * 0.44))
                                }
                            }
                            HStack(spacing: 8) {
                                Button { model.go(.canvas, id: board.id, section: .canvasItems) } label: {
                                    InfoTag(cards.count == 1 ? "1 card" : "\(cards.count) cards",
                                            symbol: "square.on.square", color: .tide)
                                }.buttonStyle(.plain)
                                Button { model.go(.canvas, id: board.id, section: .canvasArrows) } label: {
                                    let count = board.arrows.count
                                    InfoTag(count == 1 ? "1 arrow" : "\(count) arrows", symbol: "arrow.right", color: .iris)
                                }.buttonStyle(.plain)
                            }.frame(height: 24)
                        }
                    }
                }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "square.on.square").font(.system(size: 24)).foregroundStyle(.tide)
                    Text("Connect work visually").font(.headline)
                    Button("New canvas", systemImage: "plus") { creating = true }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.sheet(isPresented: $creating) {
            CanvasSheet(request: CanvasRequest(.create(false))) { board, _ in model.go(.canvas, id: board.id) }
        }
    }

    private func open(_ item: CanvasCardData, board: CanvasBoard) {
        if let ref = item.card.reference, !item.unavailable {
            model.openCanvasRecord(ref)
        } else {
            model.go(.canvas, id: board.id, section: .canvasCard(item.id))
        }
    }
}
