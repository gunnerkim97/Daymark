import SwiftUI

/// Navigation pins affect only destinations. Widget visibility, pinned
/// records and saved dashboard layouts remain independent choices.
extension Preferences {
    var favorites: [ModuleID] {
        var used = Set<ModuleID>()
        return (favoriteModules ?? []).filter { $0.optional && !disabled.contains($0) && used.insert($0).inserted }
    }

    mutating func bookmark(_ module: ModuleID) {
        guard module.optional && !disabled.contains(module) else { return }
        var modules = favoriteModules ?? []
        if modules.contains(module) { modules.removeAll { $0 == module } }
        else { modules.append(module) }
        favoriteModules = modules
    }

    mutating func moveFavorite(_ module: ModuleID, by delta: Int) {
        let visible = favorites
        guard let index = visible.firstIndex(of: module), visible.indices.contains(index + delta),
              var values = favoriteModules, let first = values.firstIndex(of: module),
              let second = values.firstIndex(of: visible[index + delta]) else { return }
        values.swapAt(first, second)
        favoriteModules = values
    }
}

struct ModuleRoute {
    let favorites: [ModuleID]
    let primary: [ModuleID]
    let secondary: [ModuleID]
    var all: [ModuleID] { primary + secondary }
    init(_ prefs: Preferences) {
        let pins = prefs.favorites
        favorites = pins
        let remaining = ModuleID.features.filter { !pins.contains($0) && !prefs.disabled.contains($0) }
        primary = [.dashboard] + pins + remaining.filter { !$0.workspaceSection }
        secondary = remaining.filter(\.workspaceSection)
    }

    /// Reserve room for the system window controls, module browser and
    /// Settings. Keep the active destination in view at every width.
    func compactTabs(_ width: CGFloat, active: ModuleID) -> [ModuleID] {
        let limit = max(2, Int((width - 196) / 34))
        var visible = Array(all.prefix(limit))
        if active.optional && all.contains(active) && !visible.contains(active) {
            visible[visible.count - 1] = active
        }
        return visible
    }
}

struct ModuleBrowser: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selection = 0
    @State private var filter = Category.all
    @State private var group: SidebarGroup?
    @FocusState private var searching: Bool
    private enum Category: String, CaseIterable { case all = "All", plan = "Plan", work = "Workspace", pins = "Favorites" }

    private var modules: [ModuleID] {
        let route = ModuleRoute(model.prefs)
        let available = ModuleID.features.filter(model.enabled)
        let ordered = available.filter { !$0.workspaceSection } + available.filter(\.workspaceSection)
        let input: [ModuleID]
        switch filter {
        case .all: input = ordered
        case .work:
            if let group { input = ordered.filter { $0.sidebarGroup == group } }
            else { input = ordered.filter(\.workspaceSection) }
        case .plan: input = ordered.filter { !$0.workspaceSection }
        case .pins: input = route.favorites
        }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if term.isEmpty { return input }
        return input.filter { $0.title.localizedStandardContains(term) }
            + input.filter { !$0.title.localizedStandardContains(term) && $0.explanation.localizedStandardContains(term) }
    }

    var body: some View {
        let items = modules
        let pins = model.prefs.favorites
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                DaymarkSymbol(size: 26)
                Text("Modules").font(.system(size: 18, weight: .semibold))
                Spacer()
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").font(.callout).foregroundStyle(.mutedInk)
                    TextField("Find a module", text: $query).textFieldStyle(.plain).focused($searching)
                        .onSubmit { openSelected() }
                        .onKeyPress(.upArrow) { move(-2); return .handled }
                        .onKeyPress(.downArrow) { move(2); return .handled }
                        .onKeyPress(.leftArrow) { guard query.isEmpty else { return .ignored }; move(-1); return .handled }
                        .onKeyPress(.rightArrow) { guard query.isEmpty else { return .ignored }; move(1); return .handled }
                }.padding(.horizontal, 10).frame(width: 198, height: 30)
                    .background(.paper, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(.line))
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Picker("Show", selection: $filter) {
                    ForEach(Category.allCases, id: \.self) { choice in Text(choice.rawValue).tag(choice) }
                }.pickerStyle(.segmented).fixedSize().labelsHidden()
                    .onChange(of: filter) { _, category in
                        if category != .work { group = nil }
                    }
                if filter == .work {
                    Picker("Group", selection: $group) {
                        Text("All groups").tag(nil as SidebarGroup?)
                        ForEach(SidebarGroup.allCases) { value in
                            if ModuleID.features.contains(where: { model.enabled($0) && $0.sidebarGroup == value }) {
                                Text(value.title).tag(Optional(value))
                            }
                        }
                    }.labelsHidden().frame(maxWidth: 175, alignment: .leading)
                } else {
                    Spacer()
                    Text(items.count == 1 ? "1 module" : "\(items.count) modules").fixedSize().font(.callout).foregroundStyle(.mutedInk)
                }
            }
            if items.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: filter == .pins ? "star" : "square.grid.3x3")
                        .font(.title).foregroundStyle(.mutedInk)
                    Text(filter == .pins && query.isEmpty ? "Choose a star to add a favorite" : "No matching modules")
                        .font(.headline)
                    Button("Show all") { filter = .all; query = "" }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                            ForEach(Array(items.enumerated()), id: \.element) { offset, module in
                                ModuleTile(module: module, marked: pins.contains(module),
                                           current: searching && offset == selection,
                                           reordering: filter == .pins && query.isEmpty,
                                           open: { model.go(module) })
                                    .id(module)
                            }
                        }.padding(2)
                    }
                    .onChange(of: selection) { if items.indices.contains(selection) { proxy.scrollTo(items[selection]) } }
                    .onChange(of: items) { old, new in
                        if filter == .pins && Set(old) == Set(new) { return }
                        if let first = items.first { proxy.scrollTo(first, anchor: .top) }
                    }
                }
            }
            Divider()
            HStack(spacing: 8) {
                Image(systemName: "star.fill").foregroundStyle(.amber)
                Text(filter == .pins ? "Use the arrows to set the order." : "Favorites appear first in navigation.")
                    .font(.callout).foregroundStyle(.mutedInk)
                Spacer()
                Button("Manage modules", systemImage: "gearshape") { model.go(.settings, section: .modules) }
            }
        }.padding(18).frame(width: 560, height: 505)
            .foregroundStyle(.ink).background(.canvas).tint(.brand)
            .onChange(of: items) { old, new in
                if filter == .pins && Set(old) == Set(new) { return }
                selection = 0
            }
            .onAppear { searching = true }
    }

    private func openSelected() {
        let values = modules
        if values.indices.contains(selection) { model.go(values[selection]) }
    }
    private func move(_ step: Int) {
        guard !modules.isEmpty else { return }
        selection = min(modules.count - 1, max(0, selection + step))
    }
}

