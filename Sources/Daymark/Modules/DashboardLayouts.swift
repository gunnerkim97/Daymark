import SwiftUI
import DaymarkCore

/// A named snapshot of widget placement. Module switches, colors and
/// session preferences stay independent of the selected layout.
struct DashboardLayout: Record {
    static let kind = "dashboardLayout"
    var id = UUID()
    var name: String
    var order: [ModuleID]
    var wide: Set<ModuleID>
    var hidden: Set<ModuleID>

    init(name: String, from prefs: Preferences) {
        self.name = name
        order = prefs.order
        wide = prefs.wideWidgets
        hidden = prefs.hiddenWidgets
    }

    init(name: String, widgets: [ModuleID], wide: Set<ModuleID>) {
        self.name = name
        order = widgets + ModuleID.features.filter { !widgets.contains($0) }
        self.wide = wide
        hidden = Set(ModuleID.features).subtracting(widgets)
    }

    func applying(to prefs: Preferences) -> Preferences {
        var copy = prefs
        var seen = Set<ModuleID>()
        copy.order = (order + ModuleID.features).filter { $0.optional && seen.insert($0).inserted }
        copy.wideWidgets = wide.intersection(copy.order)
        copy.hiddenWidgets = hidden.intersection(copy.order)
        return copy
    }

    static let standard = Self(name: "All widgets", widgets: ModuleID.features, wide: [.tasks])
    static let starters = [
        Self(name: "Plan the day", widgets: [.planner, .tasks, .focus, .review], wide: [.planner, .tasks]),
        Self(name: "Read and write", widgets: [.research, .library, .focus, .tasks], wide: [.research, .library]),
        Self(name: "Check on work", widgets: [.agents, .tasks, .routines, .review], wide: [.agents]),
        standard
    ]
}

struct DashboardLayoutsMenu: View {
    @EnvironmentObject private var model: Workspace
    @State private var managing = false
    @State private var openingSave = false
    private var saved: [DashboardLayout] { model.items(DashboardLayout.self) }

    var body: some View {
        Menu {
            if !saved.isEmpty {
                Section("Saved layouts") {
                    ForEach(saved) { layout in button(layout) }
                }
            }
            Section("Starting points") {
                ForEach(DashboardLayout.starters) { layout in button(layout) }
            }
            Divider()
            Button("Save layout as…", systemImage: "square.and.arrow.down") { openingSave = true }
            if !saved.isEmpty {
                Button("Manage saved layouts…", systemImage: "square.grid.2x2") { managing = true }
            }
        } label: {
            Image(systemName: "rectangle.3.group").font(.system(size: 15, weight: .medium))
                .foregroundStyle(.mutedInk).frame(width: 29, height: 28)
        }.menuStyle(.borderlessButton).fixedSize().menuIndicator(.hidden)
            .accessibilityLabel("Dashboard layouts").help("Switch or save dashboard layouts")
            .sheet(isPresented: $openingSave) { LayoutNaming(existing: nil) }
            .sheet(isPresented: $managing) { LayoutManager() }
    }

    private func button(_ layout: DashboardLayout) -> some View {
        let next = layout.applying(to: model.prefs)
        let same = next == model.prefs
        return Button {
            guard !same else { return }
            model.chooseDashboard(layout)
        } label: {
            if same { Label(layout.name, systemImage: "checkmark") }
            else { Text(layout.name) }
        }.disabled(next.widgets.isEmpty)
    }
}

extension Workspace {
    func chooseDashboard(_ layout: DashboardLayout) {
        let old = DashboardLayout(name: "", from: prefs)
        let next = layout.applying(to: prefs)
        guard !next.widgets.isEmpty, next != prefs else { return }
        prefs = next
        toast("Applied “\(layout.name)”") { [weak self] in
            guard let self else { return }
            guard self.prefs.order == next.order, self.prefs.hiddenWidgets == next.hiddenWidgets,
                  self.prefs.wideWidgets == next.wideWidgets else {
                self.toast("Keep your more recent layout changes")
                return
            }
            self.prefs = old.applying(to: self.prefs)
        }
    }

    func hideWidget(_ id: ModuleID) {
        prefs.hiddenWidgets.insert(id)
        toast("Hidden from the dashboard") { [weak self] in
            self?.prefs.hiddenWidgets.remove(id)
        }
    }

    func moveWidget(_ module: ModuleID, by distance: Int) {
        let visible = prefs.widgets
        guard let index = visible.firstIndex(of: module), visible.indices.contains(index + distance) else { return }
        prefs.move(module, to: visible[index + distance])
    }
}

