import SwiftUI
import DaymarkCore

struct MemoryPathOverview: View {
    let cluster: MemoryPathCluster
    let suggestions: [LibraryConnection]
    let showingSuggestions: Bool
    let open: (UUID) -> Void
    let choose: (UUID) -> Void
    @State private var listing = false

    var body: some View {
        let count = cluster.notes.count - 1
        let branches = Branches(cluster)
        ScrollViewReader { scroller in
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 9) {
                    Text("Linked notes").font(.system(size: 15, weight: .semibold))
                    InfoTag(cluster.hasMore ? "\(count) shown" : String(count), color: .tide, dense: true)
                    if showingSuggestions && count > 0 {
                        Button { scroller.scrollTo("suggestions", anchor: .top) } label: {
                            Label("Suggestions", systemImage: "arrow.down")
                                .foregroundStyle(.amber).font(.system(size: 12, weight: .medium))
                        }.buttonStyle(.plain)
                    }
                    Spacer()
                    if count > 0 {
                        Picker("Overview", selection: $listing) {
                            Text("Map").tag(false)
                            Text("List").tag(true)
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 118)
                    }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 11) {
                        if count == 0 {
                            VStack(alignment: .leading, spacing: 9) {
                                Text("No direct links").font(.headline)
                                Text(showingSuggestions
                                     ? "Add a link in the note editor to connect this note to your Library."
                                     : "Open the note to add a link, or include suggestions to check shared tags and tasks.")
                                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                                Button("Open starting note", systemImage: "arrow.up.right") { open(cluster.start) }
                            }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 15)
                        } else if listing {
                            rows
                        } else {
                            MemoryBranchMap(tree: branches, choose: choose, open: open)
                            HStack {
                                Text("Choose a note to see the path.").foregroundStyle(.mutedInk)
                                Spacer()
                                if branches.count < cluster.notes.count {
                                    Button("List \(count) notes", systemImage: "list.bullet") { listing = true }
                                        .buttonStyle(.plain).foregroundStyle(.brand)
                                }
                            }.font(.system(size: 12))
                        }
                        if cluster.hasMore {
                            Text("Showing nearby notes within four steps. Choose a destination above to search the entire Library.")
                                .font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                        }
                        if showingSuggestions { suggestionRows.id("suggestions") }
                    }.padding(.vertical, 2).padding(.horizontal, 1)
                }
            }
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(cluster.notes.dropFirst()) { node in
                let edge = cluster.edges.first { $0.to == node.id }
                let parent = cluster.notes.first { $0.id == edge?.from }
                let context = edge.map { $0.fromParent + " " + (parent?.title ?? "") } ?? ""
                HStack(spacing: 9) {
                    Button { choose(node.id) } label: {
                        HStack(spacing: 10) {
                            InfoTag(node.depth == 1 ? "1 step" : "\(node.depth) steps", color: .tide)
                                .frame(width: 62, alignment: .leading)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(node.title).fontWeight(.medium).lineLimit(1)
                                if let edge {
                                    Label(context, systemImage: edge.horizontalSymbol)
                                        .font(.system(size: 12)).foregroundStyle(.mutedInk).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help("See the path to " + node.title)
                        .accessibilityLabel("\(node.title), \(node.depth) steps. \(context). Show path")
                    IconButton("Open \(node.title) in Library", "arrow.up.right") { open(node.id) }
                }
                if node.id != cluster.notes.last?.id { Divider() }
            }
        }.panel(padding: 14)
    }

    private var suggestionRows: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Suggested destinations").font(.system(size: 14, weight: .semibold))
            Text(suggestions.isEmpty
                 ? "No other notes share a tag or a task with this one."
                 : "These notes share a tag or task with the start. Links take priority when tracing a path.")
                .font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            ForEach(suggestions) { item in
                Button { choose(item.id) } label: {
                    HStack(spacing: 9) {
                        Text(item.title).lineLimit(1).fontWeight(.medium)
                        Spacer(minLength: 0)
                        InfoTag(item.reason, symbol: item.symbol, color: .amber, dense: true)
                        Image(systemName: "chevron.right").foregroundStyle(.mutedInk).font(.caption)
                    }.frame(minHeight: 23).contentShape(Rectangle())
                }.buttonStyle(.plain).help(item.reason)
                if item.id != suggestions.last?.id { Divider() }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 14)
    }
}

