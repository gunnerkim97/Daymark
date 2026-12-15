import SwiftUI
import DaymarkCore

struct DashboardPage: View {
    @EnvironmentObject var model: Workspace
    @State private var anchor: BoardItem?
    @State private var contentWidth = Double.infinity
    var body: some View {
        GeometryReader { geo in
            let visible = model.prefs.visibleBoard
            let width = min(contentWidth, geo.size.width)
            let grid = model.prefs.mosaic(width: geo.size.width, items: visible).fitting(width: width)
            if model.editingDashboard && !visible.isEmpty {
                WidgetArrangement(items: visible, width: geo.size.width, height: geo.size.height,
                                  startItem: anchor, remember: { anchor = $0 })
            } else {
                ScrollViewReader { reader in
                    board(visible, grid: grid, width: width)
                        .task {
                            guard let anchor, let index = visible.firstIndex(of: anchor),
                                  let band = grid.bands.first(where: { $0.tiles.contains { $0.index == index } })
                            else { return }
                            await Task.yield()
                            if !Task.isCancelled { reader.scrollTo(band.id) }
                        }
                }
            }
        }
    }

    private func board(_ visible: [BoardItem], grid: WidgetMosaic, width: CGFloat) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: WidgetMosaic.gap) {
                if visible.isEmpty {
                    VStack(spacing: 16) {
                        let enabled = ModuleID.features.contains(where: model.enabled)
                        EmptyPanel("No widgets are visible", symbol: "square.grid.2x2",
                                   message: enabled ? "Choose which cards to show on your dashboard." :
                                    "Turn on a module to choose what appears here.")
                            .fixedSize(horizontal: false, vertical: true)
                        if enabled {
                            Button("Choose widgets") { model.modal = .board }.buttonStyle(.borderedProminent)
                        } else {
                            Button("Open Modules") { model.go(.settings, section: .modules) }.buttonStyle(.borderedProminent)
                        }
                    }.frame(maxWidth: .infinity).frame(height: 230).panel()
                }
                ForEach(grid.bands) { band in
                    ZStack(alignment: .topLeading) {
                        ForEach(band.tiles) { tile in
                            let item = visible[tile.index]
                            WidgetCard(module: item) { anchor = item }
                                .id(item)
                                .frame(width: grid.width(tile), height: tile.size.height)
                                .offset(x: grid.x(tile), y: grid.y(tile) - Double(band.start) * WidgetMosaic.pitch)
                        }
                    }.frame(width: width, height: band.height, alignment: .topLeading)
                }
                HStack {
                    if model.prefs.showTips && model.enabled(.tasks) && !visible.contains(BoardItem(.tasks)) && model.items(ExamplePack.self).isEmpty && model.tasks.isEmpty && model.items(Note.self).isEmpty {
                        Button("Try a sample project", systemImage: "folder.badge.plus") { model.modal = .examples }
                            .buttonStyle(.plain).foregroundStyle(.brand)
                    }
                    Spacer()
                    Button("Guide", systemImage: "book") { model.modal = .guide }
                        .buttonStyle(.plain).foregroundStyle(.mutedInk).padding(.trailing, 12)
                    if !visible.isEmpty && !model.editingDashboard {
                        Button("Choose widgets", systemImage: "slider.horizontal.3") { model.modal = .board }
                            .buttonStyle(.plain).foregroundStyle(.mutedInk)
                    }
                }.font(.system(size: 12)).padding(.horizontal, 3).padding(.bottom, 14)
            }.frame(width: width, alignment: .leading)
                .measureBoardWidth($contentWidth)
        }.scrollClipDisabled().clipped()
    }
}

extension View {
    func measureBoardWidth(_ measured: Binding<Double>) -> some View {
        frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .background(GeometryReader { area in
                Color.clear
                    .onChange(of: area.size.width, initial: true) {
                        if area.size.width > 0 { measured.wrappedValue = area.size.width }
                    }
            })
    }
}

