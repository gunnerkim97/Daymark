import SwiftUI
import DaymarkCore

/// Only Apply changes the board. Even the column count belongs to this preview.
struct LayoutGallery: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @FocusState private var choosing: Bool
    @State private var choice: UUID?
    @State private var columns = 3
    private let applied: () -> Void

    init(columns: Int = 3, applied: @escaping () -> Void = {}) {
        _columns = State(initialValue: columns)
        self.applied = applied
    }

    private var starters: [DashboardLayout] { DashboardLayout.starters }
    private var saved: [DashboardLayout] { model.items(DashboardLayout.self) }

    var body: some View {
        let layouts = starters + saved
        let layout = layouts.first { $0.id == choice }
        let proposed = layout?.applying(to: model.prefs)
        let current = proposed == model.prefs
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                DaymarkSymbol(size: 26)
                Text("Dashboard layouts").font(.system(size: 18, weight: .semibold))
                Spacer()
                Text("Preview columns").font(.callout).foregroundStyle(.mutedInk)
                Picker("Preview columns", selection: $columns) {
                    ForEach(1...4, id: \.self) { value in Text("\(value)").tag(value) }
                }.frame(width: 124).labelsHidden().pickerStyle(.segmented)
                    .help("The actual dashboard fits your window.")
            }
            HStack(alignment: .top, spacing: 15) {
                choices(layouts)
                if let layout, let proposed {
                    LayoutSample(layout: layout, prefs: proposed, columns: columns)
                        .id(layout.id)
                } else {
                    EmptyPanel("Select a layout", symbol: "rectangle.3.group",
                               message: "Preview its widgets before changing your dashboard.")
                }
            }
            Divider()
            HStack(spacing: 12) {
                Text(footnote(proposed)).font(.callout).foregroundStyle(.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use layout", action: useSelection)
                    .keyboardShortcut(.defaultAction).disabled(current || proposed?.visibleBoard.isEmpty != false)
            }.frame(height: 34)
        }
        .padding(18).frame(width: 564, height: 500).background(.canvas).foregroundStyle(.ink).tint(.brand)
        .onAppear {
            choice = layouts.first { $0.applying(to: model.prefs) == model.prefs }?.id ?? layouts.first?.id
            choosing = true
        }
    }

    /// A default button can outlive the body pass that enabled it. Read the
    /// current ID from State when Return arrives, including after arrow keys.
    private func useSelection() {
        guard let id = choice, let layout = (starters + saved).first(where: { $0.id == id }) else { return }
        let next = layout.applying(to: model.prefs)
        guard next != model.prefs, !next.visibleBoard.isEmpty else { return }
        model.chooseDashboard(layout)
        applied()
        dismiss()
    }

    private func choices(_ layouts: [DashboardLayout]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    section("Starting points", starters)
                    if !saved.isEmpty {
                        Divider().padding(.vertical, 5)
                        section("Saved layouts", saved)
                    }
                }.padding(5)
            }
            .frame(width: 186)
            .background(.paper, in: RoundedRectangle(cornerRadius: 12))
            .focusable().focusEffectDisabled().focused($choosing)
            .onKeyPress(keys: [.upArrow, .downArrow]) { event in
                guard let index = layouts.firstIndex(where: { $0.id == choice }) else { return .ignored }
                let next = index + (event.key == .downArrow ? 1 : -1)
                if layouts.indices.contains(next) { choice = layouts[next].id }
                return .handled
            }
            .onChange(of: choice) { if let choice { proxy.scrollTo(choice) } }
        }
    }

    @ViewBuilder private func section(_ title: String, _ layouts: [DashboardLayout]) -> some View {
        HStack {
            Text(title).fontWeight(.semibold)
            Spacer(minLength: 0)
            Text("Cards")
        }.font(.system(size: 11)).foregroundStyle(.mutedInk).padding(7)
        ForEach(layouts) { layout in
            let count = layout.applying(to: model.prefs).visibleBoard.count
            let selected = choice == layout.id
            Button {
                choice = layout.id
                choosing = true
            } label: {
                HStack(spacing: 10) {
                    Text(layout.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text("\(count)").monospacedDigit().foregroundStyle(selected ? Color.brand : .mutedInk)
                        .fixedSize()
                }.font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .padding(.horizontal, 7).frame(height: 31)
                    .foregroundStyle(selected ? Color.brand : .ink)
                    .background(selected ? Color.brand.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(selected && choosing ? Color.brand : .clear))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).id(layout.id)
                .accessibilityLabel(layout.name)
                .accessibilityValue(count == 1 ? "1 visible widget" : "\(count) visible widgets")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(layout.name)
        }
    }

    private func footnote(_ prefs: Preferences?) -> String {
        guard let prefs else { return "Browse with the arrow keys." }
        if prefs.visibleBoard.isEmpty { return "No widgets can appear in this layout." }
        if prefs == model.prefs { return "This layout is already on your dashboard." }
        let pins = Set(model.prefs.board.filter(\.isPin)).subtracting(prefs.board).count
        if pins > 0 {
            return (pins == 1 ? "1 pin leaves" : "\(pins) pins leave") + " this board. Your records stay in place."
        }
        return "The grid fits your window. Modules that are off stay off."
    }
}

