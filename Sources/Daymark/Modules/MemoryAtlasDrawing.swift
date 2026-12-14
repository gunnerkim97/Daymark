import SwiftUI
import DaymarkCore

/// All input targets are ordinary native controls above the drawing. The
/// canvas only draws the field, contours, paths and arrowheads.
struct AtlasDrawing: View, Animatable {
    let plot: AtlasPlot
    var frame: AtlasFrame

    // Zoom controls animate the drawing and native targets in lockstep.
    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get {
            let camera = frame.camera
            return .init(camera.zoom, .init(camera.translation.width, camera.translation.height))
        }
        set {
            let movement = CGSize(width: newValue.second.first, height: newValue.second.second)
            frame = AtlasFrame(size: frame.size, camera: .init(zoom: newValue.first, translation: movement),
                               semantic: frame.semantic)
        }
    }
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Canvas { context, size in
            if plot.semantic {
                contours(&context)
            } else {
                let spacing = max(20, min(38, 22 * frame.camera.zoom))
                let x0 = frame.center.x.truncatingRemainder(dividingBy: spacing)
                let y0 = frame.center.y.truncatingRemainder(dividingBy: spacing)
                var dotField = Path()
                for x in stride(from: x0, through: size.width, by: spacing) {
                    for y in stride(from: y0, through: size.height, by: spacing) {
                        dotField.addEllipse(in: CGRect(x: x, y: y, width: 1.35, height: 1.35))
                    }
                }
                context.fill(dotField, with: .color(.mutedInk.opacity(0.13)))
                for segment in plot.segments { link(segment, &context) }
            }
        }
        .accessibilityHidden(true)
    }

    private func contours(_ context: inout GraphicsContext) {
        for (i, score) in [0.0, 0.5, 0.9, 1.0].enumerated() {
            let radius = MemoryAtlasPoint.radius(cosine: score)
            let track = Path(ellipseIn: frame.ellipse(radius))
            context.fill(track, with: .color(.iris.opacity(i == 3 ? 0.04 : 0.018)))
            context.stroke(track, with: .color(.iris.opacity(contrast == .increased ? 0.35 : 0.21)),
                           style: StrokeStyle(lineWidth: 1, dash: i == 3 ? [3, 4] : []))
        }
        if let marked = plot.marks.first(where: { !$0.primary && $0.selected }), let score = marked.score {
            let path = Path(ellipseIn: frame.ellipse(MemoryAtlasPoint.radius(cosine: score)))
            context.stroke(path, with: .color(.iris.opacity(0.56)), lineWidth: 1.4)
        }
    }

    private func link(_ line: AtlasPlot.Segment, _ canvas: inout GraphicsContext) {
        let source = plot.marks[line.first], target = plot.marks[line.last]
        let a = frame.point(source), b = frame.point(target)
        let trust = line.fact.trust
        let tone: Color = line.fact.negated ? .coral : (trust.established ? trust.atlasColor : .amber)
        let shade = GraphicsContext.Shading.color(tone.opacity(line.selected ? 1 : (contrast == .increased ? 0.79 : 0.52)))
        let weight: CGFloat = (line.selected ? 2.35 : 1.35) + (trust == .confirmed ? 0.5 : 0)
        let style = StrokeStyle(lineWidth: weight, lineCap: .round, dash: trust.established ? [] : [4, 4])
        var path = Path()
        if line.first == line.last {
            let r = source.diameter / 2
            let end = CGPoint(x: a.x + r + 3, y: a.y)
            path.move(to: CGPoint(x: a.x, y: a.y - r))
            path.addCurve(to: end, control1: CGPoint(x: a.x + 7, y: a.y - 64),
                          control2: CGPoint(x: a.x + 82, y: a.y - 18))
            canvas.stroke(path, with: shade, style: style)
            arrow(&canvas, at: end, angle: .pi - 0.33, shade: shade, emphasized: line.selected)
            return
        }
        let dx = b.x - a.x, dy = b.y - a.y, length = max(1, hypot(dx, dy))
        let amount = min(16, length * 0.085)
        let mid = CGPoint(x: (a.x + b.x) / 2 - dy / length * amount,
                          y: (a.y + b.y) / 2 + dx / length * amount)
        // Clip the original quadratic against the disc and its caption.
        // Splitting the curve keeps the arrow tangent correct even when a
        // long label covers more than half the path.
        let rim = target.diameter / 2
        var label = CGRect.null
        if a.y > b.y + rim {
            let font = Font.system(size: target.primary ? 13.5 : 12.5,
                                   weight: target.primary || target.selected ? .semibold : .medium)
            let measured = canvas.resolve(Text(verbatim: target.title).font(font))
                .measure(in: CGSize(width: frame.titleWidth - 8, height: 38))
            let extra = frame.camera.zoom >= 1.4
            let width = min(frame.titleWidth, max(measured.width + 10, extra ? 74 : 0))
            label = CGRect(x: b.x - width / 2 - 4, y: b.y + rim - 1, width: width + 8,
                           height: min(36, measured.height) + (extra ? 29 : 12))
        }
        func lerp(_ start: CGPoint, _ finish: CGPoint, _ t: CGFloat) -> CGPoint {
            CGPoint(x: start.x + (finish.x - start.x) * t, y: start.y + (finish.y - start.y) * t)
        }
        func partial(_ t: CGFloat) -> (CGPoint, CGPoint) {
            let control = lerp(a, mid, t)
            return (control, lerp(control, lerp(mid, b, t), t))
        }
        var low = min(0.5, (source.diameter / 2 + 15) / length)
        var high: CGFloat = 1
        for _ in 0..<10 {
            let t = (low + high) / 2
            let (_, point) = partial(t)
            if hypot(b.x - point.x, b.y - point.y) <= rim + 6 || label.contains(point) {
                high = t
            } else {
                low = t
            }
        }
        let (control, end) = partial(low)
        let angle = atan2(end.y - control.y, end.x - control.x)
        path.move(to: a)
        path.addQuadCurve(to: end, control: control)
        canvas.stroke(path, with: shade, style: style)
        arrow(&canvas, at: end, angle: angle, shade: shade, emphasized: line.selected)
        let labelPoint = partial(low / 2).1
        if line.fact.negated {
            let mark = CGRect(x: labelPoint.x - 5, y: labelPoint.y - 5, width: 10, height: 10)
            canvas.fill(Path(ellipseIn: mark), with: .color(.paper))
            var slash = Path(ellipseIn: mark)
            slash.move(to: CGPoint(x: labelPoint.x - 3, y: labelPoint.y - 3))
            slash.addLine(to: CGPoint(x: labelPoint.x + 3, y: labelPoint.y + 3))
            canvas.stroke(slash, with: shade, lineWidth: 1.5)
        } else if line.selected && length > 122 {
            let label = Text(verbatim: line.fact.predicate.label).font(.system(size: 11.5, weight: .medium)).foregroundStyle(tone)
            let visible = canvas.resolve(label)
            let measured = visible.measure(in: CGSize(width: 300, height: 18))
            guard measured.width < min(length * 0.39, 140), measured.height < 18 else { return }
            let rect = CGRect(x: labelPoint.x - measured.width / 2 - 5, y: labelPoint.y - 10, width: measured.width + 10, height: 20)
            guard !plot.marks.contains(where: { rect.insetBy(dx: -24, dy: -42).contains(frame.point($0)) }) else { return }
            canvas.fill(Path(roundedRect: rect, cornerRadius: 6), with: .color(.paper))
            canvas.draw(visible, at: labelPoint, anchor: .center)
        }
    }

    private func arrow(_ context: inout GraphicsContext, at tip: CGPoint, angle: CGFloat,
                       shade: GraphicsContext.Shading, emphasized: Bool) {
        let size: CGFloat = emphasized ? 9 : 7
        var head = Path()
        head.move(to: tip)
        for shift in [-0.48, 0.48] {
            head.addLine(to: CGPoint(x: tip.x - cos(angle + shift) * size, y: tip.y - sin(angle + shift) * size))
        }
        head.closeSubpath()
        context.fill(head, with: shade)
    }
}

