import SwiftUI
import DaymarkCore

struct DashboardPage: View {
    @EnvironmentObject var model: Workspace
    var body: some View {
        GeometryReader { geo in
            let visible = model.prefs.visibleBoard
            let grid = WidgetGrid(width: geo.size.width, spans: visible.map { model.prefs.wide($0) ? 2 : 1 }, expandLast: visible.last == BoardItem(.projects))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: grid.gap) {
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
                    ForEach(grid.rows.indices, id: \.self) { row in
                        HStack(spacing: grid.gap) {
                            ForEach(grid.rows[row]) { slot in
                                Group {
                                    if model.editingDashboard {
                                        ArrangingWidget(module: visible[slot.index])
                                    } else {
                                        WidgetCard(module: visible[slot.index])
                                    }
                                }.id(visible[slot.index]).frame(width: grid.width(for: slot))
                            }
                        }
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
        let offersStyles = model.prefs.styles(module).count > 1
        VStack(spacing: 14) {
            Button {
                module.open(in: model)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: module.symbol).foregroundStyle(module.color).font(.system(size: 15, weight: .medium))
                        .frame(width: 19, height: 21)
                    Text(title ?? "Unavailable \(module.noun.lowercased())")
                        .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    if module.isPin { Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(.mutedInk) }
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(hovering ? .brand : .mutedInk.opacity(0.7))
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help((title ?? "Unavailable") + (offersStyles ? "\nControl-click to change style" : ""))
                .onHover { hovering = $0 }
                .contextMenu {
                    Button("Open " + (title ?? module.noun)) { module.open(in: model) }.disabled(title == nil)
                    if offersStyles {
                        Button("Change style…", systemImage: "rectangle.stack") { styling = true }
                    }
                    Button(model.prefs.wide(module) ? "Use compact width" : "Use wide width") {
                        model.prefs.widthToggle(module)
                    }
                    Button("Hide widget") { model.hideWidget(module) }
                    if module.isPin { PinToBoard(item: module) }
                    Button("Edit widgets…") { model.modal = .board }
                }
            BoardContent(item: module).frame(maxWidth: .infinity).frame(height: 200, alignment: .top)
        }.panel()
            .sheet(isPresented: $styling) { WidgetStyleEditor(module, in: model.prefs) }
    }
}

extension Preferences {
    mutating func changeWidth(_ module: ModuleID) {
        if wideWidgets.contains(module) { wideWidgets.remove(module) } else { wideWidgets.insert(module) }
    }

}

private struct DashboardEditBar: View {
    @EnvironmentObject private var model: Workspace
    var body: some View {
        HStack(spacing: 12) {
            Label {
                if model.prefs.visibleBoard.contains(where: { model.prefs.styles($0).count > 1 }) {
                    Text("Drag to move. Choose \(Image(systemName: "rectangle.stack")) to change style.")
                        .accessibilityLabel("Drag to move. Use Change style for a different widget.")
                } else {
                    Text("Drag widgets to rearrange them.")
                }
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
        let wide = model.prefs.wide(module)
        VStack(spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "line.3.horizontal").foregroundStyle(.mutedInk)
                Text(module.title(in: model) ?? module.noun).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if model.prefs.styles(module).count > 1 {
                    IconButton("Change \(module.module.title) style", "rectangle.stack") { styling = true }
                }
                IconButton(wide ? "Use compact width" : "Use wide width",
                           wide ? "arrow.left.and.right.righttriangle.left.righttriangle.right" : "arrow.left.and.right") {
                    model.prefs.widthToggle(module)
                }
                IconButton("Hide \(module.title(in: model) ?? module.noun)", "minus.circle") { model.hideWidget(module) }
            }.frame(height: 24)
            BoardContent(item: module).allowsHitTesting(false).accessibilityHidden(true)
                .frame(maxWidth: .infinity).frame(height: 199, alignment: .top)
                .opacity(0.68)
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
            Button(wide ? "Use compact width" : "Use wide width") { model.prefs.widthToggle(module) }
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
