import SwiftUI
import DaymarkCore

struct DashboardPage: View {
    @EnvironmentObject var model: Workspace
    var body: some View {
        GeometryReader { geo in
            let visible = model.prefs.widgets
            let grid = WidgetGrid(width: geo.size.width, spans: visible.map { model.prefs.wideWidgets.contains($0) ? 2 : 1 })
            ScrollView {
                VStack(alignment: .leading, spacing: grid.gap) {
                    if visible.isEmpty {
                        VStack(spacing: 16) {
                            EmptyPanel("Choose your widgets", symbol: "square.grid.2x2", message: "Add a view of your tasks, schedule or notes here.")
                            Button("Choose widgets") { model.modal = .board }.buttonStyle(.borderedProminent)
                        }.frame(maxWidth: .infinity).frame(height: 230).panel()
                    }
                    ForEach(grid.rows.indices, id: \.self) { row in
                        HStack(spacing: grid.gap) {
                            ForEach(grid.rows[row]) { slot in
                                WidgetCard(module: visible[slot.index])
                                    .id(visible[slot.index]).frame(width: grid.width(for: slot))
                            }
                        }
                    }
                    HStack {
                        if model.prefs.showTips && !visible.contains(.tasks) && model.items(ExamplePack.self).isEmpty && model.tasks.isEmpty && model.items(Note.self).isEmpty {
                            Button("Try a sample project", systemImage: "folder.badge.plus") { model.modal = .examples }
                                .buttonStyle(.plain).foregroundStyle(.brand)
                        }
                        Spacer()
                        Button("Edit widgets", systemImage: "slider.horizontal.3") { model.modal = .board }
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
                    Button("Hide widget") { model.prefs.hiddenWidgets.insert(module) }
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
    @State private var moving: ModuleID?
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
                    model.prefs.order = ModuleID.features
                    model.prefs.wideWidgets = [.tasks]
                    model.prefs.hiddenWidgets = []
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 530)
    }
}