/// Keep empty space beside the disc available for dragging or focusing
/// the map, even when a label has a wide alignment frame.
private struct AtlasMarkerTarget: Shape {
    let diameter: CGFloat
    let semantic: Bool

    func path(in rect: CGRect) -> Path {
        if semantic { return Path(rect) }
        var region = Path()
        let hit = min(rect.width, diameter + 8)
        region.addRoundedRect(in: CGRect(x: rect.midX - hit / 2, y: rect.minY,
                                         width: hit, height: diameter + 4), cornerSize: .init(width: 6, height: 6))
        region.addRect(CGRect(x: rect.minX, y: rect.minY + diameter, width: rect.width,
                              height: max(0, rect.height - diameter)))
        return region
    }
}

struct AtlasMarker: View {
    let mark: AtlasPlot.Mark
    let width: CGFloat
    let zoom: CGFloat
    let semantic: Bool
    let action: (AtlasAction) -> Void
    @State private var hover = false

    private var labelHeight: CGFloat {
        zoom >= 1.4 ? 55 : 40
    }

    private var left: Bool { mark.point.x < 0 }
    private var offset: CGSize {
        if !semantic { return CGSize(width: 0, height: (labelHeight + 4) / 2) }
        if mark.primary { return .zero }
        return CGSize(width: (left ? -1 : 1) * (width + 7) / 2, height: 0)
    }

