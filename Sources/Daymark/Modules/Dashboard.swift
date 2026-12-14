import SwiftUI
import DaymarkCore

struct DashboardPage: View {
    @EnvironmentObject var model: Workspace
    var body: some View {
        GeometryReader { geo in
            let visible = model.prefs.visibleBoard
            let grid = model.prefs.mosaic(width: geo.size.width, items: visible)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: WidgetMosaic.gap) {
                    if model.editingDashboard && !visible.isEmpty {
                        DashboardEditBar()
                    }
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
                                Group {
                                    if model.editingDashboard { ArrangingWidget(module: item) }
                                    else { WidgetCard(module: item) }
                                }
                                .id(item)
                                .frame(width: grid.width(tile), height: tile.size.height)
                                .offset(x: grid.x(tile), y: grid.y(tile) - Double(band.start) * WidgetMosaic.pitch)
                            }
                        }.frame(width: geo.size.width, height: band.height, alignment: .topLeading)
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
                }.frame(width: geo.size.width, alignment: .leading)
            }.scrollClipDisabled().clipped()
        }
    }
}

struct WidgetCard: View {
    @EnvironmentObject var model: Workspace
    let module: BoardItem
    @State private var hovering = false
    @State private var styling = false
    var body: some View {
        let title = module.title(in: model)
        let size = model.prefs.size(module)
        let style = model.prefs.style(module)
        let openTitle = "Open " + (title ?? module.noun)
        VStack(spacing: 14) {
            heading(title, style: style)
                .help((title ?? "Unavailable") + "\nControl-click to resize or edit")
                .accessibilityLabel(openTitle)
                .accessibilityValue(size.title + " widget")
                .onHover { hovering = $0 }
                .contextMenu {
                    Button(openTitle) { module.open(in: model) }.disabled(title == nil)
                    WidgetActions(item: module) { styling = true }
                    Button("Hide widget") { model.hideWidget(module) }
                    if module.isPin { PinToBoard(item: module) }
                    Button("Edit widgets…") { model.modal = .board }
                }
                .accessibilityAction(named: "Preview widget sizes") { styling = true }
            WidgetBody(item: module, style: style, size: size)
        }.panel()
            .sheet(isPresented: $styling) { WidgetStyleEditor(module, in: model.prefs) }
    }

    private func heading(_ title: String?, style: DashboardStyle) -> some View {
        Button {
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

private struct DashboardEditBar: View {
    @EnvironmentObject private var model: Workspace
    var body: some View {
        HStack(spacing: 12) {
            Label {
                Text("Drag to move. Choose \(Image(systemName: "rectangle.stack")) to resize.")
                    .accessibilityLabel("Drag to move. Use Preview to resize a widget.")
            } icon: { Image(systemName: "hand.draw") }
            .font(.system(size: 13, weight: .medium)).foregroundStyle(.mutedInk)
            Spacer(minLength: 2)
            Button("Choose widgets…", systemImage: "plus") { model.modal = .board }
                .keyboardShortcut("e", modifiers: .command)
        }.padding(.horizontal, 14).frame(height: 45)
            .background(.brand.opacity(0.07), in: RoundedRectangle(cornerRadius: 11))
            .onExitCommand { model.editingDashboard = false }
    }
}

private struct ArrangingWidget: View {
    @EnvironmentObject private var model: Workspace
    let module: BoardItem
    @State private var targeted = false
    @State private var styling = false

    var body: some View {
        let size = model.prefs.size(module)
        VStack(spacing: 11) {
            HStack(spacing: 7) {
                Image(systemName: "line.3.horizontal").foregroundStyle(.mutedInk)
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
                .allowsHitTesting(false).accessibilityHidden(true).opacity(0.68)
        }.panel()
        .overlay {
            RoundedRectangle(cornerRadius: 17)
                .strokeBorder(targeted ? Color.brand : Color.brand.opacity(0.28),
                              style: StrokeStyle(lineWidth: targeted ? 2.5 : 1.5, dash: targeted ? [] : [5, 5]))
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button("Move earlier") { model.moveWidget(module, by: -1) }.disabled(model.prefs.visibleBoard.first == module)
            Button("Move later") { model.moveWidget(module, by: 1) }.disabled(model.prefs.visibleBoard.last == module)
            WidgetActions(item: module) { styling = true }
            Button("Hide widget") { model.hideWidget(module) }
        }
        .sheet(isPresented: $styling) { WidgetStyleEditor(module, in: model.prefs) }
        .accessibilityAction(named: "Move earlier") { model.moveWidget(module, by: -1) }
        .accessibilityAction(named: "Move later") { model.moveWidget(module, by: 1) }
        .draggable("daymark-widget-" + module.id) {
            Label(module.title(in: model) ?? module.noun, systemImage: module.symbol).foregroundStyle(module.color)
                .font(.system(size: 14, weight: .medium)).panel(padding: 15)
        }
        .dropDestination(for: String.self) { items, _ in
            model.dropWidget(items, at: module)
        } isTargeted: { targeted = $0 }
    }
}
