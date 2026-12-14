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
    var pins: [WidgetPin]?
    var widgetStyles: [String: String]?
    var widgetSizes: [String: String]?

    init(name: String, from prefs: Preferences) {
        self.name = name
        order = prefs.order
        wide = prefs.wideWidgets
        hidden = prefs.hiddenWidgets
        pins = prefs.pins
        widgetStyles = prefs.widgetStyles
        widgetSizes = prefs.widgetSizes
    }

    init(name: String, widgets: [ModuleID], wide: Set<ModuleID>, styles: [ModuleID: DashboardStyle] = [:],
         sizes: [ModuleID: WidgetSize] = [:]) {
        self.name = name
        order = widgets + ModuleID.features.filter { !widgets.contains($0) }
        hidden = Set(ModuleID.features).subtracting(widgets)
        var preferences = Preferences()
        for (module, style) in styles { preferences.setStyle(style, for: BoardItem(module)) }
        widgetStyles = preferences.widgetStyles
        preferences.wideWidgets = wide
        for (module, size) in sizes { preferences.setSize(size, for: BoardItem(module)) }
        self.wide = preferences.wideWidgets
        widgetSizes = preferences.widgetSizes
    }

    func applying(to prefs: Preferences) -> Preferences {
        var copy = prefs
        var seen = Set<ModuleID>()
        copy.order = (order + ModuleID.features).filter { $0.optional && seen.insert($0).inserted }
        copy.wideWidgets = wide.intersection(copy.order)
        copy.pins = pins
        copy.widgetStyles = widgetStyles
        copy.widgetSizes = widgetSizes
        copy.hiddenWidgets = hidden.intersection(copy.order).union(Set(copy.order).subtracting(order))
        return copy
    }

    static let standard = Self(name: "All widgets", widgets: ModuleID.features, wide: [.tasks])
    static let starters = [
        Self(name: "Plan the day", widgets: [.planner, .tasks, .focus, .review], wide: [.planner, .tasks]),
        Self(name: "Read and write", widgets: [.writing, .focus, .library, .research, .tasks], wide: [.writing]),
        Self(name: "Check on work", widgets: [.agents, .tasks, .routines, .review], wide: [.agents]),
        Self(name: "Board and calendar", widgets: [.tasks, .planner, .agents, .focus, .review],
             wide: [.tasks], styles: [.tasks: .progress, .planner: .month, .agents: .usage]),
        Self(name: "At a glance", widgets: [.tasks, .planner, .focus, .review, .habits, .agents],
             wide: [], sizes: [.tasks: .glance, .planner: .glance, .focus: .glance,
                               .review: .glance, .habits: .glance, .agents: .glance]),
        Self(name: "Plan and focus", widgets: [.tasks, .planner, .focus, .habits, .review, .agents],
             wide: [], sizes: [.tasks: .tall, .focus: .glance, .habits: .glance, .agents: .glance]),
        Self(name: "Weekly check-in", widgets: [.habits, .goals, .forecast, .projects, .focus, .review], wide: [],
             styles: [.habits: .habitHistory, .goals: .measures, .forecast: .openings,
                      .projects: .milestones, .focus: .sessionNotes]),
        Self(name: "Everyday", widgets: Preferences.firstBoard, wide: [.tasks]),
        Self(name: "Check a draft", widgets: [.briefReview, .figures, .writing, .library, .research], wide: [.briefReview, .figures],
             sizes: [.briefReview: .large]),
        Self(name: "Away from the desk", widgets: [.paperReturn, .planner, .tasks, .briefing],
             wide: [.planner], sizes: [.paperReturn: .tall]),
        Self(name: "Study", widgets: [.library, .research, .rehearsal, .listening, .focus], wide: [.library]),
        Self(name: "Team", widgets: [.agents, .questions, .claims, .proposals, .routines, .projects], wide: [.agents]),
        Self(name: "Before work", widgets: [.before, .focus, .tasks, .agents], wide: [.tasks],
             sizes: [.before: .tall, .focus: .glance, .agents: .glance]),
        Self(name: "Team handoffs", widgets: [.waits, .agents, .questions, .claims], wide: [.questions],
             sizes: [.waits: .large, .claims: .glance]),
        Self(name: "Compare answers", widgets: [.trials, .agents, .before], wide: [.agents],
             sizes: [.trials: .large, .before: .glance]),
        Self(name: "Time away", widgets: [.days, .planner, .tasks, .forecast], wide: [.planner],
             sizes: [.days: .large, .tasks: .glance]),
        Self(name: "Keep options open", widgets: [.planB, .planner, .tasks, .forecast], wide: [.planner],
             sizes: [.planB: .large, .tasks: .glance]),
        Self(name: "Between visits", widgets: [.returnWindows, .planner, .focus, .tasks], wide: [.planner],
             sizes: [.returnWindows: .tall, .tasks: .glance]),
        Self(name: "On the go", widgets: [.dispatch, .planner, .tasks, .briefing], wide: [.planner],
             sizes: [.dispatch: .tall, .tasks: .glance]),
        Self(name: "Studio", widgets: [.proofs, .canvas, .tables, .show, .desks], wide: [.proofs]),
        standard
    ]
}

