import SwiftUI

struct PocketMap: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selected: WorkReference?
    @State private var trail = [WorkReference]()
    @State private var choosing = false
    @State private var route = PocketRecordRoute()
    @State private var page = 0
    private static let pageSize = 4

    init(start: WorkReference? = nil) {
        _selected = State(initialValue: start)
    }

    var body: some View {
        PocketConnectionReader { graph in
            Group {
                if let graph {
                    if let key = selected ?? graph.start, let vertex = graph.vertices[key] {
                        neighborhood(vertex, graph: graph)
                    } else {
                        ContentUnavailableView {
                            Label(selected == nil ? "No records yet" : "Record unavailable", systemImage: "point.3.connected.trianglepath.dotted")
                        } description: {
                            Text("Choose a task, project or note to see its saved links.")
                        } actions: {
                            if graph.start != nil { Button("Choose a record") { choosing = true }.buttonStyle(.bordered) }
                        }
                    }
                } else {
                    ProgressView("Finding connections…")
                }
            }
            .onChange(of: graph?.id, initial: true) {
                guard let graph else { return }
                if selected == nil { selected = graph.start }
                trail.removeAll { graph.vertices[$0] == nil }
                page = 0
            }
            .toolbar {
                if let graph, !trail.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            ForEach(trail.indices.reversed(), id: \.self) { index in
                                if let previous = graph.vertices[trail[index]] {
                                    Button {
                                        selected = previous.id
                                        trail = Array(trail.prefix(index))
                                        page = 0
                                    } label: {
                                        Label(previous.title, systemImage: previous.symbol)
                                    }
                                }
                            }
                        } label: {
                            Label("Map history", systemImage: "clock.arrow.circlepath")
                        }
                    }
                }
            }
            .sheet(isPresented: $choosing) {
                NavigationStack {
                    PocketSearchList(graph: graph) { item in
                        if let current = selected, graph?.vertices[current] != nil { follow(item.id, from: current) }
                        else { selected = item.id; page = 0 }
                        choosing = false
                    }
                    .navigationTitle("Find a record").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { choosing = false } } }
                }
            }
        }
        .navigationTitle("Map")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Find a record", systemImage: "magnifyingglass") { choosing = true }
            }
        }
        .pocketRecordRoute($route)
    }

    private func follow(_ target: WorkReference, from source: WorkReference) {
        guard target != source else { return }
        trail.append(source)
        if trail.count > 64 { trail.removeFirst() }
        selected = target
        page = 0
    }

    private func neighborhood(_ vertex: WorkVertex, graph: PocketConnections) -> some View {
        let links = graph.adjacent[vertex.id] ?? []
        let shown = Array(links.dropFirst(page * Self.pageSize).prefix(Self.pageSize))
        return ScrollViewReader { reader in
            List {
                Section {
                    Button { route.open(vertex, in: store) } label: {
                        HStack {
                            PocketNodeTitle(vertex: vertex)
                            Text(vertex.kind == .task ? "Edit" : "Open").font(.subheadline.weight(.medium)).foregroundStyle(Color.accentColor)
                        }
                    }
                    .buttonStyle(.plain).id("center")
                    if !links.isEmpty && !typeSize.isAccessibilitySize {
                        NeighborhoodDiagram(center: vertex, links: shown, select: { follow($0, from: vertex.id) },
                                            open: { route.open(vertex, in: store) })
                            .listRowInsets(EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8))
                            .accessibilityHidden(true)
                        if links.count > Self.pageSize { pages(links.count) }
                    }
                } header: {
                    if let prior = trail.last, let previous = graph.vertices[prior] {
                        Button {
                            selected = trail.popLast()
                            page = 0
                        } label: {
                            Label("Back to \(previous.title)", systemImage: "arrow.turn.up.left")
                                .font(.subheadline.weight(.medium)).lineLimit(1)
                                .frame(minHeight: 40).textCase(nil)
                        }
                        .accessibilityHint("Retrace one step on the map")
                    }
                }
                if links.isEmpty {
                    ContentUnavailableView {
                        Label("No connections yet", systemImage: "link")
                    } description: {
                        Text("Assign a task to a project, attach a note to a task or link two notes.")
                    } actions: {
                        Button("Find another record") { choosing = true }.buttonStyle(.bordered)
                    }
                } else {
                    Section {
                        ForEach(links) { item in
                            Button { follow(item.id, from: vertex.id) } label: {
                                HStack {
                                    PocketNodeTitle(vertex: item.vertex, reasons: Array(item.labels))
                                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Moves this record to the center of the map")
                        }
                    } header: {
                        HStack {
                            Text("Connections")
                            Spacer()
                            Text(links.count, format: .number).monospacedDigit()
                        }
                    } footer: {
                        Text("Choose a connection to follow it. Open the centered record to see its details.")
                    }
                }
            }
            .onChange(of: vertex.id) { reader.scrollTo("center", anchor: .top) }
        }
    }

    private func pages(_ count: Int) -> some View {
        let total = (count + Self.pageSize - 1) / Self.pageSize
        return HStack {
            Button { page -= 1 } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }.disabled(page == 0).accessibilityLabel("Previous connections")
            Spacer()
            Text("Page \(page + 1) of \(total)").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            Spacer()
            Button { page += 1 } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }.disabled(page + 1 >= total).accessibilityLabel("Next connections")
        }
        .buttonStyle(.borderless)
    }
}

