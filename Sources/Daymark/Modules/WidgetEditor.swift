import DaymarkCore
import SwiftUI

struct WidgetEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @State private var highlighted: BoardItem?
    private var canPin: Bool { BoardItem.supported.contains(where: model.enabled) }

    var body: some View {
        let items = model.prefs.board
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Edit widgets").font(.title2.bold())
                Spacer()
                Button("Pin from workspace…", systemImage: "pin") { adding = true }
                    .disabled(!canPin)
            }
            Text("Drag to rearrange. Wide widgets use two columns when space allows.")
                .foregroundStyle(.mutedInk).font(.callout)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(items) { item in
                            EditorRow(item: item, first: item == items.first, last: item == items.last,
                                      highlight: item == highlighted)
                            .id(item.id)
                        }
                    }.padding(1)
                }.frame(height: 328)
                    .onChange(of: highlighted) { _, new in
                        if let new { proxy.scrollTo(new.id, anchor: .top) }
                    }
            }
            HStack {
                Button("Reset layout") { model.chooseDashboard(.standard) }
                Spacer()
                let visible = model.prefs.visibleBoard.count
                Text("\(visible) visible").foregroundStyle(.mutedInk).font(.callout).monospacedDigit()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 564)
            .sheet(isPresented: $adding) {
                PinChooser { item in
                    model.adjustPin(item, add: true)
                    adding = false
                    highlighted = item
                }.environmentObject(model)
            }
    }
}

private struct EditorRow: View {
    @EnvironmentObject private var model: Workspace
    let item: BoardItem
    let first: Bool
    let last: Bool
    let highlight: Bool
    @State private var targeted = false

    var body: some View {
        let title = item.title(in: model)
        let enabled = model.enabled(item.module)
        let active = model.prefs.shown(item)
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.mutedInk)
            Image(systemName: item.symbol).foregroundStyle(enabled ? item.color : .mutedInk).frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(title ?? (enabled ? "Unavailable \(item.noun.lowercased())" : item.module.title))
                    .fontWeight(.medium).lineLimit(1)
                if item.isPin {
                    Label("Pinned " + item.noun.lowercased(), systemImage: "pin.fill")
                        .font(.system(size: 11)).foregroundStyle(.mutedInk)
                }
            }
            Spacer(minLength: 0)
            if !enabled {
                Button("Enable \(item.module.title)") { model.prefs.disabled.remove(item.module) }
            } else if title != nil {
                Picker("Width of \(title ?? item.noun)", selection: Binding(get: { model.prefs.wide(item) }, set: { wide in
                    if model.enabled(item.module), model.prefs.wide(item) != wide { model.prefs.widthToggle(item) }
                })) {
                    Text("Compact").tag(false)
                    Text("Wide").tag(true)
                }
                .pickerStyle(.segmented).controlSize(.small).labelsHidden().frame(width: 126)
                .help("Wide uses two columns when space allows")
                IconButton("Move \(title ?? item.noun) earlier", "chevron.up") { model.moveWidget(item, by: -1, all: true) }.disabled(first)
                IconButton("Move \(title ?? item.noun) later", "chevron.down") { model.moveWidget(item, by: 1, all: true) }.disabled(last)
                Toggle("Show \(title ?? item.noun)", isOn: Binding(get: { active }, set: { model.prefs.show(item, visible: $0) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            if item.isPin {
                IconButton("Unpin from this layout", "pin.slash") { model.adjustPin(item, add: false) }
            } else { Color.clear.frame(width: 28, height: 1) }
        }.padding(.horizontal, 10).frame(height: 49)
            .background(.paper, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(targeted || highlight ? Color.brand : .line))
            .help(title ?? item.noun)
            .draggable("daymark-widget-" + item.id)
            .dropDestination(for: String.self) { items, _ in model.dropWidget(items, at: item, all: true) }
                isTargeted: { targeted = $0 }
    }
}

struct PinToBoard: View {
    @EnvironmentObject private var model: Workspace
    let item: BoardItem

    var body: some View {
        if model.enabled(item.module) {
            let pinned = model.prefs.visibleBoard.contains(item)
            Button(pinned ? "Unpin from Dashboard" : "Pin to Dashboard", systemImage: pinned ? "pin.slash" : "pin") {
                model.adjustPin(item, add: !pinned)
            }
        }
    }
}