    private var hint: String {
        if semantic {
            if let score = mark.score, let rank = mark.rank {
                return "Rank \(rank). Cosine \(score.formatted(.number.precision(.fractionLength(3)))). \(mark.title)"
            }
            return "Starting point. \(mark.title)"
        }
        return "\(mark.title). Select \(mark.fact.atlasStatement)"
    }

    var body: some View {
        Button { action(.choose(mark.fact)) } label: {
            Group {
                if semantic && !mark.primary {
                    HStack(spacing: 7) {
                        if !left { disc }
                        comparison
                        if left { disc }
                    }
                } else if semantic {
                    disc
                } else {
                    VStack(spacing: 4) {
                        disc
                        caption.frame(height: labelHeight, alignment: .top)
                    }
                    .frame(width: width)
                }
            }.contentShape(AtlasMarkerTarget(diameter: mark.diameter, semantic: semantic))
        }
        .buttonStyle(.plain)
        .offset(offset)
        .onHover { hover = $0 }
        .help(hint)
        .accessibilityLabel(hint)
        .accessibilityAddTraits(mark.selected ? .isSelected : [])
        .contextMenu {
            if let entity = mark.entity {
                Button("Focus on \(entity.name.prefix(48))", systemImage: "scope") { action(.isolate(entity)) }
                Button("History of \(entity.name.prefix(48))", systemImage: "clock.arrow.circlepath") {
                    action(.timeline(entity, mark.contextItem))
                }
            }
            Button("Inspect evidence", systemImage: "doc.text.magnifyingglass") { action(.inspect(mark.contextItem)) }
            if !semantic || !mark.primary {
                Button("Compare by meaning", systemImage: "circle.grid.cross") { action(.compare(mark.contextItem)) }
            }
        }
    }

    private var disc: some View {
        let filled = mark.primary || (semantic && mark.selected)
        return Group {
            if let rank = mark.rank {
                Text("\(rank)").font(.system(size: 13.5, weight: .semibold)).monospacedDigit()
            } else {
                Image(systemName: mark.glyph).font(.system(size: mark.primary ? 18 : 14, weight: .semibold))
            }
        }
        .foregroundStyle(filled ? Color.paper : mark.tint)
        .frame(width: mark.diameter, height: mark.diameter)
        .background(filled ? mark.tint : Color.paper, in: Circle())
        .overlay(Circle().strokeBorder(mark.tint.opacity(hover || mark.selected ? 1 : 0.52),
                                       lineWidth: hover || mark.selected ? 2 : 1.2))
        .background(Circle().fill(mark.tint.opacity(hover || mark.selected ? 0.16 : 0.08))
            .padding(hover || mark.selected ? -6 : -3))
        .shadow(color: mark.tint.opacity(0.09), radius: 3, y: 2)
    }


    private var comparison: some View {
        VStack(alignment: left ? .trailing : .leading, spacing: 2) {
            if width >= 78, let name = mark.matchLabel {
                Text(verbatim: name).font(.system(size: 12.5, weight: mark.selected ? .semibold : .medium))
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.ink)
            }
            if let score = mark.score {
                AtlasScore(score: score).font(.system(size: 11.5, weight: .semibold))
            }
            if zoom >= 1.4, width >= 104 {
                Text(verbatim: mark.title).font(.system(size: 11.5))
                    .foregroundStyle(.mutedInk).lineLimit(2).multilineTextAlignment(left ? .trailing : .leading)
            }
        }
        .padding(.horizontal, 4).padding(.vertical, 2)
        .background(.paper.opacity(0.94), in: RoundedRectangle(cornerRadius: 5))
        .frame(width: width, alignment: left ? .trailing : .leading)
    }

    private var caption: some View {
        VStack(spacing: 2) {
            Text(verbatim: mark.title).lineLimit(2).truncationMode(.middle)
                .font(.system(size: mark.primary ? 13.5 : 12.5, weight: mark.selected || mark.primary ? .semibold : .medium))
                .foregroundStyle(.ink).multilineTextAlignment(.center)
            if zoom >= 1.4, let entity = mark.entity {
                Text(entity.kind.rawValue.capitalized).font(.system(size: 11.5)).foregroundStyle(mark.tint)
            }
        }
        .padding(.horizontal, 4).padding(.vertical, 2)
        .background(.paper.opacity(0.94), in: RoundedRectangle(cornerRadius: 5))
    }
}