private struct LayoutSample: View {
    @EnvironmentObject private var model: Workspace
    let layout: DashboardLayout
    let prefs: Preferences
    let columns: Int
    @State private var highlighted: BoardItem?

    var body: some View {
        let items = prefs.visibleBoard
        let skipped = prefs.board.filter { prefs.shown($0) && !prefs.available($0) }.count
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text(layout.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    .truncationMode(.middle).help(layout.name)
                Spacer(minLength: 0)
                if skipped > 0 {
                    InfoTag("\(skipped) unavailable", symbol: "eye.slash", color: .mutedInk, dense: true)
                        .help("These widgets need modules that are currently off.")
                }
            }
            if let first = items.first {
                let selected = highlighted.flatMap { items.contains($0) ? $0 : nil } ?? first
                miniature(items, selected: selected)
                details(selected)
            } else {
                EmptyPanel("No visible widgets", symbol: "square.grid.2x2",
                           message: "Try another layout or turn on its modules in Settings.")
            }
        }
    }

    /// Get all positions from the dashboard's actual layout algorithm, including
    /// half-height rows and cards that expand into the last free column.
    private func miniature(_ items: [BoardItem], selected: BoardItem) -> some View {
        let width = Double(columns) * (270 + WidgetMosaic.gap) - WidgetMosaic.gap
        let grid = prefs.mosaic(width: width, items: items)
        let tiles = grid.bands.flatMap(\.tiles)
        let height = CGFloat(tiles.map { $0.row + $0.size.rows }.max() ?? 1) * 36 - 6
        return GeometryReader { area in
            let pitch = (area.size.width - 2) / CGFloat(grid.columns)
            ScrollView {
                ZStack(alignment: .topLeading) {
                    ForEach(tiles) { tile in
                        let item = items[tile.index]
                        let size = tile.size
                        Button { highlighted = item } label: {
                            mark(item, size: size)
                                .frame(width: CGFloat(tile.span) * pitch - 6,
                                       height: CGFloat(size.rows) * 36 - 6)
                                .background(item.color.opacity(item == selected ? 0.15 : 0.075),
                                            in: RoundedRectangle(cornerRadius: 9))
                                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(
                                    item == selected ? item.color : Color.line, lineWidth: item == selected ? 2 : 1))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(title(item))
                            .accessibilityValue(size.title).accessibilityAddTraits(item == selected ? .isSelected : [])
                            .help("Inspect " + title(item))
                            .offset(x: CGFloat(tile.column) * pitch, y: CGFloat(tile.row) * 36)
                    }
                }.frame(width: area.size.width - 8, height: height, alignment: .topLeading)
                    .padding(4)
            }
        }
    }

    @ViewBuilder private func mark(_ item: BoardItem, size: WidgetSize) -> some View {
        let image = Image(systemName: item.symbol(for: prefs.style(item)))
            .font(.system(size: 14, weight: .medium)).foregroundStyle(item.color)
        let name = Text(title(item)).font(.system(size: 11.5, weight: .medium))
        Group {
            if size == .glance {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 5) { image; name.fixedSize() }
                    image
                }
            } else {
                VStack(spacing: 5) {
                    image
                    name.lineLimit(2).multilineTextAlignment(.center)
                }
            }
        }.padding(.horizontal, 6)
    }

    private func title(_ item: BoardItem) -> String {
        if item.isPin { return item.title(in: model) ?? "Unavailable \(item.noun.lowercased())" }
        return prefs.style(item).cardTitle(for: item.module, size: prefs.size(item))
    }

    private func details(_ item: BoardItem) -> some View {
        let style = prefs.style(item)
        let size = prefs.size(item)
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Image(systemName: item.symbol(for: style)).foregroundStyle(item.color)
                Text(title(item)).font(.headline).lineLimit(1).truncationMode(.middle).help(title(item))
                Spacer(minLength: 2)
                InfoTag(size.title, color: item.color, dense: true)
            }
            Text(explanation(item, style: style, size: size))
                .font(.callout).foregroundStyle(.mutedInk).lineLimit(3)
        }.frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading).panel(padding: 12)
    }

    private func explanation(_ item: BoardItem, style: DashboardStyle, size: WidgetSize) -> String {
        if item.isPin {
            return item.title(in: model) == nil ? "The pinned record is unavailable." : "Pinned \(item.noun.lowercased()) from \(item.module.title)."
        }
        if size.rows == 4, let other = prefs.styles(item).first(where: { $0 != style }) {
            return "\(style.choice(for: item.module)) above \(other.choice(for: item.module))."
        }
        return style.explanation(for: item.module)
    }
}
