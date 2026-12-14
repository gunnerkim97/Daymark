import SwiftUI
import DaymarkCore

struct WorkspaceMapPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var selecting = false
    @State private var choosingGoal = false
    @State private var mode = Mode.graph
    @State private var filter: WorkReference.Kind?
    @State private var offset = 0
    @State private var goal: WorkReference?
    @State private var visited = [WorkReference]()
    @State private var initial: WorkReference?
    private enum Mode: String { case graph = "Map", list = "List" }
    private var selected: WorkReference? {
        if case .mapItem(let ref) = model.location.section { return ref }
        return initial
    }

    var body: some View {
        WorkspaceMapSnapshot { graph in
            if graph.vertices.isEmpty {
                empty
            } else if let root = selected.flatMap({ graph.vertices[$0] }) ?? graph.suggestedRoot {
                GeometryReader { frame in
                    let size = frame.size
                    VStack(alignment: .leading, spacing: 12) {
                        toolbar(root, graph: graph, width: size.width)
                        if let goal, let end = graph.vertices[goal] {
                            WorkspaceMapRoute(graph: graph, start: root, end: end,
                                              select: { move($0, from: root.id) }, close: { self.goal = nil })
                                .id(end.id)
                        } else {
                            map(root, graph: graph, size: size)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .onAppear { if initial == nil { initial = root.id } }
                        .onChange(of: model.location) { _, _ in
                            filter = nil
                            goal = nil
                            offset = 0
                        }
                }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 13) {
            EmptyPanel("Start with a link", symbol: "point.3.connected.trianglepath.dotted",
                       message: "Follow work across tasks, projects, notes, research, agents and routines. Choose a starting point to explore its links.")
                .fixedSize(horizontal: false, vertical: true)
            if model.enabled(.tasks) {
                Button("New task", systemImage: "plus") { model.newTask() }.buttonStyle(.borderedProminent)
            } else if model.enabled(.library) {
                Button("Open Library", systemImage: "books.vertical") { model.go(.library) }
            } else {
                Button("Choose modules", systemImage: "square.grid.2x2") { model.go(.settings, section: .modules) }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
    }

    private func move(_ next: WorkReference, from start: WorkReference) {
        guard next != start else { goal = nil; return }
        visited = Array((visited + [start]).suffix(32))
        filter = nil
        offset = 0
        goal = nil
        model.openMap(next)
    }

    private func toolbar(_ root: WorkVertex, graph: WorkspaceGraph, width: CGFloat) -> some View {
        ModuleToolbar {
            Button {
                while let previous = visited.popLast() {
                    if graph.vertices[previous] != nil && previous != root.id {
                        model.openMap(previous)
                        return
                    }
                }
            } label: { Image(systemName: "chevron.left") }
                .disabled(!visited.contains { graph.vertices[$0] != nil && $0 != root.id })
                .help("Previous item").accessibilityLabel("Previous item")
            Button("Find item", systemImage: "magnifyingglass") { selecting = true }
                .fixedSize().popover(isPresented: $selecting) {
                    WorkspaceMapPicker(graph: graph, title: "Start from") { next in
                        selecting = false
                        move(next, from: root.id)
                    }
                }
            Button("Find route", systemImage: "point.topleft.down.curvedto.point.bottomright.up") { choosingGoal = true }
                .fixedSize().disabled(graph.vertices.count < 2)
                .popover(isPresented: $choosingGoal) {
                    WorkspaceMapPicker(graph: graph, title: "Find a route to", excluding: root.id) { next in
                        choosingGoal = false
                        goal = next
                    }
                }
            Spacer(minLength: 0)
            if let goal, graph.vertices[goal] != nil {
                Button("Close route", systemImage: "xmark") { self.goal = nil }.fixedSize()
            } else {
                Picker("View", selection: $mode) {
                    Text("Map").tag(Mode.graph)
                    Text("List").tag(Mode.list)
                }.pickerStyle(.segmented).labelsHidden().frame(width: width < 608 ? 111 : 132)
            }
        }
    }

    @ViewBuilder private func map(_ root: WorkVertex, graph: WorkspaceGraph, size: CGSize) -> some View {
        let all = graph.neighbors(of: root.id)
        let visible = all.filter { filter == nil || $0.id.kind == filter }
        let wide = size.width >= 746
        let perPage = wide && size.height > 640 ? 8 : 6
        let first = min(offset * perPage, max(0, (visible.count - 1) / perPage * perPage))
        let items = Array(visible.dropFirst(first).prefix(perPage))
        HStack(spacing: 11) {
            Menu {
                Button("All kinds") { filter = nil; offset = 0 }
                Divider()
                ForEach(WorkReference.Kind.allCases.filter { model.enabled($0.module) }, id: \.self) { kind in
                    let count = all.lazy.filter { $0.id.kind == kind }.count
                    Button("\(kind.label) (\(count))", systemImage: kind.symbol) { filter = kind; offset = 0 }
                        .disabled(count == 0)
                }
            } label: {
                Label(filter?.label ?? "All kinds", systemImage: "line.3.horizontal.decrease.circle")
            }.fixedSize().disabled(all.isEmpty && filter == nil)
            Text(visible.count == 1 ? "1 related item" : "\(visible.count) related items").foregroundStyle(.mutedInk)
                .font(.callout.monospacedDigit())
            Spacer()
            if mode == .graph && visible.count > perPage {
                Text("\(first + 1)–\(first + items.count)").font(.callout.monospacedDigit()).foregroundStyle(.mutedInk)
                ControlGroup {
                    Button { offset = max(0, first / perPage - 1) } label: { Image(systemName: "chevron.left") }
                        .disabled(first == 0).help("Previous links").accessibilityLabel("Previous links")
                    Button { offset = first / perPage + 1 } label: { Image(systemName: "chevron.right") }
                        .disabled(first + items.count == visible.count).help("Next links").accessibilityLabel("Next links")
                }.fixedSize()
            } else if graph.count > 0 && size.width >= 690 && mode == .graph {
                Text("Select a card to center it").font(.callout).foregroundStyle(.mutedInk)
            }
        }.frame(height: 25)
        if mode == .list || items.isEmpty {
            WorkspaceMapList(root: root, items: visible, filtered: filter != nil,
                             reset: { filter = nil; offset = 0 }, select: { move($0, from: root.id) })
        } else {
            let rows = CGFloat((items.count + 1) / 2)
            let height = wide ? max(328, rows * 107 + 34) : 194 + rows * 118
            GeometryReader { frame in
                PageScroll {
                    WorkspaceMapDiagram(root: root, links: items, total: all.count, select: { move($0, from: root.id) },
                                        list: { mode = .list })
                        .frame(height: max(height, min(620, frame.size.height)))
                }.id(root.id)
            }.frame(maxHeight: max(620, height))
            if wide && size.height > height + 252 {
                WorkspaceMapNext(graph: graph, start: root.id, branches: items) { goal = $0 }
            }
        }
    }
}

private struct WorkspaceMapList: View {
    @EnvironmentObject private var model: Workspace
    let root: WorkVertex
    let items: [WorkNeighbor]
    let filtered: Bool
    let reset: () -> Void
    let select: (WorkReference) -> Void

    var body: some View {
        VStack(spacing: 13) {
            HStack(spacing: 12) {
                MapGlyph(kind: root.kind, size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(root.kind.label).foregroundStyle(root.kind.tint).font(.callout.weight(.semibold))
                    Text(root.title).font(.title3.bold()).lineLimit(3).help(root.title)
                }
                Spacer()
                Button("Open", systemImage: "arrow.up.right") { model.openMapRecord(root.id) }
            }.panel(padding: 14)
            if items.isEmpty {
                VStack(spacing: 12) {
                    EmptyPanel("No links here", symbol: "link", message: filtered ?
                               "Try another kind of item." :
                                "Link notes or assign a task to a project to see it here. Only enabled modules appear.")
                        .fixedSize(horizontal: false, vertical: true)
                    if filtered { Button("Show all kinds", action: reset) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(items) { item in
                            HStack(spacing: 12) {
                                Button { select(item.id) } label: {
                                    HStack(spacing: 11) {
                                        MapGlyph(kind: item.id.kind)
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(item.vertex.title).fontWeight(.medium).lineLimit(2).multilineTextAlignment(.leading)
                                            TagFlow {
                                                ForEach(Array(item.labels.enumerated()), id: \.offset) { _, label in
                                                    InfoTag(label, color: item.id.kind.tint, dense: true)
                                                }
                                                Text(item.vertex.detail).font(.callout).foregroundStyle(.mutedInk).lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain).help("Explore \(item.vertex.title)")
                                IconButton("Open item", "arrow.up.right") { model.openMapRecord(item.id) }
                            }.padding(.vertical, 7)
                            if items.last?.id != item.id { Divider() }
                        }
                    }.padding(.horizontal, 16).padding(.vertical, 8)
                }.id(root.id).panel(padding: 0)
            }
        }
    }
}
