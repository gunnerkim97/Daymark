import DaymarkCore
import SwiftUI

/// Uniform scaling keeps pairwise distances comparable. Nearby or identical
/// passages keep their real coordinates. Repeated clicks step through a stack.
struct TopicPlane {
    let points: [MemoryTopicMap.Point]
    let size: CGSize
    let camera: AtlasCamera
    let positions: [CGPoint]
    init(points: [MemoryTopicMap.Point], size: CGSize, camera: AtlasCamera) {
        self.points = points
        self.size = size
        self.camera = camera
        let left = points.map(\.x).min() ?? 0, right = points.map(\.x).max() ?? 0
        let low = points.map(\.y).min() ?? 0, high = points.map(\.y).max() ?? 0
        let u = max(0, size.width - 70) / max(0.0001, right - left)
        let v = max(0, size.height - 76) / max(0.0001, high - low)
        let scale = min(u, v) * camera.zoom
        let x = size.width / 2 + camera.translation.width
        let y = size.height / 2 + camera.translation.height
        positions = points.map {
            CGPoint(x: x + ($0.x - (left + right) / 2) * scale,
                    y: y - ($0.y - (low + high) / 2) * scale)
        }
    }

    func hits(at p: CGPoint, allowed: Set<String>? = nil) -> [Int] {
        var hits = [(id: Int, distance: CGFloat)]()
        for (index, value) in positions.enumerated() {
            if let allowed, !allowed.contains(points[index].id) { continue }
            let distance = hypot(p.x - value.x, p.y - value.y)
            if distance <= 16 { hits.append((index, distance)) }
        }
        hits.sort { $0.distance == $1.distance ? $0.id < $1.id : $0.distance < $1.distance }
        guard let best = hits.first else { return [] }
        return hits.filter { $0.distance <= best.distance + 4 }.map(\.id)
    }

    func pick(at p: CGPoint, after id: String?, allowed: Set<String>? = nil) -> String? {
        let nearby = hits(at: p, allowed: allowed)
        guard let first = nearby.first else { return nil }
        if let index = nearby.firstIndex(where: { points[$0].id == id }) {
            return points[nearby[(index + 1) % nearby.count]].id
        }
        return points[first].id
    }

    func locate(_ id: String) -> CGPoint? {
        points.firstIndex(where: { $0.id == id }).map { positions[$0] }
    }
}

struct TopicPlot: View {
    let map: MemoryTopicMap
    let base: MemoryTopicMap.Point
    let match: MemoryTopicMap.Point?
    let candidates: [MemoryTopicMap.Neighbor]
    let choose: (String) -> Void
    let inspect: (MemoryFact) -> Void
    @State private var camera = AtlasCamera()
    @State private var size = CGSize(width: 480, height: 310)
    @State private var hover: CGPoint?
    @GestureState private var drag = CGSize.zero
    @GestureState private var pinch: MagnifyGesture.Value?
    @FocusState private var focused: Bool

