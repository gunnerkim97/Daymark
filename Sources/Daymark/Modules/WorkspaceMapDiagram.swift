import SwiftUI
import DaymarkCore

/// Place a bounded number of neighbors in two banks. Real buttons own hit
/// testing and accessibility. Only the paths and texture are decorative.
struct WorkspaceMapDiagram: View {
    @EnvironmentObject private var model: Workspace
    let root: WorkVertex
    let links: [WorkNeighbor]
    let total: Int
    let select: (WorkReference) -> Void
    let list: () -> Void

    var body: some View {
        GeometryReader { frame in
            let size = frame.size
            let wide = size.width >= 746
            let hubWidth = wide ? min(259, size.width * 0.282) : min(287, size.width * 0.51)
            let nodeWidth = wide ? min(292, size.width * 0.284) : min(356, size.width * 0.425)
            let rootPoint = wide ? CGPoint(x: size.width / 2, y: size.height / 2) : CGPoint(x: size.width / 2, y: 94)
            let points = locations(size, hub: rootPoint, wide: wide, width: nodeWidth)
            ZStack(alignment: .topLeading) {
                Canvas { canvas, _ in
                    for x in stride(from: CGFloat(16), through: size.width - 10, by: 21) {
                        for y in stride(from: CGFloat(16), through: size.height - 10, by: 21) {
                            let dot = Path(ellipseIn: CGRect(x: x, y: y, width: 1.7, height: 1.7))
                            canvas.fill(dot, with: .color(.mutedInk.opacity(0.12)))
                        }
                    }
                    for i in points.indices {
                        let point = points[i]
                        let sign: CGFloat = point.x < rootPoint.x ? -1 : 1
                        var a = rootPoint
                        var b = point
                        if wide {
                            a.x += sign * (hubWidth / 2 - 10)
                            b.x -= sign * nodeWidth / 2
                        } else {
                            a.y += 52
                            b.x -= sign * nodeWidth / 2
                        }
                        let first = CGPoint(x: wide ? a.x + (b.x - a.x) * 0.55 : a.x, y: wide ? a.y : b.y)
                        let second = CGPoint(x: wide ? b.x - (b.x - a.x) * 0.55 : a.x, y: b.y)
                        var path = Path()
                        path.move(to: a)
                        path.addCurve(to: b, control1: first, control2: second)
                        let color = links[i].vertex.kind.tint
                        let isMention = links[i].edges.first?.relation == .reference
                        canvas.stroke(path, with: .color(color.opacity(0.42)),
                                      style: StrokeStyle(lineWidth: 1.7, lineCap: .round, dash: isMention ? [3, 4] : []))
                        let anchor = Path(ellipseIn: CGRect(x: b.x - 4, y: b.y - 4, width: 8, height: 8))
                        canvas.fill(anchor, with: .color(color))
                    }
                }.allowsHitTesting(false).accessibilityHidden(true)
                hub.frame(width: hubWidth).position(rootPoint)
                ForEach(Array(links.enumerated()), id: \.element.id) { index, link in
                    MapNeighborCard(item: link) { select(link.id) }
                        .frame(width: nodeWidth).position(points[index])
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.wash.opacity(0.37), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.line, lineWidth: 0.8).allowsHitTesting(false))
    }

    private func locations(_ area: CGSize, hub: CGPoint, wide: Bool, width: CGFloat) -> [CGPoint] {
        let left = (links.count + 1) / 2
        return links.indices.map { i in
            let sign: CGFloat = i < left ? -1 : 1
            let index = i < left ? i : i - left
            let count = max(1, i < left ? left : links.count - left)
            let x = wide ? hub.x + sign * (area.width / 2 - width / 2 - 20) :
                hub.x + sign * (width / 2 + 20)
            let step = min(210, (area.height - 38) / CGFloat(count))
            let y = wide ? hub.y + (CGFloat(index) - CGFloat(count - 1) / 2) * step :
                246 + CGFloat(index) * 118
            return CGPoint(x: x, y: y)
        }
    }

    private var hub: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                InfoTag(root.kind.label, symbol: root.kind.symbol, color: root.kind.tint)
                Spacer(minLength: 4)
                Button { list() } label: {
                    Label("\(total)", systemImage: "link").font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.mutedInk)
                        .frame(minWidth: 43, minHeight: 26).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Show \(total) related items in a list")
            }
            Text(verbatim: root.title).font(.system(size: 17, weight: .semibold)).tracking(-0.27)
                .lineLimit(3).fixedSize(horizontal: false, vertical: true).help(root.title)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) {
                Text(root.detail).font(.callout).lineLimit(1).foregroundStyle(.mutedInk).help(root.detail)
                Spacer(minLength: 4)
                Button(root.kind == .task ? "Edit task" : "Open", systemImage: "arrow.up.right") { model.openMapRecord(root.id) }
                    .fixedSize().buttonStyle(.plain).foregroundStyle(.brand).fontWeight(.medium)
                    .help("Open \(root.title)")
            }
        }
        .padding(16).background(.paper, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(root.kind.tint.opacity(0.56), lineWidth: 1.4))
        .shadow(color: root.kind.tint.opacity(0.10), radius: 13, y: 3)
    }
}

private struct MapNeighborCard: View {
    @EnvironmentObject private var model: Workspace
    @State private var hovered = false
    let item: WorkNeighbor
    let action: () -> Void

    var body: some View {
        let kind = item.id.kind
        let title = item.vertex.title
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Image(systemName: kind.symbol)
                    Text(item.labels.first ?? kind.label).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    if item.edges.count > 1 { Text("+\(item.edges.count - 1)").font(.caption) }
                    Spacer(minLength: 0)
                    if kind == .task && item.vertex.detail == "Completed" {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.good)
                            .accessibilityLabel("Completed").help("Completed")
                    } else {
                        Image(systemName: "scope").font(.caption2).opacity(hovered ? 1 : 0)
                    }
                }.foregroundStyle(kind.tint)
                Text(verbatim: title).font(.system(size: 14, weight: .medium)).lineLimit(2)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }.padding(.horizontal, 13).padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
                .background(.paper, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(hovered ? kind.tint : Color.line, lineWidth: 1))
                .shadow(color: .black.opacity(0.03), radius: 4, y: 2)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }
            .accessibilityLabel("\(item.labels.joined(separator: ", ")), \(kind.label), \(title)")
            .accessibilityHint("Center the map here")
            .help("Explore \(title)\n" + item.labels.joined(separator: "\n"))
            .contextMenu {
                Button("Open \(kind.label)", systemImage: "arrow.up.right") { model.openMapRecord(item.id) }
                Button("Center here", systemImage: "scope", action: action)
            }
    }
}
