import SwiftUI

private struct PocketLayout: Codable {
    static let defaults: [PocketPage] = [.tasks, .planner, .focus, .habits, .library, .projects, .diary, .map]
    var visible = defaults.map(\.rawValue)
    var wide: Set<String> = ["tasks", "planner", "library"]
    var positions: [Int: [String: WidgetPosition]] = [:]
    var cards: [PocketPage] { visible.compactMap(PocketPage.init(rawValue:)) }
    init() {}
    init(_ data: Data) { self = (try? JSONDecoder().decode(Self.self, from: data)) ?? Self() }
    var encoded: Data { (try? JSONEncoder().encode(self)) ?? Data() }
    func grid(columns: Int) -> WidgetMosaic {
        var spots = [Int: WidgetPosition]()
        for (i, card) in cards.enumerated() { spots[i] = positions[columns]?[card.id] }
        let sizes = cards.map { wide.contains($0.id) ? WidgetSize.wide : .standard }
        // Use the same first-fit board for automatic and manual placements.
        // The desktop reading-order layout can stretch a resized card back
        // across both columns when a wide widget immediately follows it.
        if spots.isEmpty, !sizes.isEmpty { spots[0] = .init(column: 0, row: 0) }
        return WidgetMosaic(width: Double(columns) * 286 - 16, sizes: sizes, positions: spots)
    }

    mutating func place(_ page: PocketPage, at target: WidgetPosition, columns: Int) {
        guard let i = cards.firstIndex(of: page) else { return }
        let moved = grid(columns: columns).placing(i, at: target)
        for (key, value) in moved.positions {
            positions[columns, default: [:]][cards[key].id] = value
        }
    }
}

struct PocketWidgets: View {
    @AppStorage("home.layout.v1") private var preferences = Data()
    var body: some View {
        let layout = PocketLayout(preferences)
        List {
            Section("On this dashboard") {
                ForEach(PocketLayout.defaults) { item in
                    Toggle(isOn: Binding(get: { layout.visible.contains(item.id) }, set: { enabled in
                        var changed = layout
                        changed.visible.removeAll { $0 == item.id }
                        if enabled { changed.visible.append(item.id) }
                        preferences = changed.encoded
                    })) {
                        Label { Text(item.label) } icon: { Image(systemName: item.symbol).foregroundStyle(item.color) }
                    }
                }
            }
            Section {
                Button("Restore default layout") { preferences = Data() }
            } footer: {
                Text("Hold a card on Today to move or resize it. Each column count remembers its own arrangement.")
            }
        }.navigationTitle("Choose widgets")
    }
}

struct PocketHome: View {
    let open: (PocketPage) -> Void
    let search: () -> Void
    let create: () -> Void
    let quickAdd: () -> Void
    @EnvironmentObject private var store: PocketStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @AppStorage("home.layout.v1") private var preferences = Data()
    @State private var editing = false
    @State private var choosing = false
    @State private var prior: (before: Data, after: Data)?
    private struct Drag {
        let page: PocketPage
        let offset: CGSize
        let target: WidgetPosition
    }
    @GestureState private var drag: Drag?
    private var highlighted: WidgetPosition? { drag?.target }
    @State private var selected: WorkItem?

