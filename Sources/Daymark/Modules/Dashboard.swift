import SwiftUI
import DaymarkCore

struct DashboardPage: View {
    @EnvironmentObject var model: Workspace
    var body: some View {
        GeometryReader { geo in
            let visible = model.prefs.widgets
            let grid = WidgetGrid(width: geo.size.width, spans: visible.map { model.prefs.wideWidgets.contains($0) ? 2 : 1 }, expandLast: visible.last == .projects)
            ScrollView {
                VStack(alignment: .leading, spacing: grid.gap) {
                    if model.editingDashboard {
                        DashboardEditBar()
                    }
                    if visible.isEmpty {
                        VStack(spacing: 16) {
                            EmptyPanel("Choose your widgets", symbol: "square.grid.2x2", message: "Add a view of your tasks, schedule or notes here.")
                            Button("Choose widgets") { model.modal = .board }.buttonStyle(.borderedProminent)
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
                        if model.prefs.showTips && !visible.contains(.tasks) && model.items(ExamplePack.self).isEmpty && model.tasks.isEmpty && model.items(Note.self).isEmpty {
                            Button("Try a sample project", systemImage: "folder.badge.plus") { model.modal = .examples }
                                .buttonStyle(.plain).foregroundStyle(.brand)
                        }
                        Spacer()
                        Button("Guide", systemImage: "book") { model.modal = .guide }
                            .buttonStyle(.plain).foregroundStyle(.mutedInk).padding(.trailing, 12)
                        Button("Choose widgets", systemImage: "slider.horizontal.3") { model.modal = .board }
                            .buttonStyle(.plain).foregroundStyle(.mutedInk)
                    }.font(.system(size: 12)).padding(.horizontal, 3).padding(.bottom, 14)
                }.frame(width: geo.size.width, alignment: .leading)
            }.scrollClipDisabled().clipped()
        }
    }
}

struct WidgetCard: View {
    @EnvironmentObject var model: Workspace
    let module: ModuleID
    @State private var hovering = false
    var body: some View {
        VStack(spacing: 14) {
            Button {
                model.go(module, date: [.tasks,.planner].contains(module) ? model.now : nil)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: module.symbol).foregroundStyle(module.color).font(.system(size: 15, weight: .medium))
                        .frame(width: 19, height: 21)
                    Text(module.widgetTitle).font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(hovering ? .brand : .mutedInk.opacity(0.7))
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Open \(module.title)")
                .onHover { hovering = $0 }
                .contextMenu {
                    Button("Open \(module.title)") { model.go(module, date: [.tasks,.planner].contains(module) ? model.now : nil) }
                    Button(model.prefs.wideWidgets.contains(module) ? "Use compact width" : "Use wide width") {
                        model.prefs.changeWidth(module)
                    }
                    Button("Hide widget") { model.hideWidget(module) }
                    Button("Edit widgets…") { model.modal = .board }
                }
            module.widget.frame(maxWidth: .infinity).frame(height: 200, alignment: .top)
        }.panel()
    }
}

extension Preferences {
    mutating func changeWidth(_ module: ModuleID) {
        if wideWidgets.contains(module) { wideWidgets.remove(module) } else { wideWidgets.insert(module) }
    }
    mutating func move(_ module: ModuleID, to target: ModuleID) {
        guard let a = order.firstIndex(of: module), let b = order.firstIndex(of: target), a != b else { return }
        order.remove(at: a)
        order.insert(module, at: b)
    }
}

struct WidgetEditor: View {
    @EnvironmentObject var model: Workspace
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Edit widgets").font(.title2.bold())
            Text("Drag to rearrange. Wide widgets use two columns when space allows.").foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(model.prefs.order) { module in
                        let enabled = model.enabled(module)
                        let index = model.prefs.order.firstIndex(of: module) ?? 0
                        HStack(spacing: 10) {
                            Image(systemName: "line.3.horizontal").foregroundStyle(.mutedInk)
                            Image(systemName: module.symbol).foregroundStyle(module.color).frame(width: 22)
                            Text(module.widgetTitle).fontWeight(.medium)
                            Spacer()
                            if !enabled {
                                Button("Enable module") { model.prefs.disabled.remove(module) }
                            } else {
                                Button(model.prefs.wideWidgets.contains(module) ? "Wide" : "Compact") { model.prefs.changeWidth(module) }.frame(width: 90)
                                IconButton("Move earlier", "chevron.up") { model.prefs.order.swapAt(index, index - 1) }.disabled(index == 0)
                                IconButton("Move later", "chevron.down") { model.prefs.order.swapAt(index, index + 1) }.disabled(index + 1 >= model.prefs.order.count)
                                Toggle("Show \(module.title)", isOn: Binding(get: { !model.prefs.hiddenWidgets.contains(module) }, set: {
                                    if $0 { model.prefs.hiddenWidgets.remove(module) } else { model.prefs.hiddenWidgets.insert(module) }
                                })).labelsHidden().toggleStyle(.switch).controlSize(.small)
                            }
                        }.padding(.horizontal, 12).frame(height: 47).background(.paper, in: RoundedRectangle(cornerRadius: 10))
                            .draggable("daymark-widget-" + module.rawValue)
                            .dropDestination(for: String.self) { items, _ in
                                guard let item = items.first, item.hasPrefix("daymark-widget-"), let from = ModuleID(rawValue: String(item.dropFirst(15))) else { return false }
                                model.prefs.move(from, to: module)
                                return true
                            }
                    }
                }
            }.frame(height: 360)
            HStack {
                Button("Reset layout") {
                    model.chooseDashboard(.standard)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 530)
    }
}

