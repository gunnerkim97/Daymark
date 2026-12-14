import SwiftUI
import DaymarkCore

struct AtlasPlot {
    struct Mark: Identifiable {
        let id: String
        let title: String
        let glyph: String
        let tint: Color
        let point: MemoryAtlasPoint
        let selected: Bool
        let primary: Bool
        let fact: MemoryFact
        let entity: MemoryEntity?
        var rank: Int?
        var score: Double?
        var matchLabel: String?
        var highlighted: MemoryFact?

        // A click cycles node links. A context action addresses the
        // already highlighted assertion when the node belongs to it.
        var contextItem: MemoryFact { highlighted ?? fact }

        var diameter: CGFloat { primary ? 44 : (rank == nil ? 34 : 30) }
    }

    struct Segment {
        let fact: MemoryFact
        let first: Int
        let last: Int
        let selected: Bool
    }

    let marks: [Mark]
    let segments: [Segment]
    let semantic: Bool

    init(_ scene: MemoryAtlasScene, selected: MemoryFact) {
        let layout = scene.positions()
        let lookup = Dictionary(uniqueKeysWithValues: scene.entities.enumerated().map { ($1.id, $0) })
        marks = scene.entities.enumerated().map { index, entity in
            let active = entity.id == selected.subject.id || entity.id == selected.object.id
            return Mark(id: entity.id, title: entity.name, glyph: entity.kind.atlasSymbol, tint: entity.kind.atlasColor,
                        point: layout[index], selected: active, primary: index == 0,
                        fact: scene.next(at: entity.id, after: selected.id) ?? selected, entity: entity,
                        highlighted: active ? selected : nil)
        }
        segments = scene.strokes(highlighting: selected.id).reversed().compactMap { item in
            guard let a = lookup[item.subject.id], let b = lookup[item.object.id] else { return nil }
            return Segment(fact: item, first: a, last: b, selected: item.id == selected.id)
        }
        semantic = false
    }

    init(center: MemoryFact, matches: [MemoryNeighbor], start: Int, selected: MemoryFact) {
        let layout = MemoryAtlasPoint.similarity(matches)
        let reference = Mark(id: center.id, title: center.atlasStatement, glyph: "scope", tint: .iris,
                             point: layout[0], selected: selected.id == center.id, primary: true, fact: center, entity: nil)
        let endpoints = matches.flatMap { [$0.fact.subject.id, $0.fact.object.id] }
        let repeats = Dictionary(grouping: endpoints, by: { $0 }).mapValues(\.count)
        func frequency(_ entity: MemoryEntity) -> Int {
            if entity.id == center.subject.id || entity.id == center.object.id { return Int.max }
            return repeats[entity.id, default: 0]
        }
        marks = [reference] + matches.enumerated().map { index, item in
            Mark(id: item.id, title: item.fact.atlasStatement, glyph: item.fact.category.atlasSymbol, tint: .iris,
                 point: layout[index + 1], selected: item.id == selected.id, primary: false, fact: item.fact,
                 entity: nil, rank: start + index + 1, score: item.match.semantic,
                 matchLabel: frequency(item.fact.subject) > frequency(item.fact.object)
                    ? item.fact.object.name : item.fact.subject.name)
        }
        segments = []
        semantic = true
    }
}

struct AtlasCamera: Equatable {
    var zoom: CGFloat = 1
    var translation = CGSize.zero

    func moving(in size: CGSize, by amount: CGSize = .zero, factor: CGFloat = 1, pivot: UnitPoint = .center) -> Self {
        let level = min(4, max(1, zoom * factor))
        let ratio = level / zoom
        func axis(_ extent: CGFloat, _ current: CGFloat, _ moved: CGFloat, _ focus: CGFloat) -> CGFloat {
            let edge = extent * (level - 0.7) * 0.5
            let shifted = current * ratio + moved + (focus - 0.5) * extent * (1 - ratio)
            return min(edge, max(-edge, shifted))
        }
        return Self(zoom: level, translation: CGSize(
            width: axis(size.width, translation.width, amount.width, pivot.x),
            height: axis(size.height, translation.height, amount.height, pivot.y)))
    }
}

