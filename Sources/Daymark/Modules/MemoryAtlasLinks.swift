import SwiftUI
import DaymarkCore

struct AtlasFeature<Visual: View>: View {
    let width: CGFloat
    let item: MemoryFact
    var score: Double?
    var comparisonOrigin = false
    let action: (AtlasAction) -> Void
    @ViewBuilder let visual: () -> Visual

    static var splitWidth: CGFloat { 812 }

    var body: some View {
        Group {
            if width >= Self.splitWidth {
                HStack(alignment: .top, spacing: 15) {
                    visual().frame(maxWidth: .infinity)
                    Divider()
                    AtlasDetail(item: item, score: score, comparisonOrigin: comparisonOrigin, action: action)
                        .frame(width: min(310, max(242, width * 0.28)))
                        .frame(minHeight: 376, alignment: .top)
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    visual()
                    Divider()
                    AtlasDetail(item: item, score: score, comparisonOrigin: comparisonOrigin,
                                stacked: true, action: action)
                }
            }
        }
        .panel(padding: width >= Self.splitWidth ? 16 : 12)
    }
}

struct AtlasLinks: View {
    let snapshot: MemoryAtlasSnapshot
    @Binding var selection: String?
    let width: CGFloat
    let action: (AtlasAction) -> Void
    @State private var anchor: String?
    @State private var groupsOpen = false

    private var group: MemoryAtlasGroup? {
        snapshot.groups.first { group in group.facts.contains { $0.id == selection } } ?? snapshot.groups.first
    }
    private var capacity: Int {
        let plotWidth = width >= 812 ? width - min(310, max(242, width * 0.28)) - 63 : width - 24
        return plotWidth < 463 ? 5 : (plotWidth < 770 ? 7 : 9)
    }

    var body: some View {
        if let group, let item = group.facts.first(where: { $0.id == selection }) ?? group.facts.first {
            let home = group.scene(anchor: anchor, capacity: capacity)
            let scene = home.facts.contains(where: { $0.id == item.id }) ? home : group.scene(anchor: item.id, capacity: capacity)
            if snapshot.request.isolate != nil { isolation }
            if groupsOpen {
                AtlasGroups(groups: snapshot.groups, current: group, width: width,
                            close: { groupsOpen = false }) { newGroup in
                    anchor = nil
                    selection = newGroup.facts.first?.id
                    groupsOpen = false
                }
            }
            AtlasFeature(width: width, item: item, action: action) {
                AtlasViewport(plot: AtlasPlot(scene, selected: item), action: { event in
                    if case .choose(let fact) = event { pick(fact, in: scene) }
                    else { action(event) }
                }) {
                    clusterHeading(group, scene: scene)
                }
            }
            .onAppear { selection = item.id }
            AtlasRows(title: groupTitle(group), records: group.facts.map { AtlasRecord(item: $0) },
                      selected: item.id, width: width, pageSize: 6,
                      choose: { pick($0.item, in: scene) }, action: action)
        }
    }

    private func groupTitle(_ group: MemoryAtlasGroup) -> String {
        if snapshot.request.isolate != nil { return "Nearby links" }
        return snapshot.groups.count > 1 ? group.root.name : "Relationships"
    }

    private func pick(_ item: MemoryFact, in scene: MemoryAtlasScene) {
        if !scene.facts.contains(where: { $0.id == item.id }) {
            anchor = item.id
        } else if !scene.facts.contains(where: { $0.id == anchor }) {
            anchor = scene.tree.first?.id
        }
        selection = item.id
    }

    @ViewBuilder
    private func clusterHeading(_ group: MemoryAtlasGroup, scene: MemoryAtlasScene) -> some View {
        if snapshot.groups.count > 1 {
            Button { groupsOpen.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.grid.2x2")
                    Text("\(snapshot.groups.count) groups").fontWeight(.medium).monospacedDigit()
                    Image(systemName: groupsOpen ? "chevron.up" : "chevron.down").imageScale(.small)
                }
                .foregroundStyle(.brand).frame(minHeight: 27).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Explore \(snapshot.groups.count) connected groups")
            .help("Expand a group of connected entities")
        } else {
            HStack(spacing: 6) {
                Image(systemName: group.root.kind.atlasSymbol).foregroundStyle(group.root.kind.atlasColor)
                Text(verbatim: group.root.name).fontWeight(.semibold).lineLimit(1).help(group.root.name)
            }
        }
        if group.entityCount > scene.entities.count {
            Text("\(scene.entities.count) of \(group.entityCount) nodes").monospacedDigit().fixedSize()
                .font(.system(size: 11.5)).foregroundStyle(.mutedInk).lineLimit(1)
                .accessibilityLabel("Showing \(scene.entities.count) of \(group.entityCount) entities")
                .help("Choose another row to bring its endpoints into view.")
        }
    }

