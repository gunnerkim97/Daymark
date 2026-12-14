import SwiftUI
import DaymarkCore

extension CanvasBoard.Point {
    var cg: CGPoint { CGPoint(x: x, y: y) }
    init(_ point: CGPoint, snap: Int = 1) {
        let step = CGFloat(max(1, snap))
        let limit = CGFloat(CanvasBoard.limit)
        func coordinate(_ value: CGFloat) -> Int {
            Int(max(-limit, min(limit, (value / step).rounded() * step)))
        }
        self.init(coordinate(point.x), coordinate(point.y))
    }
}

struct CanvasCamera: Equatable {
    var center: CGPoint
    var zoom: CGFloat
    init(center: CGPoint = .zero, zoom: CGFloat = 1) {
        self.center = center
        self.zoom = zoom
    }

    static func fit(_ cards: [CanvasBoard.Card], in size: CGSize, margin: CGFloat = 28,
                    maximum: CGFloat = 1.0) -> Self {
        guard !cards.isEmpty else { return .init() }
        let xs = cards.map(\.position.x)
        let ys = cards.map(\.position.y)
        let left = CGFloat(xs.min() ?? 0), right = CGFloat(xs.max() ?? 0)
        let top = CGFloat(ys.min() ?? 0), bottom = CGFloat(ys.max() ?? 0)
        let width = right - left + CGFloat(CanvasBoard.width)
        let height = bottom - top + CGFloat(CanvasBoard.height)
        let scale = min(maximum, (size.width - margin * 2) / width, (size.height - margin * 2) / height)
        return .init(center: .init(x: (left + right) / 2, y: (top + bottom) / 2), zoom: max(0.002, scale))
    }

    func screen(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: (point.x - center.x) * zoom + size.width / 2,
                y: (point.y - center.y) * zoom + size.height / 2)
    }
    func world(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: center.x + (point.x - size.width / 2) / zoom,
                y: center.y + (point.y - size.height / 2) / zoom)
    }
    func pan(_ shift: CGSize) -> Self {
        let extent = CGFloat(CanvasBoard.limit) + 500
        func clipped(_ x: CGFloat) -> CGFloat { min(extent, max(-extent, x)) }
        return .init(center: .init(x: clipped(center.x - shift.width / zoom),
                                  y: clipped(center.y - shift.height / zoom)), zoom: zoom)
    }
    func magnify(_ factor: CGFloat, at cursor: CGPoint? = nil, in size: CGSize = .zero) -> Self {
        var next = CanvasCamera(center: center, zoom: min(1.85, max(0.01, zoom * factor)))
        if let cursor {
            let anchor = world(cursor, in: size)
            let projected = next.screen(anchor, in: size)
            next = next.pan(CGSize(width: cursor.x - projected.x, height: cursor.y - projected.y))
        }
        return next
    }
    func rect(_ center: CGPoint, in size: CGSize) -> CGRect {
        let point = screen(center, in: size)
        let w = CGFloat(CanvasBoard.width) * zoom, h = CGFloat(CanvasBoard.height) * zoom
        return CGRect(x: point.x - w / 2, y: point.y - h / 2, width: w, height: h)
    }
}

struct CanvasConnection: Identifiable {
    let arrow: CanvasBoard.Arrow
    let line: Path
    let head: Path
    let label: CGPoint
    let space: CGFloat
    var id: UUID { arrow.id }