private extension MemoryPathEdge {
    var fromParent: String {
        switch kind {
        case .link: return "Linked by"
        case .reference: return "Mentioned by"
        case .backlink: return "Links to"
        case .mentionedBy: return "Mentions"
        case .reciprocal: return "Linked both ways with"
        case .sharedTag, .sharedTask: return "Suggested from"
        }
    }
}

/// The diagram is a two-level sample of the breadth-first tree. Group siblings
/// in parent order. Only insert a node when its connecting parent is visible.
private struct Branches {
    let columns: [[MemoryPathNode]]
    let edge: [UUID: MemoryPathEdge]
    let count: Int
    let rows: Int

    init(_ cluster: MemoryPathCluster) {
        let first = Array(cluster.notes.filter { $0.depth == 1 }.prefix(3))
        let edges = Dictionary(uniqueKeysWithValues: cluster.edges.map { ($0.to, $0) })
        let second = first.flatMap { parent in
            cluster.notes.filter { $0.depth == 2 && edges[$0.id]?.from == parent.id }
        }
        var columns = [Array(cluster.notes.prefix(1)), first]
        if !second.isEmpty { columns.append(Array(second.prefix(3))) }
        self.columns = columns
        edge = edges
        rows = columns.map(\.count).max() ?? 1
        count = columns.reduce(0) { $0 + $1.count }
    }

    func center(_ column: Int, _ row: Int, in size: CGSize) -> CGPoint {
        let x = (CGFloat(column) + 0.5) * size.width / CGFloat(columns.count)
        let y = (CGFloat(row) + 0.5) * size.height / CGFloat(columns[column].count)
        return CGPoint(x: x, y: y)
    }
}

private struct MemoryBranchMap: View {
    let tree: Branches
    let choose: (UUID) -> Void
    let open: (UUID) -> Void

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 0) {
                ForEach(tree.columns.indices, id: \.self) { index in
                    Text(["Start", "1 step", "2 steps"][index]).frame(maxWidth: .infinity)
                }
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
            GeometryReader { geo in
                Canvas { context, size in
                    for column in tree.columns.indices.dropFirst() {
                        for (row, node) in tree.columns[column].enumerated() {
                            guard let edge = tree.edge[node.id],
                                  let previous = tree.columns[column - 1].firstIndex(where: { $0.id == edge.from }) else { continue }
                            let start = tree.center(column - 1, previous, in: size)
                            let end = tree.center(column, row, in: size)
                            let half = size.width / CGFloat(tree.columns.count) / 2
                            let bend = (start.x + end.x) / 2
                            var path = Path()
                            path.move(to: CGPoint(x: start.x + half - 16, y: start.y))
                            path.addCurve(to: CGPoint(x: end.x - half + 16, y: end.y),
                                          control1: CGPoint(x: bend + 5, y: start.y),
                                          control2: CGPoint(x: bend - 5, y: end.y))
                            context.stroke(path, with: .color(Color.tide.opacity(0.5)), lineWidth: 1.6)
                        }
                    }
                }.accessibilityHidden(true).allowsHitTesting(false)
                ForEach(tree.columns.indices, id: \.self) { column in
                    ForEach(Array(tree.columns[column].enumerated()), id: \.element.id) { row, node in
                        point(node)
                            .frame(width: geo.size.width / CGFloat(tree.columns.count) - 30)
                            .position(tree.center(column, row, in: geo.size))
                    }
                }
            }.frame(height: CGFloat(tree.rows) * 69)
        }.padding(.vertical, 12)
            .background(.paper, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.line).allowsHitTesting(false))
    }

    private func point(_ node: MemoryPathNode) -> some View {
        let root = node.depth == 0
        let edge = tree.edge[node.id]
        return Button { root ? open(node.id) : choose(node.id) } label: {
            VStack(spacing: 4) {
                Text(node.title).lineLimit(2).multilineTextAlignment(.center)
                    .font(.system(size: 12.5, weight: .semibold))
                if let edge {
                    Label(edge.reason, systemImage: edge.horizontalSymbol)
                        .font(.system(size: 11.5)).foregroundStyle(.tide).lineLimit(1)
                } else {
                    Label("Open note", systemImage: "arrow.up.right")
                        .font(.system(size: 11.5)).foregroundStyle(.brand)
                }
            }.padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 57)
                .background(root ? Color.brand.opacity(0.09) : Color.tide.opacity(0.065), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(root ? Color.brand.opacity(0.3) : .tide.opacity(0.22)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(node.title + "\n" + node.excerpt)
            .accessibilityLabel(root ? "Open \(node.title)" : "Show path to \(node.title). " + (edge?.reason ?? ""))
    }
}
