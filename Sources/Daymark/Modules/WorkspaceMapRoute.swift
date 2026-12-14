import SwiftUI
import DaymarkCore

struct WorkspaceMapRoute: View {
    @EnvironmentObject private var model: Workspace
    let graph: WorkspaceGraph
    let start: WorkVertex
    let end: WorkVertex
    let select: (WorkReference) -> Void
    let close: () -> Void
    @State private var excluded = Set<WorkReference.Kind>()

    var body: some View {
        let active = WorkReference.Kind.allCases.filter { model.enabled($0.module) }
        let allowed = Set(active).subtracting(excluded)
        let route = graph.route(from: start.id, to: end.id, using: allowed)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Menu {
                    Button("Include all kinds") { excluded.removeAll() }
                    Divider()
                    ForEach(active, id: \.self) { kind in
                        Toggle(kind.label, isOn: Binding(get: { !excluded.contains(kind) }, set: { allow in
                            if allow { excluded.remove(kind) } else { excluded.insert(kind) }
                        }))
                    }
                } label: {
                    Label(excluded.isEmpty ? "All stops" : "Filtered stops", systemImage: "line.3.horizontal.decrease.circle")
                }.fixedSize().help("Choose which kinds can appear between the start and destination")
                if let route {
                    InfoTag(route.count == 1 ? "Direct link" : "\(route.count) links", symbol: "link", color: .tide)
                }
                Spacer()
                Text("Up to 8 links").font(.callout).foregroundStyle(.mutedInk)
            }
            if let route {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(route.vertices.enumerated()), id: \.element.id) { index, vertex in
                            if index > 0 {
                                let edge = route.steps[index - 1]
                                HStack(spacing: 12) {
                                    Rectangle().fill(vertex.kind.tint.opacity(0.35)).frame(width: 2, height: 40).padding(.leading, 32)
                                    Text(edge.label(from: route.vertices[index - 1].id)).font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.mutedInk)
                                }
                            }
                            HStack(spacing: 12) {
                                MapGlyph(kind: vertex.kind, size: 38)
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 8) {
                                        Text(vertex.kind.label).font(.system(size: 12, weight: .medium)).foregroundStyle(vertex.kind.tint)
                                        if vertex.detail != vertex.kind.label {
                                            Text(vertex.detail).foregroundStyle(.mutedInk).font(.callout).lineLimit(1)
                                        }
                                    }
                                    Text(vertex.title).font(.system(size: 15, weight: .medium)).lineLimit(3)
                                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                }
                                Spacer()
                                Button("Explore") { select(vertex.id) }
                                IconButton("Open \(vertex.kind.label)", "arrow.up.right") { model.openMapRecord(vertex.id) }
                            }.panel(padding: 14)
                        }
                    }.frame(maxWidth: 855).frame(maxWidth: .infinity).padding(.bottom, 4)
                }
            } else {
                VStack(spacing: 14) {
                    VStack(spacing: 8) {
                        Text(start.title).font(.headline).lineLimit(2)
                        Image(systemName: "arrow.down").foregroundStyle(.mutedInk)
                        Text(end.title).font(.headline).lineLimit(2)
                    }.multilineTextAlignment(.center)
                    EmptyPanel("No route found", symbol: "link.badge.plus",
                               message: "There is no route within eight links through these kinds of records. Shared tags do not count.")
                        .fixedSize(horizontal: false, vertical: true)
                    if !excluded.isEmpty { Button("Include all kinds") { excluded.removeAll() } }
                    else { Button("Return to map", action: close) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
            }
        }
    }
}