struct WidgetCard: View {
    @EnvironmentObject var model: Workspace
    let module: BoardItem
    var remember: () -> Void = {}
    private func arrange() {
        remember()
        model.editingDashboard = true
    }
    @State private var hovering = false
    @State private var styling = false
    var body: some View {
        let title = module.title(in: model)
        let size = model.prefs.size(module)
        let style = model.prefs.style(module)
        let openTitle = "Open " + (title ?? module.noun)
        VStack(spacing: 14) {
            heading(title, style: style)
                .help((title ?? "Unavailable") + "\nPress and hold to arrange widgets. Control-click for more options.")
                .accessibilityLabel(openTitle)
                .accessibilityValue(size.title + " widget")
                .onHover { hovering = $0 }
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.45, maximumDistance: 8)
                    .onEnded { _ in arrange() })
                .contextMenu {
                    Button(openTitle) { module.open(in: model) }.disabled(title == nil)
                    WidgetActions(item: module) { styling = true }
                    Button("Hide widget") { model.hideWidget(module) }
                    if module.isPin { PinToBoard(item: module) }
                    Button("Arrange widgets", systemImage: "hand.draw") { arrange() }
                    Button("Choose widgets…") { model.modal = .board }
                }
                .accessibilityAction(named: "Arrange widgets") { arrange() }
                .accessibilityAction(named: "Preview widget sizes") { styling = true }
            WidgetBody(item: module, style: style, size: size)
        }.panel()
            .sheet(isPresented: $styling) { WidgetStyleEditor(module, in: model.prefs) }
    }

    private func heading(_ title: String?, style: DashboardStyle) -> some View {
        Button {
            guard !model.editingDashboard else { return }
            module.open(in: model)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: module.symbol(for: style)).foregroundStyle(module.color)
                    .font(.system(size: 15, weight: .medium)).frame(width: 19, height: 21)
                Text(title ?? "Unavailable \(module.noun.lowercased())")
                    .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                if module.isPin { Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(.mutedInk) }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(hovering ? .brand : .mutedInk.opacity(0.7))
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct ArrangingWidget: View {
    @EnvironmentObject private var model: Workspace
    let module: BoardItem
    let selected: Bool
    let lifted: Bool
    let nudge: (Int, Int) -> Void
    @State private var styling = false

    var body: some View {
        let size = model.prefs.size(module)
        VStack(spacing: 11) {
            HStack(spacing: 7) {
                Image(systemName: "circle.grid.2x2.fill")
                    .font(.system(size: 11)).foregroundStyle(selected ? Color.brand : .mutedInk)
                    .accessibilityHidden(true)
                Text(module.title(in: model) ?? module.noun).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Button { styling = true } label: {
                    Label(size.title, systemImage: "rectangle.stack")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.brand)
                        .padding(.horizontal, 6).frame(height: 24)
                        .background(.brand.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).fixedSize()
                    .help("Preview \(module.module.title) widget sizes")
                    .accessibilityLabel("Resize \(module.module.title) widget")
                IconButton("Hide \(module.title(in: model) ?? module.noun)", "minus.circle") { model.hideWidget(module) }
            }.frame(height: 24)
            WidgetBody(item: module, style: model.prefs.style(module), size: size)
                .allowsHitTesting(false).accessibilityHidden(true).opacity(lifted ? 0.95 : 0.78)
        }.panel()
        .overlay {
            RoundedRectangle(cornerRadius: 17)
                .strokeBorder(selected ? Color.brand : Color.brand.opacity(0.24), lineWidth: selected ? 2 : 1)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button("Move left", systemImage: "arrow.left") { nudge(-1, 0) }
            Button("Move right", systemImage: "arrow.right") { nudge(1, 0) }
            Button("Move up", systemImage: "arrow.up") { nudge(0, -1) }
            Button("Move down", systemImage: "arrow.down") { nudge(0, 1) }
            Divider()
            Button("Move earlier") { model.moveWidget(module, by: -1) }.disabled(model.prefs.visibleBoard.first == module)
            Button("Move later") { model.moveWidget(module, by: 1) }.disabled(model.prefs.visibleBoard.last == module)
            WidgetActions(item: module) { styling = true }
            Button("Hide widget") { model.hideWidget(module) }
        }
        .sheet(isPresented: $styling) { WidgetStyleEditor(module, in: model.prefs) }
        .accessibilityAction(named: "Move earlier") { model.moveWidget(module, by: -1) }
        .accessibilityAction(named: "Move later") { model.moveWidget(module, by: 1) }
        .accessibilityAction(named: "Move up") { nudge(0, -1) }
        .accessibilityAction(named: "Move down") { nudge(0, 1) }
        .accessibilityAction(named: "Move left") { nudge(-1, 0) }
        .accessibilityAction(named: "Move right") { nudge(1, 0) }
    }
}