    private var isolation: some View {
        HStack(spacing: 10) {
            Label("Focus", systemImage: "scope").foregroundStyle(.brand).fontWeight(.medium)
            Picker("Steps", selection: Binding(get: { snapshot.request.depth }, set: { action(.depth($0)) })) {
                Text("1 step").tag(1)
                Text("2 steps").tag(2)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 136)
            Spacer(minLength: 0)
            Button("All links") { action(.broader) }.buttonStyle(.link).fixedSize()
        }
    }
}

private struct AtlasGroups: View {
    let groups: [MemoryAtlasGroup]
    let current: MemoryAtlasGroup
    let width: CGFloat
    let close: () -> Void
    let choose: (MemoryAtlasGroup) -> Void
    @State private var start = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Connected groups").font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 4)
                AtlasPager(count: groups.count, size: 5, start: start, items: "groups") { start = $0 }
                IconButton("Close groups", "xmark") { close() }
            }.frame(minHeight: 26)
            HStack(spacing: 14) {
                Text("Center").padding(.leading, width >= 540 ? 65 : 0)
                Spacer(minLength: 0)
                Text("Entities").frame(width: 51, alignment: .trailing)
                Text("Links").frame(width: 43, alignment: .trailing)
                Color.clear.frame(width: 10, height: 1)
            }.font(.system(size: 11.5, weight: .medium)).foregroundStyle(.mutedInk).padding(.horizontal, 8)
            ForEach(groups.dropFirst(start).prefix(5)) { group in
                Button { choose(group) } label: {
                    HStack(spacing: 14) {
                        if width >= 540 {
                            AtlasGroupSample(group: group)
                        } else {
                            HStack(spacing: 8) {
                                Image(systemName: group.root.kind.atlasSymbol).frame(width: 18).foregroundStyle(group.root.kind.atlasColor)
                                Text(verbatim: group.root.name).lineLimit(1).truncationMode(.middle)
                            }
                        }
                        Spacer(minLength: 0)
                        Text("\(group.entityCount)").frame(width: 51, alignment: .trailing)
                        Text("\(group.facts.count)").frame(width: 43, alignment: .trailing)
                        Image(systemName: group.id == current.id ? "checkmark" : "chevron.right")
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(.brand).frame(width: 10)
                    }.monospacedDigit().padding(.horizontal, 8).frame(height: width >= 540 ? 54 : 34)
                        .background(group.id == current.id ? Color.brand.opacity(0.10) : .wash.opacity(0.55),
                                    in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                }.buttonStyle(.plain)
                .accessibilityLabel("\(group.root.name). \(group.entityCount) entities. \(group.facts.count) links.")
                .accessibilityHint("Expand group")
                .help("Expand \(group.root.name)")
            }
        }.panel(padding: width < 450 ? 12 : 15)
        .onAppear { start = (groups.firstIndex { $0.id == current.id } ?? 0) / 5 * 5 }
    }
}

/// A small, literal preview of the first neighborhood in each group.
private struct AtlasGroupSample: View {
    let group: MemoryAtlasGroup

    var body: some View {
        let scene = group.scene(capacity: 7)
        let focus = scene.tree[0]
        let plot = AtlasPlot(scene, selected: focus)
        HStack(spacing: 11) {
            Canvas { context, size in
                let points = plot.marks.map { mark in
                    CGPoint(x: size.width / 2 + mark.point.x * 22, y: size.height / 2 + mark.point.y * 15)
                }
                for segment in plot.segments {
                    var path = Path()
                    path.move(to: points[segment.first])
                    path.addLine(to: points[segment.last])
                    let color: Color = segment.fact.negated ? .coral : segment.fact.trust.atlasColor
                    let style = StrokeStyle(lineWidth: 1.15, dash: segment.fact.trust.established ? [] : [2, 2])
                    context.stroke(path, with: .color(color.opacity(0.66)), style: style)
                }
                for (point, mark) in zip(points, plot.marks) {
                    let r: CGFloat = mark.primary ? 3.8 : 2.7
                    let box = CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)
                    context.fill(Path(ellipseIn: box), with: .color(mark.tint))
                }
            }
            .frame(width: 54, height: 39).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: group.root.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(verbatim: focus.atlasStatement).font(.system(size: 11.5)).foregroundStyle(.mutedInk).lineLimit(1)
            }
        }
    }
}
