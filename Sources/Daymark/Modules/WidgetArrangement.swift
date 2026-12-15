import AppKit
import SwiftUI
import DaymarkCore

/// The preview always starts from the same saved placement. Passing back
/// over a neighbour cannot push it an extra slot, and a cancelled drag
/// does not need to restore any stored state.
struct WidgetArrangement: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    var suppressMotion = false
    private var reduceMotion: Bool { systemReduceMotion || suppressMotion }
    let items: [BoardItem]
    let width: Double
    let height: Double
    var startItem: BoardItem?
    var remember: (BoardItem?) -> Void = { _ in }

    private struct Lift {
        let index: Int
        let original: WidgetMosaic
        let prefs: Preferences
        let item: BoardItem
        let grab: CGPoint
        var pointer: CGPoint
        var corner: CGPoint
        var target: WidgetPosition
        var preview: WidgetMosaic
    }

    @FocusState private var focused: Bool
    @StateObject private var scroller = PlacementScroller()
    @State private var measuredWidth = Double.infinity
    private var contentWidth: Double { min(measuredWidth, width) }
    private var offset: Double { scroller.offset }
    @State private var selected: BoardItem?
    @State private var lift: Lift?
    @State private var cancelled = false
    @GestureState private var dragging = false
    @Namespace private var viewport
    private let inset = 7.0
    private let barHeight = 42.0
    private var viewHeight: Double { max(1, height - barHeight - inset) }
    private var settle: Animation? { reduceMotion ? nil : .snappy(duration: 0.23, extraBounce: 0.06) }

    var body: some View {
        let saved = model.prefs.mosaic(width: width, items: items)
        let base = WidgetMosaic(width: width, sizes: items.map(model.prefs.size), positions: saved.positions)
            .fitting(width: contentWidth)
        let preview = lift?.preview ?? base
        VStack(spacing: inset) {
            toolbar(preview).frame(height: barHeight)
            ScrollView {
                surface(preview, base: base)
                    .padding(.vertical, inset)
                    .measureBoardWidth($measuredWidth)
                    .background(PlacementProbe(scroller: scroller))
            }
            .scrollClipDisabled().clipShape(Rectangle().inset(by: -4))
            .frame(width: width, height: viewHeight)
            .coordinateSpace(name: viewport)
            .onChange(of: offset) { _, value in
                if let lift { update(lift, point: lift.pointer, scroll: value) }
            }
            .focusable().focused($focused).focusEffectDisabled()
            .task {
                await Task.yield()
                guard !Task.isCancelled else { return }
                focused = true
                if let startItem, let index = items.firstIndex(of: startItem) {
                    select(index, on: base)
                }
            }
            .onChange(of: selected) { remember(selected) }
            .onKeyPress(keys: ["[", "]", .return]) { key in
                guard lift == nil, !items.isEmpty else { return .ignored }
                let order = base.bands.flatMap(\.tiles).map(\.index)
                let step = key.key == "[" ? -1 : 1
                let first = step < 0 ? order.count - 1 : 0
                let next = selected.flatMap { item in order.firstIndex(where: { items[$0] == item }) }
                    .map { ($0 + step + order.count) % order.count } ?? first
                select(order[next], on: base)
                return .handled
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { key in
                guard lift == nil, let selected, let i = items.firstIndex(of: selected) else { return .ignored }
                move(i, on: base, dx: key.key == .leftArrow ? -1 : key.key == .rightArrow ? 1 : 0,
                     dy: key.key == .upArrow ? -1 : key.key == .downArrow ? 1 : 0)
                return .handled
            }
            .onExitCommand {
                if lift != nil { cancel() }
                else { model.editingDashboard = false }
            }
        }
        .onChange(of: width) { cancel() }
        .onChange(of: height) { cancel() }
        .onChange(of: model.prefs) {
            if lift != nil { cancel() }
            if let selected, !items.contains(selected) { self.selected = nil }
        }
        .onChange(of: dragging) {
            if !dragging { lift = nil; cancelled = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in cancel() }
        .task(id: lift?.index) { await scrollAtEdge() }
    }

    private func toolbar(_ grid: WidgetMosaic) -> some View {
        HStack(spacing: 10) {
            if let index = selected.flatMap({ items.firstIndex(of: $0) }), let cell = grid.positions[index] {
                Image(systemName: "square.grid.3x3").foregroundStyle(.brand)
                Text("Column \(cell.column + 1)").monospacedDigit()
                Divider().frame(height: 14)
                Text("Row \(cell.row + 1)").monospacedDigit()
                if width > 680 && lift == nil {
                    Text(width > 785 ? "[ ] to select    Arrow keys to move" : "Arrow keys to move").foregroundStyle(.mutedInk)
                }
            } else {
                Label(width >= 650 ? "Drag a widget or press Return to select one" : "Drag to arrange",
                      systemImage: "hand.draw").foregroundStyle(.mutedInk)
            }
            Spacer(minLength: 0)
            if model.prefs.hasPositions(columns: grid.columns) {
                Button {
                    selected = nil
                    withAnimation(settle) { _ = model.compactWidgets(columns: grid.columns) }
                } label: {
                    if width > 560 { Label("Auto-fit", systemImage: "rectangle.grid.2x2") }
                    else { Image(systemName: "rectangle.grid.2x2") }
                }
                .accessibilityLabel("Auto-fit widgets")
                .help("Remove empty spaces in this column count. You can undo this.")
            }
            Button { model.modal = .board } label: {
                if width > 490 { Label("Choose widgets…", systemImage: "plus") }
                else { Image(systemName: "plus") }
            }
            .accessibilityLabel("Choose widgets").keyboardShortcut("e", modifiers: .command)
        }
        .font(.system(size: 12, weight: .medium)).lineLimit(1)
        .padding(.horizontal, 12).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.brand.opacity(0.07), in: RoundedRectangle(cornerRadius: 11))
        .disabled(lift != nil)
    }

    private func surface(_ grid: WidgetMosaic, base: WidgetMosaic) -> some View {
        let pitch = WidgetMosaic.pitch
        let end = max(base.height + 2 * pitch, grid.height, viewHeight - inset * 2)
        let tiles = grid.bands.flatMap(\.tiles).filter { tile in
            guard items.indices.contains(tile.index) else { return false }
            let y = grid.y(tile)
            return lift?.index == tile.index || (y + tile.size.height > offset - pitch && y < offset + viewHeight + pitch)
        }
        return ZStack(alignment: .topLeading) {
            PlacementGuides(grid: grid, offset: offset, viewHeight: viewHeight)
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { point in
                    guard let selected, let i = items.firstIndex(of: selected), lift == nil else { return }
                    let target = WidgetPosition(column: Int(point.x / (base.unit + WidgetMosaic.gap)),
                                                row: Int(point.y / WidgetMosaic.pitch))
                    place(i, on: base, target: target)
                }
            if let lift, let tile = tiles.first(where: { $0.index == lift.index }) {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .fill(Color.brand.opacity(0.14))
                    .overlay {
                        RoundedRectangle(cornerRadius: 17, style: .continuous)
                            .strokeBorder(Color.brand, style: StrokeStyle(lineWidth: 2.5, dash: [7, 4]))
                    }
                    .frame(width: grid.width(tile), height: tile.size.height)
                    .offset(x: grid.x(tile), y: grid.y(tile)).animation(settle, value: lift.target)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            ForEach(tiles) { tile in
                card(tile, grid: grid, base: base)
            }
        }
        .frame(width: contentWidth, height: end, alignment: .topLeading)
    }

    private func card(_ tile: WidgetMosaic.Tile, grid: WidgetMosaic, base: WidgetMosaic) -> some View {
        let i = tile.index, item = items[i]
        let lifted = lift?.index == i
        let origin = lift.flatMap { $0.index == i ? $0.corner : nil } ?? CGPoint(x: grid.x(tile), y: grid.y(tile))
        return ArrangingWidget(module: item, selected: selected == item, lifted: lifted) { dx, dy in
            move(i, on: base, dx: dx, dy: dy)
        }
        .frame(width: grid.width(tile), height: tile.size.height)
        .modifier(WidgetJiggle(phase: i, enabled: !reduceMotion && !lifted && selected != item && model.modal == nil))
        .scaleEffect(lifted && !reduceMotion ? 1.025 : 1)
        .shadow(color: .black.opacity(lifted ? 0.19 : 0), radius: 12, y: 6)
        .opacity(lifted ? 0.90 : 1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item.title(in: model) ?? item.noun)
        .accessibilityValue("Column \(tile.column + 1), row \(tile.row + 1)")
        .accessibilityAddTraits(selected == item ? .isSelected : [])
        .simultaneousGesture(TapGesture().onEnded {
            if items.contains(item) { selected = item; focused = true }
        })
        .gesture(gesture(i, tile: tile, base: base))
        .offset(x: origin.x, y: origin.y)
        .animation(lifted ? nil : settle, value: origin)
        .zIndex(lifted ? 5 : 1)
    }

    private func gesture(_ i: Int, tile: WidgetMosaic.Tile, base: WidgetMosaic) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named(viewport))
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { value in
                guard !cancelled, items.indices.contains(i) else { return }
                let original = CGPoint(x: base.x(tile), y: base.y(tile))
                let grab = CGPoint(x: value.startLocation.x - original.x,
                                   y: value.startLocation.y + offset - inset - original.y)
                let start = lift ?? Lift(index: i, original: base, prefs: model.prefs, item: items[i],
                                         grab: grab, pointer: value.location, corner: original,
                                         target: .init(column: tile.column, row: tile.row), preview: base)
                guard start.index == i else { return }
                selected = start.item
                focused = true
                update(start, point: value.location, scroll: offset)
            }
            .onEnded { value in
                defer { lift = nil; cancelled = false }
                guard !cancelled, let current = lift, current.index == i, current.prefs == model.prefs,
                      items == model.prefs.visibleBoard, items.indices.contains(i), items[i] == current.item,
                      CGRect(x: 0, y: 0, width: contentWidth, height: viewHeight).contains(value.location) else { return }
                let corner = position(value.location, grab: current.grab, scroll: offset)
                let cell = current.original.target(for: i, x: corner.x, y: corner.y)
                place(i, on: current.original, target: cell)
            }
    }

    private func position(_ point: CGPoint, grab: CGPoint, scroll: Double) -> CGPoint {
        CGPoint(x: point.x - grab.x, y: point.y + scroll - grab.y - inset)
    }

    private func update(_ current: Lift, point: CGPoint, scroll: Double) {
        var next = current
        next.pointer = point
        next.corner = position(point, grab: current.grab, scroll: scroll)
        let cell = current.original.target(for: current.index, x: next.corner.x, y: next.corner.y)
        if cell != current.target {
            next.target = cell
            next.preview = current.original.placing(current.index, at: cell)
        }
        lift = next
    }

    private func select(_ index: Int, on grid: WidgetMosaic) {
        guard items.indices.contains(index), let cell = grid.positions[index] else { return }
        selected = items[index]
        reveal(index, row: cell.row)
    }

    private func reveal(_ index: Int, row: Int) {
        let top = Double(row) * WidgetMosaic.pitch
        let bottom = top + model.prefs.size(items[index]).height + inset * 2
        if top < offset { scroller.move(by: top - offset) }
        else if bottom > offset + viewHeight {
            scroller.move(by: min(top - offset, bottom - offset - viewHeight))
        }
    }

    private func move(_ index: Int, on grid: WidgetMosaic, dx: Int, dy: Int) {
        guard let start = grid.positions[index] else { return }
        place(index, on: grid, target: WidgetPosition(column: start.column + dx, row: start.row + dy))
    }

    private func place(_ index: Int, on grid: WidgetMosaic, target: WidgetPosition) {
        guard items.indices.contains(index), items == model.prefs.visibleBoard else { return }
        let moved = grid.placing(index, at: target)
        guard let cell = moved.positions[index], cell != grid.positions[index] else { return }
        selected = items[index]
        focused = true
        if model.placeWidget(items[index], in: moved, items: items) {
            Task { @MainActor in
                await Task.yield()
                if items.indices.contains(index) { reveal(index, row: cell.row) }
            }
        }
    }

    private func cancel() {
        cancelled = dragging
        lift = nil
    }

    private func scrollAtEdge() async {
        while !Task.isCancelled, let lift {
            let point = lift.pointer
            if point.x >= 0, point.x <= contentWidth, point.y >= 0, point.y <= viewHeight {
                let margin = min(60, viewHeight * 0.17)
                let dy = max(0, point.y - viewHeight + margin) - max(0, margin - point.y)
                if abs(dy) > 1 { scroller.move(by: dy * 0.28) }
            }
            do { try await Task.sleep(for: .milliseconds(25)) } catch { return }
        }
    }
}

@MainActor
private final class PlacementScroller: ObservableObject {
    weak var probe: NSView?
    @Published private(set) var offset = 0.0

    func connect(_ view: NSView) {
        probe = view
        guard let clip = view.enclosingScrollView?.contentView else { return }
        NotificationCenter.default.removeObserver(self)
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(didScroll),
                                                name: NSView.boundsDidChangeNotification, object: clip)
        didScroll()
    }

    @objc private func didScroll() {
        guard let clip = probe?.enclosingScrollView?.contentView else { return }
        let y = clip.bounds.minY
        if offset != y { offset = y }
    }

    func move(by distance: Double) {
        guard let view = probe?.enclosingScrollView, let document = view.documentView else { return }
        let clip = view.contentView
        let top = min(max(0, clip.bounds.minY + distance), max(0, document.bounds.height - clip.bounds.height))
        guard abs(top - clip.bounds.minY) > 0.1 else { return }
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: top))
        view.reflectScrolledClipView(clip)
        didScroll()
    }
}

private struct PlacementProbe: NSViewRepresentable {
    let scroller: PlacementScroller
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        scroller.probe = view
        DispatchQueue.main.async { scroller.connect(view) }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
