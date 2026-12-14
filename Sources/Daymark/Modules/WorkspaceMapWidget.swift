import SwiftUI
import DaymarkCore

struct WorkspaceMapWidget: View {
    @EnvironmentObject private var model: Workspace
    var body: some View {
        WorkspaceMapSnapshot { graph in
            if let root = graph.suggestedRoot, graph.degree(of: root.id) > 0 {
                let items = Array(graph.neighbors(of: root.id).prefix(3))
                let count = graph.degree(of: root.id)
                VStack(alignment: .leading, spacing: 6) {
                    Button { model.openMap(root.id) } label: {
                        HStack(spacing: 8) {
                            MapGlyph(kind: root.kind, size: 30)
                            Text(root.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            Spacer(minLength: 0)
                            InfoTag("\(count)", symbol: "link", color: root.kind.tint, dense: true)
                                .accessibilityLabel("\(count) related items")
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Explore \(root.title)")
                    ZStack(alignment: .topLeading) {
                        Canvas { canvas, _ in
                            for (index, item) in items.enumerated() {
                                let y = CGFloat(index) * 46 + 23
                                var path = Path()
                                path.move(to: CGPoint(x: 15, y: 0))
                                path.addLine(to: CGPoint(x: 15, y: y - 8))
                                path.addQuadCurve(to: CGPoint(x: 23, y: y), control: CGPoint(x: 15, y: y))
                                path.addLine(to: CGPoint(x: 31, y: y))
                                canvas.stroke(path, with: .color(.mutedInk.opacity(0.21)), lineWidth: 1.4)
                                canvas.fill(Path(ellipseIn: CGRect(x: 28, y: y - 3, width: 6, height: 6)), with: .color(item.id.kind.tint))
                            }
                        }.allowsHitTesting(false)
                        VStack(spacing: 0) {
                            ForEach(items) { item in
                                Button { model.openMap(item.id) } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.labels.first ?? item.id.kind.label).foregroundStyle(item.id.kind.tint)
                                            .font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                                        Text(item.vertex.title).lineLimit(1)
                                    }.frame(maxWidth: .infinity, minHeight: 46, alignment: .leading).contentShape(Rectangle())
                                }.buttonStyle(.plain).help("Explore \(item.vertex.title)")
                            }
                        }.padding(.leading, 42)
                    }.frame(height: CGFloat(items.count) * 46)
                    Spacer(minLength: 0)
                    Button("Explore connections", systemImage: "arrow.up.right") { model.openMap(root.id) }
                        .font(.system(size: 12, weight: .medium)).buttonStyle(.plain).foregroundStyle(.brand)
                }
            } else {
                Button { model.go(.workspaceMap) } label: {
                    EmptyPanel("Explore connections", symbol: "point.3.connected.trianglepath.dotted",
                               message: "Attach a note to a task or group work in a project to get started.")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }
}