/// A bounded diagram and a full text list share the same ordered neighbors.
/// Each card is a real button. Lines carry no independent hit regions.
private struct NeighborhoodDiagram: View {
    let center: WorkVertex
    let links: [WorkNeighbor]
    let select: (WorkReference) -> Void
    let open: () -> Void
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 290

    private func point(_ index: Int, _ size: CGSize) -> CGPoint {
        let top = size.height * 0.155
        let bottom = size.height - top
        switch links.count {
        case 1: return CGPoint(x: size.width / 2, y: bottom)
        case 2: return CGPoint(x: size.width / 2, y: index == 0 ? top : bottom)
        case 3 where index == 2: return CGPoint(x: size.width / 2, y: bottom)
        default:
            return CGPoint(x: size.width * (index.isMultiple(of: 2) ? 0.25 : 0.75), y: index < 2 ? top : bottom)
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let origin = CGPoint(x: size.width / 2, y: size.height * (links.count == 1 ? 0.23 : 0.5))
            ZStack {
                ForEach(Array(links.enumerated()), id: \.element.id) { index, item in
                    let point = point(index, size)
                    Path { path in
                        path.move(to: origin)
                        path.addCurve(to: point, control1: CGPoint(x: origin.x, y: origin.y + (point.y - origin.y) * 0.58),
                                      control2: CGPoint(x: point.x, y: origin.y + (point.y - origin.y) * 0.42))
                    }
                    .stroke(item.vertex.tint.opacity(0.6), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .allowsHitTesting(false)
                    Button { select(item.id) } label: {
                        card(item.vertex, active: false, width: min(220, size.width * 0.47), height: size.height * 0.27)
                    }
                    .position(point)
                }
                Button(action: open) {
                    card(center, active: true, width: min(260, size.width * 0.61), height: size.height * 0.27)
                }
                .position(origin)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: 620).frame(height: links.count == 1 ? height * 0.81 : height)
        .frame(maxWidth: .infinity)
    }

    private func card(_ vertex: WorkVertex, active: Bool, width: CGFloat, height: CGFloat) -> some View {
        VStack(spacing: 4) {
            Label(vertex.kind.label, systemImage: vertex.symbol)
                .font(.caption.weight(.semibold)).foregroundStyle(active ? Color.white : vertex.tint)
            Text(vertex.title).font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                .foregroundStyle(active ? Color.white : Color.primary).lineLimit(2).minimumScaleFactor(0.84)
        }
        .padding(.horizontal, 7)
        .frame(width: width, height: height)
        .background {
            RoundedRectangle(cornerRadius: 15).fill(Color(uiColor: .secondarySystemGroupedBackground))
                .overlay { RoundedRectangle(cornerRadius: 15).fill(active ? Color.accentColor : vertex.tint.opacity(0.09)) }
                .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(vertex.tint.opacity(active ? 0 : 0.28)) }
        }
        .contentShape(Rectangle())
    }
}