    var body: some View {
        GeometryReader { area in
            let usable = max(1, area.size.width - 32)
            let columns = textSize.isAccessibilitySize ? 1 : usable >= 950 ? 4 : usable >= 580 ? 3 : usable >= 318 ? 2 : 1
            let layout = PocketLayout(preferences)
            ScrollView {
                VStack(spacing: 14) {
                    if editing {
                        HStack {
                            Button("Widgets", systemImage: "plus") { choosing = true }
                            Spacer()
                            if let prior, preferences == prior.after {
                                Button("Undo") { preferences = prior.before; self.prior = nil }
                            }
                            Button("Auto-fit") {
                                var next = layout
                                next.positions[columns] = nil
                                save(next)
                            }.disabled(layout.positions[columns] == nil)
                        }.font(.subheadline)
                    } else {
                        HStack(spacing: 10) {
                            Button(action: search) {
                                HStack {
                                    Image(systemName: "magnifyingglass")
                                    Text("Search tasks, notes and links")
                                        .lineLimit(1)
                                    Spacer()
                                }.foregroundStyle(.secondary).font(.subheadline)
                                    .padding(.horizontal, 13).frame(minHeight: 44)
                                    .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14))
                            }
                            Button(action: quickAdd) {
                                Image(systemName: "bolt.fill")
                                    .frame(width: 44, height: 44)
                                    .foregroundStyle(Color.accentColor)
                                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                            }
                            .accessibilityLabel("Quick add")
                            .accessibilityHint("Describe a task and review its date, tags and timing.")
                            .accessibilityIdentifier("today.quickAdd")
                        }.buttonStyle(.plain)
                    }
                    if layout.cards.isEmpty {
                        ContentUnavailableView {
                            Label("Choose your widgets", systemImage: "square.grid.2x2")
                        } actions: { Button("Choose widgets") { choosing = true } }
                    } else { mosaic(layout, columns: columns, width: usable) }
                }.padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 24)
            }.background(Color(uiColor: .systemGroupedBackground))
        }
        .navigationTitle(editing ? "Arrange" : "Today")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if !editing {
                    Button { open(.planner) } label: {
                        Text(store.now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                            .font(.subheadline.weight(.medium)).lineLimit(1).fixedSize().dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    }.accessibilityLabel("Planner, " + store.now.formatted(date: .complete, time: .omitted))
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if editing {
                    Button("Done") { editing = false }.bold()
                } else {
                    Button("Edit widgets", systemImage: "slider.horizontal.3") { editing = true }
                    Button("New task", systemImage: "plus") { create() }
                }
            }
        }
        .onAppear {
            #if DEBUG
            let env = ProcessInfo.processInfo.environment
            if env["DAYMARK_MOBILE_PREVIEW"] == "1", env["DAYMARK_MOBILE_PAGE"] == "arrange" { editing = true }
            #endif
        }
        .onChange(of: editing) { prior = nil }
        .sheet(isPresented: $choosing) {
            NavigationStack {
                PocketWidgets().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { choosing = false } } }
            }
        }
        .sheet(item: $selected) { PocketTaskEditor(task: $0, isNew: false) }
    }

    private func save(_ next: PocketLayout) {
        let encoded = next.encoded
        guard encoded != preferences else { return }
        prior = (preferences, encoded)
        withAnimation(reduceMotion ? nil : .snappy) { preferences = encoded }
    }

    private func mosaic(_ layout: PocketLayout, columns: Int, width: CGFloat) -> some View {
        let grid = layout.grid(columns: columns)
        let unit = (width + 12) / CGFloat(columns)
        let pitch: CGFloat = textSize.isAccessibilitySize ? 312 : (textSize > .large ? 226 : 198)
        let cards = layout.cards
        let rows = (grid.bands.last.map { ($0.start + $0.rows) / 2 } ?? 0) + (editing ? 1 : 0)
        return ZStack(alignment: .topLeading) {
            if editing {
                ForEach(0..<(rows * columns), id: \.self) { i in
                    let cell = WidgetPosition(column: i % columns, row: (i / columns) * 2)
                    RoundedRectangle(cornerRadius: 22)
                        .strokeBorder(Color.accentColor.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [5, 6]))
                        .background(.tint.opacity(highlighted == cell ? 0.24 : 0.035), in: RoundedRectangle(cornerRadius: 22))
                        .frame(width: unit - 12, height: pitch - 12)
                        .offset(x: CGFloat(cell.column) * unit, y: CGFloat(cell.row / 2) * pitch)
                }
            }
            ForEach(grid.bands.flatMap(\.tiles)) { tile in
                let page = cards[tile.index]
                let cell = WidgetPosition(column: tile.column, row: tile.row)
                let span = min(tile.span, columns)
                let cardWidth = CGFloat(span) * unit - 12
                let card = PocketCard(page: page, roomy: cardWidth > 270, arranging: editing, open: open,
                                      edit: { selected = $0 }, create: create)
                    .frame(width: cardWidth, height: pitch - 12)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("widget." + page.id)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
                    .clipShape(RoundedRectangle(cornerRadius: 22))
                    .shadow(color: .black.opacity(0.045), radius: 6, y: 3)
                Group {
                    if editing {
                        card.allowsHitTesting(false)
                            .overlay {
                                editControls(layout, page: page, cell: cell, columns: columns,
                                             unit: unit, pitch: pitch, rows: rows)
                            }
                            .modifier(PocketWiggle(index: tile.index, enabled: !reduceMotion && !choosing && drag?.page != page))
                            .scaleEffect(!reduceMotion && drag?.page == page ? 1.035 : 1)
                            .opacity(drag?.page == page ? 0.85 : 1)
                            .offset(drag?.page == page ? drag?.offset ?? .zero : .zero)
                    } else {
                        card.simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in editing = true })
                    }
                }
                .zIndex(drag?.page == page ? 10 : 0)
                .offset(x: CGFloat(tile.column) * unit, y: CGFloat(tile.row / 2) * pitch)
            }
        }.frame(width: width, height: CGFloat(rows) * pitch - 12, alignment: .topLeading)
            .coordinateSpace(name: "homeGrid")
            .sensoryFeedback(.selection, trigger: highlighted)
    }

    private func editControls(_ layout: PocketLayout, page: PocketPage, cell: WidgetPosition, columns: Int,
                              unit: CGFloat, pitch: CGFloat, rows: Int) -> some View {
        let wide = layout.wide.contains(page.id)
        return ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 22)
                .strokeBorder(Color.accentColor.opacity(highlighted == cell ? 1 : 0.28), lineWidth: highlighted == cell ? 3 : 1.5)
                .background(.ultraThinMaterial.opacity(0.35), in: RoundedRectangle(cornerRadius: 22))
                .contentShape(Rectangle())
                .highPriorityGesture(move(page, cell: cell, layout: layout, columns: columns,
                                          unit: unit, pitch: pitch, rows: rows))
            HStack {
                Button {
                    var next = layout
                    next.visible.removeAll { $0 == page.id }
                    save(next)
                } label: { Image(systemName: "minus.circle.fill").font(.title3) }
                    .accessibilityLabel("Hide \(page.label)")
                Spacer()
                Menu {
                    Button(wide ? "Standard width" : "Double width") {
                        var next = layout
                        if wide { next.wide.remove(page.id) } else { next.wide.insert(page.id) }
                        save(next)
                    }
                    ForEach(["Left", "Right", "Up", "Down"], id: \.self) { dir in
                        let x = cell.column + (dir == "Left" ? -1 : dir == "Right" ? 1 : 0)
                        let y = cell.row + (dir == "Up" ? -2 : dir == "Down" ? 2 : 0)
                        Button("Move " + dir.lowercased()) {
                            var next = layout
                            next.place(page, at: .init(column: x, row: y), columns: columns)
                            save(next)
                        }.disabled(x < 0 || x > max(0, columns - (wide ? 2 : 1)) || y < 0 || y >= rows * 2)
                    }
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.body.bold())
                }.accessibilityLabel("Resize or move \(page.label)")
            }.padding(.horizontal, 12).padding(.vertical, 7).background(.regularMaterial, in: Capsule()).padding(9)
        }.contentShape(Rectangle())
    }

    /// Keep the drag inside the dashboard. A short hold separates reordering
    /// from scrolling and the named coordinate space stays fixed as a tile moves.
    private func move(_ page: PocketPage, cell: WidgetPosition, layout: PocketLayout,
                      columns: Int, unit: CGFloat, pitch: CGFloat, rows: Int) -> some Gesture {
        func destination(_ offset: CGSize) -> WidgetPosition {
            let span = layout.wide.contains(page.id) ? 2 : 1
            let x = cell.column + Int((offset.width / unit).rounded())
            let y = cell.row / 2 + Int((offset.height / pitch).rounded())
            return WidgetPosition(column: max(0, min(columns - span, x)),
                                  row: 2 * max(0, min(rows - 1, y)))
        }

        return LongPressGesture(minimumDuration: 0.18, maximumDistance: 18)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("homeGrid")))
            .updating($drag) { event, state, _ in
                if case .second(true, let value) = event {
                    let offset = value?.translation ?? .zero
                    state = Drag(page: page, offset: offset, target: destination(offset))
                }
            }
            .onEnded { event in
                guard editing, case .second(true, let value?) = event else { return }
                let target = destination(value.translation)
                guard target != cell else { return }
                var next = layout
                next.place(page, at: target, columns: columns)
                save(next)
            }
    }
}

private struct PocketWiggle: ViewModifier {
    let index: Int
    let enabled: Bool
    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: !enabled)) { clock in
            let phase = clock.date.timeIntervalSinceReferenceDate * 19 + Double(index) * 3
            content.rotationEffect(.degrees(enabled ? sin(phase) * 0.62 : 0))
        }
    }
}
