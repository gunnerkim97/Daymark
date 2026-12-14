import SwiftUI
import DaymarkCore

/// Display one further result per visible branch. Nothing here implies a
/// direct connection. Each candidate reveals both steps before opening.
struct WorkspaceMapNext: View {
    let graph: WorkspaceGraph
    let start: WorkReference
    let branches: [WorkNeighbor]
    let choose: (WorkReference) -> Void
    private struct Candidate: Identifiable {
        let via: WorkVertex
        let item: WorkVertex
        var id: WorkReference { item.id }
    }
    private var candidates: [Candidate] {
        let order = Dictionary(uniqueKeysWithValues: graph.neighbors(of: start).enumerated().map { ($0.element.id, $0.offset) })
        var skip = Set(order.keys)
        skip.insert(start)
        var kinds = Set<WorkReference.Kind>()
        var picks = [Candidate]()
        for branch in branches {
            guard picks.count < 3 else { break }
            let options = graph.neighbors(of: branch.id).prefix(40).filter { !skip.contains($0.id) }
            guard let next = options.first(where: { !kinds.contains($0.id.kind) }) ?? options.first else { continue }
            // Match the shortest-path search's stable tie breaker if several
            // visible or filtered branches reach the same endpoint.
            let via = graph.neighbors(of: next.id).filter { order[$0.id] != nil }.min {
                (order[$0.id] ?? Int.max) < (order[$1.id] ?? Int.max)
            }?.vertex
            picks.append(Candidate(via: via ?? branch.vertex, item: next.vertex))
            kinds.insert(next.id.kind)
            skip.insert(next.id)
        }
        return picks
    }

    var body: some View {
        let items = candidates
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    Text("One step further").font(.headline)
                    InfoTag("2 links away", symbol: "link", color: .mutedInk, dense: true)
                }
                HStack(spacing: 12) {
                    ForEach(items) { choice in
                        Button { choose(choice.id) } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                HStack(spacing: 8) {
                                    Label(choice.item.kind.label, systemImage: choice.item.kind.symbol)
                                        .foregroundStyle(choice.item.kind.tint).font(.system(size: 12, weight: .semibold))
                                    Spacer()
                                    Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                                        .foregroundStyle(.mutedInk)
                                }
                                Text(choice.item.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                Text("Via \(choice.via.title)").font(.callout).foregroundStyle(.mutedInk).lineLimit(1)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                                .panel(padding: 14).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Show the route to \(choice.item.title)\nVia \(choice.via.title)")
                    }
                }
            }
        }
    }
}