private struct ModuleTile: View {
    @EnvironmentObject private var model: Workspace
    let module: ModuleID
    let marked: Bool
    let current: Bool
    let reordering: Bool
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        let favorites = model.prefs.favorites
        return ZStack(alignment: .topTrailing) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 8) {
                        Image(systemName: module.symbol).foregroundStyle(module.color).frame(width: 18)
                        Text(module.title).font(.headline).lineLimit(1)
                        Spacer()
                    }.padding(.trailing, reordering ? 82 : 25).frame(height: 22)
                    HStack(alignment: .top, spacing: 10) {
                        ModulePreview(module: module).frame(width: 64, height: 52)
                        Text(module.explanation).font(.system(size: 11.5)).foregroundStyle(.mutedInk)
                            .lineLimit(4).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }.frame(height: 56, alignment: .top)
                }.padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.paper, in: RoundedRectangle(cornerRadius: 13))
                    .overlay(RoundedRectangle(cornerRadius: 13)
                        .stroke(current || hover ? module.color.opacity(0.8) : Color.line.opacity(0.7), lineWidth: current ? 1.5 : 0.7))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help(module.explanation).onHover { hover = $0 }
            HStack(spacing: 2) {
                if reordering {
                    IconButton("Move \(module.title) earlier", "chevron.left") { model.prefs.moveFavorite(module, by: -1) }
                        .disabled(favorites.first == module)
                    IconButton("Move \(module.title) later", "chevron.right") { model.prefs.moveFavorite(module, by: 1) }
                        .disabled(favorites.last == module)
                }
                Button { model.prefs.bookmark(module) } label: {
                    Image(systemName: marked ? "star.fill" : "star").foregroundStyle(marked ? Color.amber : Color.mutedInk)
                        .frame(width: 27, height: 27).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(marked ? "Remove \(module.title) from favorites" : "Favorite \(module.title)")
                    .help(marked ? "Remove from favorites" : "Add to favorites")
            }.padding(.top, 6).padding(.trailing, 8)
        }
    }
}

struct FavoriteMenu: View {
    @EnvironmentObject private var model: Workspace
    let module: ModuleID
    var body: some View {
        if module.optional {
            let pinned = model.prefs.favorites.contains(module)
            Button(pinned ? "Remove from favorites" : "Add to favorites", systemImage: pinned ? "star.slash" : "star") {
                model.prefs.bookmark(module)
            }
        }
        Button("Browse modules…", systemImage: "square.grid.3x3") { model.modal = .moduleBrowser }
    }
}