    private var selected: MemoryTopicMap.Point { match ?? base }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Label(map.field == .passage ? "Passage map" : "Claim map", systemImage: "circle.grid.3x3.fill").font(.headline).foregroundStyle(.iris)
                Spacer(minLength: 4)
                IconButton("Zoom out", "minus") { zoom(0.8) }.disabled(camera.zoom <= 1)
                Button { camera = AtlasCamera() } label: {
                    Text(Double(camera.zoom), format: .percent.precision(.fractionLength(0)))
                        .font(.callout.weight(.medium)).monospacedDigit().frame(width: 46, height: 28)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help("Fit map")
                IconButton("Zoom in", "plus") { zoom(1.25) }.disabled(camera.zoom >= 4)
                IconButton("Fit map", "arrow.up.left.and.arrow.down.right") { camera = AtlasCamera() }
            }
            GeometryReader { geometry in
                let pan = camera.moving(in: geometry.size, by: drag, factor: pinch?.magnification ?? 1,
                                        pivot: pinch?.startAnchor ?? .center)
                let plane = TopicPlane(points: map.points, size: geometry.size, camera: pan)
                drawing(plane)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                    .onChange(of: selected.id) { reveal(plane) }
            }
            .frame(height: 308)
            .focusable().focused($focused).focusEffectDisabled()
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                if press.modifiers.contains(.shift) {
                    let x: CGFloat = press.key == .leftArrow ? 32 : (press.key == .rightArrow ? -32 : 0)
                    let y: CGFloat = press.key == .upArrow ? 32 : (press.key == .downArrow ? -32 : 0)
                    camera = camera.moving(in: size, by: CGSize(width: x, height: y))
                } else {
                    let ids = [base.id] + candidates.map(\.id)
                    let current = ids.firstIndex(of: selected.id) ?? 0
                    let forward = press.key == .rightArrow || press.key == .downArrow
                    choose(ids[(current + (forward ? 1 : -1) + ids.count) % ids.count])
                }
                return .handled
            }
            .onKeyPress(keys: ["+", "=", "-", "0", .return]) { press in
                switch press.key {
                case .return: inspect(selected.fact)
                case "0": camera = AtlasCamera()
                default: zoom(press.key == "-" ? 0.8 : 1.25)
                }
                return .handled
            }.accessibilityElement(children: .ignore)
                .accessibilityLabel("Projected \(map.field == .passage ? "passages" : "claims")")
                .accessibilityValue(selected.fact.atlasStatement)
                .accessibilityHint("Use arrows to compare in score order, Return to inspect, or use the list below.")
                .accessibilityZoomAction { zoom($0.direction == .zoomIn ? 1.25 : 0.8) }
            HStack(spacing: 7) {
                Text(map.retained > 0 ? "Variation shown in 2D" : "No measurable variation")
                Spacer(minLength: 1)
                if map.retained > 0 {
                    Text(map.retained, format: .percent.precision(.fractionLength(0))).fontWeight(.semibold)
                        .monospacedDigit().foregroundStyle(.ink)
                }
            }.font(.callout).foregroundStyle(.mutedInk)
            Text("Distances are approximate. Use the scores below to compare wording. A closer match can still disagree.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity)
    }

    private func zoom(_ factor: CGFloat) {
        camera = camera.moving(in: size, factor: factor)
    }

    private func reveal(_ plane: TopicPlane) {
        guard let p = plane.locate(selected.id), !CGRect(origin: .zero, size: plane.size).insetBy(dx: 16, dy: 16).contains(p) else { return }
        camera = camera.moving(in: plane.size, by: CGSize(width: plane.size.width / 2 - p.x,
                                                         height: plane.size.height / 2 - p.y))
    }

    private func drawing(_ plane: TopicPlane) -> some View {
        let included = Set(candidates.map(\.id) + [base.id])
        let hits = hover.map { plane.hits(at: $0, allowed: included) } ?? []
        let hovered = hits.first.map { map.points[$0] }
        let ranks = Dictionary(uniqueKeysWithValues: candidates.prefix(4).enumerated().map { ($1.id, $0 + 1) })
        return ZStack(alignment: .topLeading) {
            Canvas { context, size in
                let bounds = CGRect(origin: .zero, size: size)
                for i in map.points.indices {
                    let mark = map.points[i], p = plane.positions[i]
                    guard bounds.insetBy(dx: -12, dy: -12).contains(p) else { continue }
                    let allowed = included.contains(mark.id)
                    let bright = mark.id == hovered?.id
                    let color: Color = bright ? .ink : allowed ? .iris : .mutedInk
                    let radius = CGFloat(bright ? 8 : allowed ? 5.5 : 3.5)
                    let rect = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)
                    let markPath = Path(ellipseIn: rect)
                    context.fill(markPath, with: .color(color.opacity(bright ? 1 : allowed ? 0.6 : 0.28)))
                    context.stroke(markPath, with: .color(.paper), lineWidth: 1)
                }
                var reserved = [CGRect]()
                let paired = match.flatMap { plane.locate($0.id) }.flatMap { b in
                    plane.locate(base.id).map { a in hypot(a.x - b.x, a.y - b.y) < 29 }
                } ?? false
                for (id, text, color) in badges(ranks) {
                    guard let p = plane.locate(id), bounds.contains(p) else { continue }
                    let member = text == "A" || text == "B"
                    let side: CGFloat = member ? (paired ? 13 : 26) : 21
                    let rect = CGRect(x: p.x - side / 2, y: p.y - side / 2, width: side, height: side)
                    if member && paired, let previous = reserved.first, previous.intersects(rect) {
                        // At one exact position keep the comparison dot with a blue outer ring.
                        context.stroke(Path(ellipseIn: previous), with: .color(color), lineWidth: 2)
                        continue
                    }
                    if !member && reserved.contains(where: { $0.intersects(rect) }) { continue }
                    reserved.append(rect.insetBy(dx: -3, dy: -3))
                    let ring = Path(ellipseIn: rect)
                    context.fill(ring, with: .color(color))
                    context.stroke(ring, with: .color(.paper), lineWidth: 2)
                    if member && paired { continue }
                    context.draw(Text(text).font(.system(size: 12, weight: .bold)).foregroundStyle(.white), at: p)
                }
                labelPoints(plane, included: included, reserved: reserved, context: &context)
            }
            if let point = hovered {
                let title = point.fact.evidence.first?.title ?? point.fact.subject.name
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title).font(.callout.weight(.semibold)).lineLimit(1)
                    if hits.count > 1 { Text("\(hits.count) together. Click again to cycle.").font(.caption) }
                }.padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .padding(8).allowsHitTesting(false)
            }
        }.background(Color.iris.opacity(0.045))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(focused ? Color.brand : .line,
                                                                     lineWidth: focused ? 1.5 : 0.8).allowsHitTesting(false))
            .contentShape(Rectangle())
            .onContinuousHover { phase in if case let .active(point) = phase { hover = point } else { hover = nil } }
            .onTapGesture(coordinateSpace: .local) { point in
                focused = true
                if let id = plane.pick(at: point, after: selected.id, allowed: included) { choose(id) }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 5)
                .updating($drag) { value, state, _ in state = value.translation }
                .onEnded { camera = camera.moving(in: size, by: $0.translation) })
            .simultaneousGesture(MagnifyGesture(minimumScaleDelta: 0.015)
                .updating($pinch) { value, state, _ in state = value }
                .onEnded { camera = camera.moving(in: size, factor: $0.magnification, pivot: $0.startAnchor) })
    }

    /// Name a small set of well separated examples at the points themselves.
    /// Leave a gap for every dot and badge, even an excluded source. The
    /// nearest point to a label must be the source it describes.
    private func labelPoints(_ plane: TopicPlane, included: Set<String>, reserved: [CGRect],
                             context: inout GraphicsContext) {
        let bounds = CGRect(origin: .zero, size: plane.size).insetBy(dx: 6, dy: 6)
        let count = min(9, Int(plane.size.width / 110) + 1)
        var taken = reserved + plane.positions.map { CGRect(x: $0.x - 8, y: $0.y - 8, width: 16, height: 16) }
        let first = [match?.id, base.id].compactMap { $0 }
        var visible = map.points.indices.filter { included.contains(map.points[$0].id) && bounds.contains(plane.positions[$0]) }
        var placed = [CGPoint]()
        var tried = 0
        while !visible.isEmpty && placed.count < count && tried < 22 {
            let priority = first.compactMap { id in visible.first { map.points[$0].id == id } }.first
            func distance(_ index: Int) -> CGFloat {
                let p = plane.positions[index]
                return placed.reduce(CGFloat.greatestFiniteMagnitude) {
                    min($0, hypot(p.x - $1.x, p.y - $1.y))
                }
            }
            guard let index = priority ?? visible.max(by: { distance($0) < distance($1) }) else { break }
            visible.removeAll { $0 == index }
            tried += 1
            if priority == nil && !placed.isEmpty && distance(index) < 72 { break }
            let p = plane.positions[index], fact = map.points[index].fact
            let full = (fact.evidence.first?.title ?? fact.subject.name).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let title = full.count > 22 ? String(full.prefix(20)) + "…" : full
            guard !title.isEmpty else { continue }
            let prefix = fact.id == base.id ? "A   " : (fact.id == match?.id ? "B   " : "")
            let text = context.resolve(Text(verbatim: prefix + title).font(.system(size: 11, weight: priority == nil ? .medium : .semibold))
                .foregroundStyle(priority == nil ? Color.mutedInk : .ink))
            let label = text.measure(in: .init(width: 800, height: 100))
            let r = CGFloat(priority == nil ? 13 : 18)
            let offsets: [CGPoint] = [
                CGPoint(x: p.x, y: p.y - r - label.height / 2),
                CGPoint(x: p.x, y: p.y + r + label.height / 2),
                CGPoint(x: p.x + r + label.width / 2, y: p.y),
                CGPoint(x: p.x - r - label.width / 2, y: p.y)
            ]
            for center in offsets {
                let rect = CGRect(x: center.x - label.width / 2, y: center.y - label.height / 2,
                                  width: label.width, height: label.height)
                guard bounds.contains(rect), !taken.contains(where: { $0.intersects(rect) }) else { continue }
                let nearest = hypot(p.x - center.x, p.y - center.y)
                guard !plane.positions.contains(where: { hypot($0.x - center.x, $0.y - center.y) + 0.1 < nearest }) else { continue }
                taken.append(rect.insetBy(dx: -10, dy: -8))
                placed.append(p)
                context.draw(text, at: center)
                break
            }
        }
    }

    private func badges(_ ranks: [String: Int]) -> [(String, String, Color)] {
        var result = [(base.id, "A", Color(red: 0.10, green: 0.36, blue: 0.73))]
        if let match { result.insert((match.id, "B", Color(red: 0.06, green: 0.43, blue: 0.42)), at: 0) }
        let ordered = ranks.sorted { $0.value < $1.value }
        for (id, rank) in ordered where id != match?.id {
            result.append((id, String(rank), Color(red: 0.44, green: 0.27, blue: 0.74)))
        }
        return result
    }
}