struct DashboardLayoutsMenu: View {
    let width: CGFloat
    @EnvironmentObject private var model: Workspace
    @State private var managing = false
    @State private var openingSave = false
    @State private var previewing = false
    private var saved: [DashboardLayout] { model.items(DashboardLayout.self) }

    var body: some View {
        Menu {
            Button("Preview layouts…", systemImage: "rectangle.3.group") { previewing = true }
            Divider()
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
            HStack(spacing: 6) {
                Image(systemName: "rectangle.3.group").font(.system(size: 15, weight: .medium))
                if width >= 860 { Text("Layouts").font(.system(size: 13, weight: .medium)) }
            }.foregroundStyle(.mutedInk).frame(minWidth: 29, minHeight: 28)
        }.menuStyle(.borderlessButton).fixedSize().menuIndicator(.hidden)
            .accessibilityLabel("Dashboard layouts").help("Switch or save dashboard layouts")
            .sheet(isPresented: $previewing) {
                LayoutGallery(columns: model.prefs.mosaic(width: width, items: model.prefs.visibleBoard).columns)
            }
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
        }.disabled(next.visibleBoard.isEmpty)
    }
}

extension Workspace {
    func chooseDashboard(_ layout: DashboardLayout) {
        let old = DashboardLayout(name: "", from: prefs)
        let next = layout.applying(to: prefs)
        guard !next.visibleBoard.isEmpty, next != prefs else { return }
        prefs = next
        toast("Applied “\(layout.name)”") { [weak self] in
            guard let self else { return }
            guard self.prefs.order == next.order, self.prefs.hiddenWidgets == next.hiddenWidgets,
                  self.prefs.wideWidgets == next.wideWidgets, self.prefs.pins == next.pins,
                  self.prefs.widgetStyles == next.widgetStyles, self.prefs.widgetSizes == next.widgetSizes else {
                self.toast("Keep your more recent layout changes")
                return
            }
            self.prefs = old.applying(to: self.prefs)
        }
    }

    func adjustPin(_ item: BoardItem, add: Bool) {
        let old = DashboardLayout(name: "", from: prefs)
        if add { prefs.pin(item) } else { prefs.unpin(item) }
        let next = DashboardLayout(name: "", from: prefs)
        toast(add ? "Pinned to the dashboard" : "Removed from this layout") { [weak self] in
            guard let self, next.applying(to: self.prefs) == self.prefs else { return }
            self.prefs = old.applying(to: self.prefs)
        }
    }

    func hideWidget(_ item: BoardItem) {
        prefs.show(item, visible: false)
        let next = DashboardLayout(name: "", from: prefs)
        toast("Hidden from the dashboard") { [weak self] in
            guard let self, next.applying(to: self.prefs) == self.prefs else { return }
            self.prefs.show(item, visible: true)
        }
    }

    func moveWidget(_ item: BoardItem, by distance: Int, all: Bool = false) {
        let visible = all ? prefs.board : prefs.visibleBoard
        guard let index = visible.firstIndex(of: item), visible.indices.contains(index + distance) else { return }
        prefs.reposition(item, at: visible[index + distance])
    }

    func dropWidget(_ items: [String], at item: BoardItem, all: Bool = false) -> Bool {
        let prefix = "daymark-widget-"
        guard let data = items.first, data.hasPrefix(prefix) else { return false }
        let key = String(data.dropFirst(prefix.count))
        guard let source = (all ? prefs.board : prefs.visibleBoard).first(where: { $0.id == key }),
              source != item else { return false }
        prefs.reposition(source, at: item)
        return true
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
                                        Text(result.visibleBoard.isEmpty ? "These modules are off" : "\(result.visibleBoard.count) visible")
                                            .font(.system(size: 12)).foregroundStyle(.mutedInk)
                                    }
                                    Spacer(minLength: 0)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(result.visibleBoard.isEmpty).help("Apply layout")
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
                Text("Saves pins, widget styles, order, sizes and visibility. You can switch layouts without changing which modules are on.")
                    .fixedSize(horizontal: false, vertical: true).foregroundStyle(.mutedInk)
            }
            if let issue { Text(issue).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty || ((replace || existing == nil) && model.prefs.visibleBoard.isEmpty))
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
        let items = preferences.visibleBoard
        let width = Double(columns) * 286 - 16
        let grid = preferences.mosaic(width: width, items: items)
        let limit = min(8 * WidgetMosaic.pitch - WidgetMosaic.gap, grid.height)
        GeometryReader { area in
            let x = area.size.width / width
            let y = area.size.height / max(1, limit)
            ZStack(alignment: .topLeading) {
                ForEach(grid.bands.flatMap(\.tiles).filter { $0.row < 8 }) { tile in
                    let module = items[tile.index]
                    let height = min(tile.size.height, limit - grid.y(tile)) * y
                    RoundedRectangle(cornerRadius: min(4, height * 0.26))
                        .fill(module.color.opacity(0.13))
                        .overlay {
                            Image(systemName: module.symbol).foregroundStyle(module.color)
                                .font(.system(size: min(11, height * 0.7)))
                        }
                        .frame(width: grid.width(tile) * x, height: height)
                        .offset(x: grid.x(tile) * x, y: grid.y(tile) * y)
                }
            }.frame(width: area.size.width, height: area.size.height, alignment: .topLeading)
        }.accessibilityHidden(true)
    }
}