    init(_ arrow: CanvasBoard.Arrow, start a: CGRect, end b: CGRect, zoom: CGFloat, obstacles: [UUID: CGRect]) {
        self.arrow = arrow
        let dx = b.midX - a.midX, dy = b.midY - a.midY
        let horizontal = abs(dx) >= a.width + 4 * zoom && (abs(dy) < a.height * 1.2 || abs(dx) >= abs(dy))
        let sign: CGFloat = horizontal ? (dx >= 0 ? 1 : -1) : (dy >= 0 ? 1 : -1)
        let spaceX = abs(dx) - a.width, spaceY = abs(dy) - a.height
        var start: CGPoint, finish: CGPoint, c1: CGPoint, c2: CGPoint
        var line = Path()
        let corner = 19 * zoom
        if horizontal {
            let offset = max(-a.height * 0.25, min(a.height * 0.25, dy * 0.11))
            start = .init(x: a.midX + sign * (a.width / 2 + 2 * zoom), y: a.midY + offset)
            finish = .init(x: b.midX - sign * (b.width / 2 + 4 * zoom), y: b.midY - offset)
            let reach = max(24 * zoom, spaceX * 0.50)
            c1 = CGPoint(x: start.x + sign * reach, y: start.y)
            c2 = CGPoint(x: finish.x - sign * reach, y: finish.y)
        } else {
            let offset = max(-a.width * 0.22, min(a.width * 0.22, dx * 0.13))
            start = .init(x: a.midX + offset, y: a.midY + sign * (a.height / 2 + 2 * zoom))
            finish = .init(x: b.midX - offset, y: b.midY - sign * (b.height / 2 + 4 * zoom))
            let reach = max(24 * zoom, spaceY * 0.5)
            c1 = CGPoint(x: start.x, y: start.y + sign * reach)
            c2 = CGPoint(x: finish.x, y: finish.y - sign * reach)
        }

        // Long links skipping a row or column take a rounded outside lane.
        // They remain distinguishable from local adjacent steps.
        let between = obstacles.filter { $0.key != arrow.from && $0.key != arrow.to }.map(\.value)
        if horizontal, abs(dy) < a.height * 0.35,
           between.contains(where: { $0.intersects(CGRect(x: min(start.x, finish.x), y: a.midY - zoom,
                                                          width: abs(start.x - finish.x), height: 2 * zoom)) }) {
            let lane = min(a.minY, b.minY) - 20 * zoom
            start = CGPoint(x: a.midX + 26 * zoom * sign, y: a.minY - 2 * zoom)
            finish = CGPoint(x: b.midX - 26 * zoom * sign, y: b.minY - 4 * zoom)
            c1 = CGPoint(x: start.x, y: lane)
            c2 = CGPoint(x: finish.x, y: lane)
            line.move(to: start)
            line.addQuadCurve(to: CGPoint(x: start.x + sign * corner, y: lane), control: c1)
            line.addLine(to: CGPoint(x: finish.x - sign * corner, y: lane))
            line.addQuadCurve(to: finish, control: c2)
            label = CGPoint(x: (c1.x + c2.x) / 2, y: lane)
            space = 134 * zoom
        } else if !horizontal, abs(dx) < a.width * 0.25,
                  between.contains(where: { $0.intersects(CGRect(x: a.midX - zoom, y: min(start.y, finish.y),
                                                                  width: 2 * zoom, height: abs(start.y - finish.y))) }) {
            let lane = max(a.maxX, b.maxX) + 20 * zoom
            start = CGPoint(x: a.maxX + 2 * zoom, y: a.midY + 12 * zoom * sign)
            finish = CGPoint(x: b.maxX + 4 * zoom, y: b.midY - 12 * zoom * sign)
            c1 = CGPoint(x: lane, y: start.y)
            c2 = CGPoint(x: lane, y: finish.y)
            line.move(to: start)
            line.addQuadCurve(to: CGPoint(x: lane, y: start.y + sign * corner), control: c1)
            line.addLine(to: CGPoint(x: lane, y: finish.y - sign * corner))
            line.addQuadCurve(to: finish, control: c2)
            label = CGPoint(x: lane, y: (c1.y + c2.y) / 2)
            space = 0
        } else {
            line.move(to: start)
            line.addCurve(to: finish, control1: c1, control2: c2)
            label = CGPoint(x: (start.x + finish.x) / 2, y: (start.y + finish.y) / 2)
            space = horizontal ? min(134 * zoom, spaceX - 30 * zoom) : (spaceY > 35 * zoom ? 112 * zoom : 0)
        }
        self.line = line
        let angle = atan2(finish.y - c2.y, finish.x - c2.x)
        let length = max(2, min(12, zoom * 9))
        var head = Path()
        head.move(to: finish)
        for side: CGFloat in [-0.48, 0.48] {
            head.addLine(to: CGPoint(x: finish.x - length * cos(angle + side),
                                     y: finish.y - length * sin(angle + side)))
        }
        head.closeSubpath()
        self.head = head
    }

    static func links(in boxes: [UUID: CGRect], arrows: [CanvasBoard.Arrow], zoom: CGFloat) -> [Self] {
        arrows.compactMap { arrow in
            guard let source = boxes[arrow.from], let target = boxes[arrow.to] else { return nil }
            return CanvasConnection(arrow, start: source, end: target, zoom: zoom, obstacles: boxes)
        }
    }
}

struct CanvasDots: View {
    let camera: CanvasCamera
    var body: some View {
        Canvas { context, size in
            var distance = 24 * camera.zoom
            while distance < 15 { distance *= 2 }
            let origin = camera.screen(.zero, in: size)
            let x = origin.x.truncatingRemainder(dividingBy: distance)
            let y = origin.y.truncatingRemainder(dividingBy: distance)
            var dots = Path()
            for row in stride(from: y, to: size.height, by: distance) {
                for column in stride(from: x, to: size.width, by: distance) {
                    dots.addEllipse(in: .init(x: column, y: row, width: 1.9, height: 1.9))
                }
            }
            context.fill(dots, with: .color(Color.mutedInk.opacity(0.17)))
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct CanvasWires: View {
    let links: [CanvasConnection]
    let zoom: CGFloat
    var selected: UUID?
    var body: some View {
        Canvas { context, _ in
            for link in links {
                let active = link.arrow.from == selected || link.arrow.to == selected
                let color = active ? Color.brand : Color.mutedInk.opacity(selected == nil ? 0.68 : 0.34)
                context.stroke(link.line, with: .color(color),
                               style: .init(lineWidth: max(0.9, min(zoom, 1.3) * (active ? 2.0 : 1.65)), lineCap: .round))
                context.fill(link.head, with: .color(color))
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}
