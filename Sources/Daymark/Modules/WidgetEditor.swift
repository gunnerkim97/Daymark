import DaymarkCore
import SwiftUI

/// Filters never change board order. Locate returns to the full board before
/// dragging or using either move button, so no hidden neighbors are displaced.
struct WidgetCatalogFilter: Equatable {
    enum Scope: String, CaseIterable {
        case all = "All", visible = "Visible", hidden = "Hidden", pins = "Pins"
    }

    var scope = Scope.all
    var query = ""
    var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var active: Bool { scope != .all || !term.isEmpty }

    /// Match a view that the user can actually choose. Singular pins keep
    /// their own titles and never inherit the parent module's other views.
    func preview(_ item: BoardItem, in prefs: Preferences) -> DashboardStyle? {
        guard !term.isEmpty, item.isMain, !item.module.title.localizedStandardContains(term),
              !prefs.style(item).choice(for: item.module).localizedStandardContains(term) else { return nil }
        return prefs.styleChoices(item).first { $0.choice(for: item.module).localizedStandardContains(term) }
    }

    @MainActor func items(in model: Workspace) -> [BoardItem] {
        let prefs = model.prefs
        let search = term
        return prefs.board.filter { item in
            switch scope {
            case .all: break
            case .visible: guard prefs.available(item), prefs.shown(item) else { return false }
            case .hidden: guard !prefs.available(item) || !prefs.shown(item) else { return false }
            case .pins: guard item.isPin else { return false }
            }
            if search.isEmpty || item.module.title.localizedStandardContains(search) { return true }
            // Resolve pin names exclusively through the guarded, live title.
            if item.title(in: model)?.localizedStandardContains(search) == true { return true }
            if item.isPin { return false }
            return prefs.styleChoices(item).contains { $0.choice(for: item.module).localizedStandardContains(search) }
        }
    }
}