struct AtlasFrame {
    let size: CGSize
    let camera: AtlasCamera
    let semantic: Bool
    var titleWidth: CGFloat { min(146, max(76, size.width * 0.247)) }
    var center: CGPoint {
        CGPoint(x: size.width / 2 + camera.translation.width,
                y: size.height / 2 + camera.translation.height - (semantic ? 0 : 15))
    }
    // Uniform scaling keeps cosine distances comparable in every direction.
    private var circleRadius: CGFloat { max(0, min(size.width / 2 - 76, size.height / 2 - 22)) }
    var rx: CGFloat { (semantic ? circleRadius : max(0, size.width / 2 - titleWidth / 2 - 7)) * camera.zoom }
    var ry: CGFloat { (semantic ? circleRadius : max(0, size.height / 2 - 52)) * camera.zoom }
    func labelWidth(_ mark: AtlasPlot.Mark) -> CGFloat {
        guard semantic else { return titleWidth }
        let space = size.width / 2 - abs(mark.point.x * circleRadius) - 33
        return min(186, max(43, space + (camera.zoom - 1) * 85))
    }

    func point(_ mark: AtlasPlot.Mark) -> CGPoint {
        CGPoint(x: center.x + mark.point.x * rx, y: center.y + mark.point.y * ry)
    }

    func ellipse(_ radius: CGFloat) -> CGRect {
        CGRect(x: center.x - rx * radius, y: center.y - ry * radius, width: rx * radius * 2, height: ry * radius * 2)
    }
}