private struct DashboardEditBar: View {
    @EnvironmentObject private var model: Workspace
    var body: some View {
        HStack(spacing: 12) {
            Label("Drag widgets to rearrange them.", systemImage: "hand.draw")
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
    let module: ModuleID
    @State private var targeted = false

    var body: some View {
        let wide = model.prefs.wideWidgets.contains(module)
        VStack(spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "line.3.horizontal").foregroundStyle(.mutedInk)
                Text(module.widgetTitle).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                IconButton(wide ? "Use compact width" : "Use wide width",
                           wide ? "arrow.left.and.right.righttriangle.left.righttriangle.right" : "arrow.left.and.right") {
                    model.prefs.changeWidth(module)
                }
                IconButton("Hide \(module.widgetTitle)", "minus.circle") { model.hideWidget(module) }
            }.frame(height: 24)
            module.widget.allowsHitTesting(false).accessibilityHidden(true)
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
            Button("Move earlier") { model.moveWidget(module, by: -1) }.disabled(model.prefs.widgets.first == module)
            Button("Move later") { model.moveWidget(module, by: 1) }.disabled(model.prefs.widgets.last == module)
            Button(wide ? "Use compact width" : "Use wide width") { model.prefs.changeWidth(module) }
            Button("Hide widget") { model.hideWidget(module) }
        }
        .accessibilityAction(named: "Move earlier") { model.moveWidget(module, by: -1) }
        .accessibilityAction(named: "Move later") { model.moveWidget(module, by: 1) }
        .draggable("daymark-widget-" + module.rawValue) {
            Label(module.widgetTitle, systemImage: module.symbol).foregroundStyle(module.color)
                .font(.system(size: 14, weight: .medium)).panel(padding: 15)
        }
        .dropDestination(for: String.self) { items, _ in
            let prefix = "daymark-widget-"
            guard let data = items.first, data.hasPrefix(prefix),
                  let source = ModuleID(rawValue: String(data.dropFirst(prefix.count))),
                  source != module, model.prefs.widgets.contains(source) else { return false }
            model.prefs.move(source, to: module)
            return true
        } isTargeted: { targeted = $0 }
    }
}