struct WidgetEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @State private var gallery = false
    @State private var styling: BoardItem?
    @State private var widgetUndo: UUID?
    @State private var filter = WidgetCatalogFilter()
    @State private var highlighted: BoardItem?
    @FocusState private var finding: Bool
    // Align two rows above and three below the chosen row when possible.
    private let revealAnchor = UnitPoint(x: 0.5, y: 0.4)
    private var canPin: Bool { BoardItem.supported.contains(where: model.enabled) }

    var body: some View {
        let items = filter.items(in: model)
        let selected = selection(items)
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Edit widgets").font(.title2.bold())
                Spacer()
                Button("Pin from workspace…", systemImage: "pin") { adding = true }
                    .disabled(!canPin)
            }
            HStack(spacing: 12) {
                CatalogField(prompt: "Find widgets and pins", query: $filter.query, focused: $finding,
                             arrow: navigate, submit: submitSelection)
                Picker("Show widgets", selection: $filter.scope) {
                    ForEach(WidgetCatalogFilter.Scope.allCases, id: \.self) { scope in Text(scope.rawValue).tag(scope) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            HStack {
                Text(filter.active ? "Choose Locate to rearrange a widget in the full list." :
                     model.prefs.widgetPositions != nil ? "Reordering resets positions at every width. Drag on Dashboard to change just this width." :
                     "Drag to rearrange. Use the plus button for a second view.")
                Spacer(minLength: 2)
                Text(items.count == 1 ? "1 widget" : "\(items.count) widgets").monospacedDigit()
            }.foregroundStyle(.mutedInk).font(.callout)
            results(items, selected: selected).frame(height: 326)
            HStack {
                Button("Layouts…", systemImage: "rectangle.3.group") { gallery = true }
                if let widgetUndo, model.notice?.id == widgetUndo {
                    Button("Undo") { model.undoNotice() }.keyboardShortcut("z")
                }
                Spacer()
                let visible = model.prefs.visibleBoard.count
                Text("\(visible) visible").foregroundStyle(.mutedInk).font(.callout).monospacedDigit()
                Button("Done") { dismiss() }.keyboardShortcut(finding && filter.active ? nil : .defaultAction)
            }
        }.padding(22).frame(width: 564).background(.canvas).foregroundStyle(.ink).tint(.brand)
            .onChange(of: model.notice?.id) { _, id in
                if model.notice?.undo != nil { widgetUndo = id }
            }
            .sheet(item: $styling) { item in
                WidgetStyleEditor(item, in: model.prefs, preview: filter.preview(item, in: model.prefs)) { widgetUndo = $0 }
            }
            .sheet(isPresented: $gallery) {
                LayoutGallery { reveal(model.prefs.visibleBoard.first) }
            }
            .sheet(isPresented: $adding) {
                PinChooser { item in
                    model.adjustPin(item, add: true)
                    adding = false
                    reveal(item)
                }.environmentObject(model)
            }
    }

    @ViewBuilder private func results(_ items: [BoardItem], selected: BoardItem?) -> some View {
        if items.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "square.grid.2x2").font(.title).foregroundStyle(.mutedInk)
                Text("No matching widgets").font(.headline)
                Button("Show all") { reveal(nil) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(items) { item in
                            WidgetEditorRow(item: item, first: item == items.first, last: item == items.last,
                                            highlight: item == selected, preview: filter.preview(item, in: model.prefs),
                                            locate: filter.active ? { reveal(item) } : nil) { styling = item }
                                .id(item.id)
                        }
                    }.frame(width: 500).padding(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                .id(filter.active)
                .onAppear {
                    if !filter.active, let highlighted { proxy.scrollTo(highlighted.id, anchor: revealAnchor) }
                }
                .onChange(of: filter) {
                    if filter.active {
                        highlighted = nil
                        if let first = items.first { proxy.scrollTo(first.id, anchor: .top) }
                    } else if let highlighted {
                        proxy.scrollTo(highlighted.id, anchor: revealAnchor)
                    }
                }
                .onChange(of: highlighted) { _, new in
                    if let new { proxy.scrollTo(new.id, anchor: filter.active ? nil : revealAnchor) }
                }
            }
        }
    }

    private func selection(_ items: [BoardItem]) -> BoardItem? {
        if let highlighted, items.contains(highlighted) { return highlighted }
        return finding && filter.active ? items.first : nil
    }

    private func submitSelection() {
        if !filter.active { dismiss(); return }
        let items = filter.items(in: model)
        guard let item = selection(items), model.prefs.available(item), item.title(in: model) != nil else { return }
        styling = item
    }

    private func navigate(_ key: KeyEquivalent) -> KeyPress.Result {
        let items = filter.items(in: model)
        guard filter.active, key == .downArrow || key == .upArrow, let chosen = selection(items),
              let index = items.firstIndex(of: chosen) else { return .ignored }
        let next = index + (key == .downArrow ? 1 : -1)
        if items.indices.contains(next) { highlighted = items[next] }
        return .handled
    }

    private func reveal(_ item: BoardItem?) {
        finding = false
        filter = WidgetCatalogFilter()
        highlighted = item
    }
}

struct WidgetEditorRow: View {
    @EnvironmentObject private var model: Workspace
    let item: BoardItem
    let first: Bool
    let last: Bool
    let highlight: Bool
    var preview: DashboardStyle?
    var locate: (() -> Void)?
    let editStyle: () -> Void
    @State private var targeted = false

    var body: some View {
        if locate != nil { row }
        else {
            row.draggable("daymark-widget-" + item.id)
                .dropDestination(for: String.self) { items, _ in model.dropWidget(items, at: item, all: true) }
                    isTargeted: { targeted = $0 }
        }
    }