struct AtlasViewport<Heading: View>: View {
    let plot: AtlasPlot
    let action: (AtlasAction) -> Void
    @ViewBuilder let heading: () -> Heading
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @State private var camera = AtlasCamera()
    @State private var canvasSize = CGSize(width: 420, height: 320)
    @GestureState private var drag = CGSize.zero
    @GestureState private var pinch: MagnifyGesture.Value?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                heading()
                Spacer(minLength: 0)
                tools
            }.frame(height: 30)
            GeometryReader { geometry in
                let size = geometry.size
                let view = camera.moving(in: size, by: drag, factor: pinch?.magnification ?? 1, pivot: pinch?.startAnchor ?? .center)
                let frame = AtlasFrame(size: size, camera: view, semantic: plot.semantic)
                ZStack(alignment: .topLeading) {
                    AtlasDrawing(plot: plot, frame: frame)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { reset() }
                        .onTapGesture { focused = true }
                    ForEach(plot.marks) { mark in
                        let point = frame.point(mark)
                        AtlasMarker(mark: mark, width: frame.labelWidth(mark), zoom: view.zoom,
                                    semantic: plot.semantic, action: action)
                            .position(point)
                            .accessibilityHidden(!CGRect(origin: .zero, size: size).contains(point))
                    }
                }
                .frame(width: size.width, height: size.height)
                .background((plot.semantic ? Color.iris : .brand).opacity(0.038))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(focused ? Color.brand : .line, lineWidth: focused ? 1.5 : 0.8).allowsHitTesting(false))
                .contentShape(Rectangle())
                .onGeometryChange(for: CGSize.self) { $0.size } action: { canvasSize = $0 }
                .simultaneousGesture(panning(in: size))
                .simultaneousGesture(magnifying(in: size))
                .focusable()
                .focused($focused)
                .focusEffectDisabled()
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                    let x: CGFloat = press.key == .leftArrow ? 42 : (press.key == .rightArrow ? -42 : 0)
                    let y: CGFloat = press.key == .upArrow ? 42 : (press.key == .downArrow ? -42 : 0)
                    camera = camera.moving(in: size, by: CGSize(width: x, height: y))
                    return .handled
                }
                .onKeyPress(keys: ["+", "=", "-", "0"]) { press in
                    if press.key == "0" { reset() } else { changeZoom(press.key == "-" ? 0.8 : 1.25) }
                    return .handled
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(plot.semantic ? "Semantic proximity" : "Directed relationships")
                .accessibilityHint("Explore the same items in the list below. Use arrow keys to pan and zero to fit.")
                .accessibilityZoomAction { changeZoom($0.direction == .zoomIn ? 1.25 : 0.8) }
            }
            .frame(height: 320)
            legend
        }
        .onChange(of: plot.marks.map(\.id)) { _, _ in camera = AtlasCamera() }
        .onChange(of: plot.marks.filter(\.selected).map(\.id)) { _, _ in revealSelection() }
    }

    private var tools: some View {
        HStack(spacing: 1) {
            IconButton("Zoom out", "minus") { changeZoom(0.8) }.disabled(camera.zoom <= 1)
            Button { reset() } label: {
                Text(Double(camera.zoom), format: .percent.precision(.fractionLength(0)))
                    .font(.system(size: 12, weight: .medium)).monospacedDigit().frame(width: 45, height: 28)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help("Fit map").accessibilityLabel("Fit map. Zoom \(Double(camera.zoom).formatted(.percent))")
            IconButton("Zoom in", "plus") { changeZoom(1.25) }.disabled(camera.zoom >= 4)
            IconButton("Fit map", "arrow.up.left.and.arrow.down.right") { reset() }
        }
    }

    private var legend: some View {
        Group {
            if plot.semantic {
                Text("Closer means higher cosine similarity. Angle only separates labels.")
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { linkKey; interactionHint }
                    linkKey
                }
            }
        }
        .font(.system(size: 11.5)).foregroundStyle(.mutedInk)
        .frame(minHeight: 18, alignment: .leading)
    }

    private var linkKey: some View {
        HStack(spacing: 13) {
            Label("Confirmed", systemImage: "checkmark.circle.fill").foregroundStyle(.good)
            Label("Source says", systemImage: "quote.bubble").foregroundStyle(.tide)
            HStack(spacing: 5) {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: 5))
                    path.addLine(to: CGPoint(x: 16, y: 5))
                }.stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 3])).frame(width: 16, height: 10)
                Text("Review")
            }.foregroundStyle(.amber)
            if plot.segments.contains(where: { $0.fact.negated }) {
                Label("Negated", systemImage: "nosign").foregroundStyle(.coral)
            }
        }.fixedSize()
    }

    private var interactionHint: some View {
        Text("Drag to pan. Pinch to zoom.").fixedSize()
    }

    private func panning(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 5)
            .updating($drag) { value, state, _ in state = value.translation }
            .onEnded { camera = camera.moving(in: size, by: $0.translation) }
    }

    private func magnifying(in size: CGSize) -> some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.015)
            .updating($pinch) { value, state, _ in state = value }
            .onEnded { camera = camera.moving(in: size, factor: $0.magnification, pivot: $0.startAnchor) }
    }

    private func revealSelection() {
        guard camera != AtlasCamera() else { return }
        let frame = AtlasFrame(size: canvasSize, camera: camera, semantic: plot.semantic)
        let safe = CGRect(origin: .zero, size: canvasSize).insetBy(dx: 20, dy: 24)
        let selected = plot.marks.filter(\.selected)
        guard selected.contains(where: { !safe.contains(frame.point($0)) }) else { return }
        let home = AtlasFrame(size: canvasSize, camera: AtlasCamera(), semantic: plot.semantic)
        let bounds = selected.reduce(CGRect.null) { $0.union(CGRect(origin: home.point($1), size: .zero)) }
        let horizontal = canvasSize.width - (plot.semantic ? 144 : home.titleWidth + 12)
        let vertical = canvasSize.height - 115
        let level = max(1, min(camera.zoom, horizontal / max(1, bounds.width), vertical / max(1, bounds.height)))
        let delta = CGSize(width: (home.center.x - bounds.midX) * level,
                           height: (home.center.y - bounds.midY) * level)
        withAnimation(reducedMotion ? nil : .easeOut(duration: 0.16)) {
            camera = level == 1 ? AtlasCamera() : AtlasCamera().moving(in: canvasSize, by: delta, factor: level)
        }
    }

    private func reset() {
        withAnimation(reducedMotion ? nil : .easeOut(duration: 0.15)) { camera = AtlasCamera() }
    }

    private func changeZoom(_ factor: CGFloat) {
        withAnimation(reducedMotion ? nil : .easeOut(duration: 0.13)) {
            camera = camera.moving(in: canvasSize, factor: factor)
        }
    }
}