private struct LayoutManager: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: DashboardLayout?
    @State private var editing: DashboardLayout?

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("Saved layouts").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Text("Choose a layout to apply it. Disabled modules stay off.").foregroundStyle(.mutedInk)
            ScrollView {
                LazyVStack(spacing: 10) {
                    if model.items(DashboardLayout.self).isEmpty {
                        EmptyPanel("No saved layouts", symbol: "rectangle.3.group", message: "Use the layouts menu on the dashboard to save one.")
                            .frame(height: 220)
                    }
                    ForEach(model.items(DashboardLayout.self)) { layout in
                        let result = layout.applying(to: model.prefs)
                        HStack(spacing: 10) {
                            Button {
                                model.chooseDashboard(layout)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    LayoutDiagram(preferences: result, columns: 3)
                                        .frame(width: 116, height: 69)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(layout.name).fontWeight(.semibold).lineLimit(2).multilineTextAlignment(.leading)
                                        Text(result.widgets.isEmpty ? "These modules are off" : "\(result.widgets.count) visible")
                                            .font(.system(size: 12)).foregroundStyle(.mutedInk)
                                    }
                                    Spacer(minLength: 0)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(result.widgets.isEmpty).help("Apply layout")
                            IconButton("Rename or update", "pencil") { editing = layout }
                            IconButton("Remove saved layout", "trash") { deleting = layout }
                        }.panel(padding: 11)
                    }
                }
            }.frame(height: 290)
        }.frame(width: 441).padding(22).background(.canvas)
            .sheet(item: $editing) { layout in LayoutNaming(existing: layout) }
            .confirmationDialog("Remove this saved layout?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { layout in
                Button("Remove “\(layout.name)”", role: .destructive) { model.remove(layout) }
            } message: { _ in Text("Your current dashboard will stay as it is.") }
    }
}

private struct LayoutNaming: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let existing: DashboardLayout?
    @State private var name: String
    @State private var replace = false
    @State private var issue: String?
    @FocusState private var focused: Bool

    init(existing: DashboardLayout?) {
        self.existing = existing
        _name = State(initialValue: existing?.name ?? "")
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var draft: DashboardLayout {
        var copy = existing ?? DashboardLayout(name: trimmed, from: model.prefs)
        if replace {
            let id = copy.id
            copy = DashboardLayout(name: trimmed, from: model.prefs)
            copy.id = id
        }
        copy.name = trimmed
        return copy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(existing == nil ? "Save dashboard layout" : "Edit saved layout").font(.title2.bold())
            TextField("Layout name", text: $name).focused($focused)
            if existing != nil { Toggle("Update with current arrangement", isOn: $replace) }
            let result = draft.applying(to: model.prefs)
            HStack(spacing: 16) {
                LayoutDiagram(preferences: result, columns: 3).frame(width: 135, height: 85)
                Text("Saves widget order, sizes and visibility. You can switch layouts without changing which modules are on.")
                    .fixedSize(horizontal: false, vertical: true).foregroundStyle(.mutedInk)
            }
            if let issue { Text(issue).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty || ((replace || existing == nil) && model.prefs.widgets.isEmpty))
            }
        }.frame(width: 395).padding(22).onAppear { focused = true }
    }

    private func save() {
        guard trimmed.count <= 60 else { issue = "Use a name of up to 60 characters."; return }
        let layout = draft
        do {
            try model.db.transaction {
                let others = try model.db.all(DashboardLayout.self)
                guard others.first(where: { $0.id == layout.id }) == existing else {
                    throw DaymarkError("This layout has changed. Reopen it to continue.")
                }
                guard !(others + DashboardLayout.starters).contains(where: {
                    $0.id != layout.id && $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
                }) else { throw DaymarkError("There’s already a layout with that name.") }
                try model.db.save(layout)
            }
            model.reload()
            dismiss()
            model.toast("Layout saved")
        } catch { issue = error.localizedDescription }
    }
}

private struct LayoutDiagram: View {
    let preferences: Preferences
    let columns: Int
    var body: some View {
        let items = preferences.widgets
        let grid = WidgetGrid(width: Double(columns) * 286 - 16, spans: items.map { preferences.wideWidgets.contains($0) ? 2 : 1 }, expandLast: items.last == .projects)
        Grid(alignment: .leading, horizontalSpacing: 4, verticalSpacing: 4) {
            ForEach(grid.rows.indices, id: \.self) { row in
                GridRow {
                    ForEach(grid.rows[row]) { slot in
                        let module = items[slot.index]
                        RoundedRectangle(cornerRadius: 4)
                            .fill(module.color.opacity(0.13))
                            .overlay { Image(systemName: module.symbol).foregroundStyle(module.color).font(.system(size: 10)) }
                            .gridCellColumns(slot.span)
                    }
                    let spare = columns - grid.rows[row].reduce(0) { $0 + $1.span }
                    if spare > 0 { Color.clear.gridCellColumns(spare) }
                }
            }
        }.accessibilityHidden(true)
    }
}