    private var row: some View {
        let title = item.title(in: model)
        let enabled = model.prefs.available(item)
        let active = model.prefs.shown(item)
        let offersStyles = item.styles.count > 1
        let fallback = enabled ? "Unavailable \(item.noun.lowercased())" : item.module.title
        return HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.mutedInk).opacity(locate == nil ? 1 : 0).accessibilityHidden(true)
            Image(systemName: item.symbol(for: model.prefs.style(item))).foregroundStyle(enabled ? item.color : .mutedInk).frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(offersStyles ? item.module.title : title ?? fallback)
                    .fontWeight(.medium).lineLimit(1).minimumScaleFactor(0.92)
                if offersStyles {
                    let style = model.prefs.style(item)
                    Text(enabled ? style.choice(for: item.module) : "Unavailable")
                        .font(.system(size: 11.5)).foregroundStyle(.mutedInk).lineLimit(1)
                        .help(enabled ? style.choice(for: item.module) : "Unavailable")
                } else if item.isPin {
                    Label(item.noun, systemImage: "pin.fill")
                        .font(.system(size: 11)).foregroundStyle(.mutedInk).lineLimit(1)
                        .accessibilityLabel("Pinned " + item.noun.lowercased())
                }
            }
            Spacer(minLength: 0)
            if !model.enabled(item.module) {
                Button("Enable \(item.module.title)") { model.prefs.disabled.remove(item.module) }
            } else if !enabled {
                let missing = model.prefs.missingWidgetDependencies(item.module).map(\.title)
                Text("Needs " + missing.joined(separator: " and "))
                    .font(.callout).foregroundStyle(.mutedInk)
            } else if title != nil {
                if let preview {
                    // Filtering can match the unselected view. Inline size and
                    // visibility controls would still affect the current one.
                    Button(action: editStyle) {
                        Text("Preview \(preview.choice(for: item.module))…")
                            .frame(width: 160, height: 28).contentShape(Rectangle())
                    }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(.brand)
                } else {
                    Button(action: editStyle) {
                        Text("Preview…").frame(width: 65, height: 28).contentShape(Rectangle())
                    }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(.brand)
                        .accessibilityLabel("Preview \(title ?? item.noun) widget sizes")
                        .help("Preview sizes for \(title ?? item.noun)")
                    Picker("Size of \(title ?? item.noun)", selection: Binding(get: { model.prefs.size(item) }, set: { size in
                        model.resizeWidget(item, to: size)
                    })) {
                        ForEach(model.prefs.sizes(item)) { size in Text(size.title).tag(size) }
                    }
                    .pickerStyle(.menu).controlSize(.small).labelsHidden().frame(width: 89)
                    .help("Wide and Large use two columns when space allows")
                }
                if let locate {
                    Button(action: locate) {
                        Text("Locate").frame(width: 62, height: 28).contentShape(Rectangle())
                    }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(.brand)
                        .accessibilityLabel("Locate \(title ?? item.noun) in the full list")
                        .help("Show this widget in the full list to rearrange it")
                } else {
                    IconButton("Move \(title ?? item.noun) earlier", "chevron.up") { model.moveWidget(item, by: -1, all: true) }.disabled(first)
                    IconButton("Move \(title ?? item.noun) later", "chevron.down") { model.moveWidget(item, by: 1, all: true) }.disabled(last)
                }
                Toggle("Show \(title ?? item.noun)", isOn: Binding(get: { active }, set: { model.prefs.show(item, visible: $0) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .opacity(preview == nil ? 1 : 0).disabled(preview != nil)
                    .accessibilityHidden(preview != nil)
            }
            if item.isPin {
                IconButton("Unpin from this layout", "pin.slash") { model.adjustPin(item, add: false) }
            } else if item.isCompanion {
                IconButton("Remove second widget", "minus.circle") { model.changeCompanion(item.module, add: false) }
            } else if let label = model.prefs.companionAction(item) {
                IconButton(label, "plus.square.on.square") { model.changeCompanion(item.module, add: true) }
            } else { Color.clear.frame(width: 28, height: 1) }
        }.padding(.horizontal, 10).frame(height: 49)
            .background(.paper, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(targeted || highlight ? Color.brand : .line))
            .help(title ?? item.noun)
            .accessibilityAddTraits(highlight ? .isSelected : [])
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
