import SwiftUI

/// Navigation disclosure is independent of module switches, keyboard
/// numbering, the dashboard grid and any saved desktop arrangements.
enum SidebarGroup: String, Identifiable, CaseIterable, Codable, Sendable {
    case knowledge, teamwork, automation, studio
    var id: String { rawValue }
    var title: String {
        switch self {
        case .knowledge: return "Reading & notes"
        case .teamwork: return "Projects & people"
        case .automation: return "Agent work"
        case .studio: return "Studio"
        }
    }
    var summary: String {
        switch self {
        case .knowledge: return "Sources, research and practice"
        case .teamwork: return "Projects, people and connected work"
        case .automation: return "Agents, routines and requests"
        case .studio: return "Creative tools, data and live events"
        }
    }
    var symbol: String {
        switch self {
        case .knowledge: return "books.vertical"
        case .teamwork: return "folder"
        case .automation: return "bubble.left.and.bubble.right"
        case .studio: return "square.grid.2x2"
        }
    }
    static let initial: Set<Self> = [.teamwork, .automation, .studio]
}

extension ModuleID {
    var sidebarGroup: SidebarGroup? {
        guard workspaceSection else { return nil }
        switch self {
        case .library, .research, .rehearsal, .writing, .diary, .memory, .watchlist: return .knowledge
        case .projects, .people, .canvas, .workspaceMap, .desks, .dispatch, .updates, .before, .days, .planB, .returnWindows: return .teamwork
        case .agents, .routines, .proposals, .questions, .claims, .drafts, .packs, .trials, .waits: return .automation
        default: return .studio
        }
    }
}

extension Preferences {
    var folded: Set<SidebarGroup> {
        get {
            if let saved = foldedSidebarGroups { return saved }
            let groups = Set(ModuleID.features.filter { !disabled.contains($0) }.compactMap(\.sidebarGroup))
            return groups.count > 2 ? SidebarGroup.initial : []
        }
        set { foldedSidebarGroups = newValue }
    }
    mutating func toggleSidebarGroup(_ group: SidebarGroup, alone: Bool) {
        var next = folded
        if alone { next = Set(SidebarGroup.allCases).subtracting([group]) }
        else if next.contains(group) { next.remove(group) }
        else { next.insert(group) }
        folded = next
    }
}

extension ModuleRoute {
    struct Section: Identifiable {
        let group: SidebarGroup
        let items: [ModuleID]
        var id: SidebarGroup { group }
        func displayed(folded: Bool, active: ModuleID) -> [ModuleID] {
            if !folded { return items }
            return items.contains(active) ? [active] : []
        }
    }
    var sections: [Section] {
        SidebarGroup.allCases.compactMap { group in
            let items = secondary.filter { $0.sidebarGroup == group }
            return items.isEmpty ? nil : Section(group: group, items: items)
        }
    }
}

struct SidebarDisclosure: View {
    @EnvironmentObject private var model: Workspace
    let section: ModuleRoute.Section
    let compact: Bool
    @State private var hovered = false

    private var group: SidebarGroup { section.group }
    private var folded: Bool { model.prefs.folded.contains(group) }
    private var contents: String { section.items.map(\.title).joined(separator: ", ") }

    var body: some View {
        Button {
            let solo = NSEvent.modifierFlags.contains(.option)
            model.prefs.toggleSidebarGroup(group, alone: solo)
        } label: {
            HStack(spacing: 5) {
                Text(group.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: folded ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9, weight: .bold)).frame(width: 16, height: 12)
            }
            .foregroundStyle(hovered ? Color.ink : .mutedInk)
            .padding(.horizontal, 10)
            .frame(height: SidebarRows.height(compact: compact))
            .background(hovered ? Color.mutedInk.opacity(0.075) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }
            .accessibilityLabel(group.title).accessibilityValue(folded ? "Collapsed" : "Expanded")
            .accessibilityHint(contents)
            .help(contents + "\nOption-click to expand just this group")
            .contextMenu {
                Button("Expand only this group") { model.prefs.toggleSidebarGroup(group, alone: true) }
                Button("Expand all groups") { model.prefs.folded = [] }
                Button("Collapse all groups") { model.prefs.folded = Set(SidebarGroup.allCases) }
            }
    }
}

struct SidebarDisplayMenu: View {
    @EnvironmentObject private var model: Workspace
    var body: some View {
        Menu {
            Section("Show in sidebar") {
                ForEach(ModuleRoute(model.prefs).sections) { section in
                    Toggle(isOn: Binding(get: { !model.prefs.folded.contains(section.group) },
                                         set: { shown in
                        if shown { model.prefs.folded.remove(section.group) }
                        else { model.prefs.folded.insert(section.group) }
                    })) { Label(section.group.title, systemImage: section.group.symbol) }
                }
            }
            Divider()
            Button("Expand all groups") { model.prefs.folded = [] }
            Button("Collapse all groups") { model.prefs.folded = Set(SidebarGroup.allCases) }
            Button("Reset sidebar groups") { model.prefs.foldedSidebarGroups = nil }
            Divider()
            Button("Choose favorites…", systemImage: "star") { model.modal = .moduleBrowser }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 14, weight: .medium))
                .foregroundStyle(.mutedInk).frame(width: 28, height: 28)
        }.menuStyle(.borderlessButton).fixedSize().menuIndicator(.hidden)
            .help("Sidebar groups and favorites").accessibilityLabel("Sidebar groups and favorites")
    }
}

/// Keep the pinned rows still. Within the scrolling area distribute the
/// leftover points between complete rows instead of showing part of a label
/// when ScrollViewReader brings a lower destination into view. A wheel or
/// trackpad can still scroll to any offset.
struct SidebarRows: Layout {
    let viewport: CGFloat
    let compact: Bool

    static func height(compact: Bool) -> CGFloat { compact ? 27 : 35 }
    var rowHeight: CGFloat { Self.height(compact: compact) }
    private var gap: CGFloat { compact ? 1 : 3 }
    private var step: CGFloat { rowHeight + gap }

    func top(_ index: Int, count: Int) -> CGFloat {
        // Keep the usual spacing for short lists. With many rows, use
        // the nearest whole count while retaining a one-point minimum gap.
        // At a 666-pt viewport that keeps all 18 rows through Projects.
        guard CGFloat(count) * step - gap > viewport else { return CGFloat(index) * step }
        let preferred = ((viewport + gap) / step).rounded()
        let capacity = ((viewport + 1) / (rowHeight + 1)).rounded(.down)
        let visible = min(preferred, capacity)
        guard visible >= 2 else { return CGFloat(index) * step }
        return (CGFloat(index) * (viewport - rowHeight) / (visible - 1)).rounded()
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let available = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let width = available ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let height = subviews.isEmpty ? 0 : top(subviews.count - 1, count: subviews.count) + rowHeight
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let offer = ProposedViewSize(width: bounds.width, height: rowHeight)
        for (index, child) in subviews.enumerated() {
            child.place(at: CGPoint(x: bounds.minX, y: bounds.minY + top(index, count: subviews.count)),
                        anchor: .topLeading, proposal: offer)
        }
    }
}
