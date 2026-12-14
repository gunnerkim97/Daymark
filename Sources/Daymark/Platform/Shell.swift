import SwiftUI
import DaymarkCore

private struct NarrowPage: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var narrowPage: Bool {
        get { self[NarrowPage.self] }
        set { self[NarrowPage.self] = newValue }
    }
}

struct Shell: View {
    @EnvironmentObject var model: Workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let horizontal = model.prefs.layout == .horizontal || (model.prefs.layout == .automatic && size.width < 880)
            let sidebar = !horizontal && !model.sidebarCollapsed && size.width >= 735
            let left: CGFloat = sidebar ? (size.width < 1010 ? 181 : 208) : 0
            let width = size.width - left
            let margin: CGFloat = width >= 940 ? 30 : width < 660 ? 17 : 24
            let limit: CGFloat = switch model.page {
            case .settings: 960
            case .focus, .before: 1060
            case .review: 1380
            case .workspaceMap, .forecast, .memory: 1370
            case .habits, .goals: 1170
            case .workshop: 1280
            case .show, .people, .desks, .transforms: 1200
            case .canvas, .proofs, .tables, .listening: 1540
            case .questions, .claims, .rehearsal: 1080
            case .drafts, .packs: 1120
            case .writing: 1380
            case .diary, .watchlist, .dispatch, .updates, .days, .trials, .planB, .waits: 1200
            case .figures: 1110
            case .returnWindows: 990
            case .briefReview: 1160
            case .paperReturn: 1060
            case .briefing: 1160
            default: .infinity
            }
            let contentWidth = min(width - 2 * margin, limit)
            HStack(spacing: 0) {
                if sidebar {
                    Sidebar(compact: size.height < 742).frame(width: left - 1)
                    Rectangle().fill(.line).frame(width: 1)
                }
                VStack(spacing: 0) {
                    if horizontal { TopNavigation().frame(height: 52) }
                    else if !sidebar {
                        HStack(spacing: 8) {
                            if size.width >= 735 {
                                IconButton("Show sidebar", "sidebar.left") { model.sidebarCollapsed = false }
                            }
                            NavigationMenu()
                            Spacer()
                        }.padding(.leading, 84).frame(height: 40)
                    }
                    VStack(spacing: 0) {
                        PageTitle(width: contentWidth).padding(.top, sidebar ? 24 : 8).padding(.bottom, 21)
                        model.page.page
                            .id(model.page)
                            .environment(\.narrowPage, contentWidth < 700)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }.frame(maxWidth: limit)
                        .padding(.horizontal, margin).padding(.bottom, 14)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(.canvas)
            .overlay(alignment: .bottom) {
                if let notice = model.notice {
                    HStack(spacing: 14) {
                        Text(notice.message).lineLimit(3)
                        if notice.undo != nil {
                            Button("Undo") { model.undoNotice() }.buttonStyle(.plain).bold().underline()
                        }
                        Button { model.notice = nil } label: { Image(systemName: "xmark").font(.caption) }
                            .buttonStyle(.plain).accessibilityLabel("Dismiss")
                    }.font(.system(size: 13)).foregroundStyle(.paper).padding(.horizontal, 18).padding(.vertical, 12)
                        .background(.ink, in: Capsule()).shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                        .padding(20).transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 6)))
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: model.notice?.id)
        .foregroundStyle(.ink)
        .tint(.brand)
        .sheet(item: $model.modal) { modal in
            Group {
                switch modal {
                case .task(let item, let new, let name): TaskEditor(initial: item, isNew: new, projectName: name)
                case .recall(let query, let note, let task, let project):
                    RecallSheet(initial: query, noteID: note, taskID: task, projectID: project)
                case .divide(let task): TaskDivisionSheet(task)
                case .fit(let day, let projectID, let ending): TaskFitSheet(day: day, projectID: projectID, endingAt: ending)
                case .capture: QuickCapture()
                case .todayCapture(let text): QuickCapture(initial: text, fromToday: true)
                case .meeting(let draft): MeetingEditor(draft: draft)
                case .views: TaskViewManager()
                case .selection(let text): QuickCapture(initial: text)
                case .decision(let draft): DecisionEditor(draft)
                case .selectedNote(let note):
                    LibraryEditor(LibraryDraft(prefilled: note)) { id in model.go(.library, id: id) }
                case .search: CommandPalette()
                case .projectPlan(let run): ProjectPlanSheet(run: run)
                case .project(let project): ProjectEditor(initial: project, existing: model.projects.contains { $0.id == project.id })
                case .examples: ExampleSheet()
                case .shortcuts: ShortcutSheet()
                case .moduleBrowser: ModuleBrowser()
                case .paper(let date): PaperPlanSheet(day: date)
                case .guide: FieldGuide()
                case .board: WidgetEditor()
                case .copyReminders(let project): ReminderCopySheet(projectID: project)
                case .batch(let project, let text): BatchCaptureSheet(projectID: project, text: text)
                case .triage(let project): TriageSheet(projectID: project)
                case .mcpTools: MCPToolLoader()
                case .handoff(let taskID): HandoffSheet(taskID: taskID)
                case .team(let task): TeamDelegation(taskID: task)
                case .playbooks(let task): PlaybookLauncher(taskID: task)
                case .templates(let seed, let project): TriageTemplates(seed: seed, projectID: project)
                }
            }.environmentObject(model).tint(.brand)
        }
        .alert("Daymark needs your attention", isPresented: Binding(get: { model.errorText != nil }, set: { if !$0 { model.errorText = nil } })) {
            Button("OK") { model.errorText = nil }
        } message: { Text(model.errorText ?? "") }
        .ignoresSafeArea()
    }
}

/// All trailing sidebar symbols share one vertical axis 18 pt from the
/// edge of the row. The last digit sits on that axis as counts grow.
struct SidebarValue: View {
    let value: String
    init(_ value: String) { self.value = value }
    var body: some View {
        Text(verbatim: value)
            .font(.system(size: 12, weight: .medium).monospacedDigit())
            .foregroundStyle(.mutedInk).lineLimit(1).fixedSize()
            .frame(minWidth: 8, alignment: .trailing)
            .padding(.horizontal, 4).padding(.vertical, 2)
            .background(.paper.opacity(0.7), in: RoundedRectangle(cornerRadius: 5))
    }
}

extension Workspace {
    /// A task selection can also be a starter, an unpinned view or a node
    /// in a map. In those cases only the module has a row in the sidebar.
    var sidebarRecordID: UUID? {
        guard let id = selection, location.section != .taskMap else { return nil }
        if page == .tasks, let view = taskView(id: id) {
            return view.pinned && !view.isStarter ? id : nil
        }
        let destination: ModuleID = enabled(.tasks) ? .tasks : .projects
        guard page == destination, item(Project.self, id: id)?.archived == false else { return nil }
        return id
    }
}

struct Sidebar: View {
    @EnvironmentObject var model: Workspace
    var compact = false
    private var primary: [ModuleID] { ModuleRoute(model.prefs).primary }
    private var sections: [ModuleRoute.Section] { ModuleRoute(model.prefs).sections }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                if !sections.isEmpty { SidebarDisplayMenu() }
                IconButton("Hide sidebar", "sidebar.left") { model.sidebarCollapsed = true }
            }.frame(height: 40).padding(.trailing, 4)
            HStack(spacing: 10) {
                Button { model.modal = .moduleBrowser } label: {
                    HStack(spacing: 0) {
                        DaymarkSymbol(size: compact ? 24 : 28).frame(width: 19).padding(.trailing, 10)
                        Text("Daymark").font(.system(size: compact ? 16 : 18, weight: .semibold))
                            .tracking(-0.45).lineLimit(1).minimumScaleFactor(0.9)
                        Spacer(minLength: 4)
                        Image(systemName: "square.grid.3x3").font(.system(size: 13)).foregroundStyle(.mutedInk)
                            .frame(width: 16).padding(.trailing, 10)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help("Browse modules (⇧⌘U)").accessibilityLabel("Browse modules")
            }.padding(.leading, 10).padding(.top, compact ? 3 : 7).padding(.bottom, compact ? 7 : 23)
            // Home stays reachable even when a long workspace or saved
            // project list has scrolled to reveal the active destination.
            NavigationRow(module: .dashboard, compact: compact).padding(.bottom, compact ? 1 : 3)
            GeometryReader { viewport in scrollingRows(height: viewport.size.height) }
            NavigationRow(module: .settings, compact: compact).padding(.top, compact ? 6 : 8).padding(.bottom, compact ? 10 : 15)
        }
        .padding(.horizontal, 12)
        .background(.sidebar)
    }

    private func scrollingRows(height: CGFloat) -> some View {
        let rows = SidebarRows(viewport: height, compact: compact)
        return ScrollViewReader { proxy in
            let record = model.sidebarRecordID
            ScrollView(showsIndicators: false) {
                rows {
                    ForEach(primary.dropFirst()) { item in
                        NavigationRow(module: item, compact: compact).id(item)
                            .sidebarSelection(record == nil && model.page == item)
                    }
                    ForEach(sections) { section in
                        SidebarDisclosure(section: section, compact: compact)
                        let members = section.displayed(folded: model.prefs.folded.contains(section.group), active: model.page)
                        ForEach(members) { item in
                            NavigationRow(module: item, compact: compact).id(item)
                                .sidebarSelection(record == nil && model.page == item)
                        }
                    }
                    if model.enabled(.tasks) {
                        let pinned = model.taskViews.filter(\.pinned)
                        if !pinned.isEmpty {
                            heading("Saved views", "Manage views", "rectangle.stack") { model.modal = .views }
                            ForEach(pinned) { view in
                                SavedViewLink(rule: view, height: rows.rowHeight).id(view.id).sidebarSelection(record == view.id)
                            }
                        }
                    }
                    if model.enabled(.tasks) || model.enabled(.projects) {
                        heading("Active projects", "New project", "plus") {
                            model.modal = .project(Project(name: ""))
                        }
                        ForEach(model.projects.filter { !$0.archived }) { project in
                            ProjectLink(project: project, height: rows.rowHeight).id(project.id).sidebarSelection(record == project.id)
                        }
                        if model.projects.allSatisfy(\.archived) {
                            Button { model.modal = .project(Project(name: "")) } label: {
                                Label("Create project", systemImage: "folder.badge.plus").font(.system(size: 13)).foregroundStyle(.mutedInk)
                                    .padding(.horizontal, 11).frame(height: rows.rowHeight)
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .transformAnchorPreference(key: SidebarFrames.self, value: .bounds) { $0[.list] = $1 }
            }
            .overlayPreferenceValue(SidebarFrames.self) { bounds in
                GeometryReader { frame in
                    if let list = bounds[.list] {
                        let content = frame[list]
                        let visible = bounds[.active].map { CGRect(origin: .zero, size: frame.size).intersects(frame[$0]) }
                        let focus = SidebarFocus(visit: model.pageVisit, record: record, viewport: frame.size,
                                                 height: content.height, visible: visible == true)
                        VStack(spacing: 0) {
                            if content.minY < -1 { edge(at: .top) }
                            Spacer(minLength: 0)
                            if content.maxY > frame.size.height + 1 { edge(at: .bottom) }
                        }
                        .onChange(of: focus, initial: true) { previous, state in
                            guard state.shouldReveal(after: previous) else { return }
                            let page = state.visit.location.page
                            if page == .dashboard, let first = primary.dropFirst().first {
                                proxy.scrollTo(first, anchor: .top)
                            } else if let id = state.record {
                                proxy.scrollTo(id)
                            } else if page != .settings {
                                proxy.scrollTo(page)
                            }
                        }
                    }
                }.allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    private struct SidebarFocus: Equatable {
        let visit: PageVisit
        let record: UUID?
        let viewport: CGSize
        let height: CGFloat
        let visible: Bool

        func shouldReveal(after previous: Self) -> Bool {
            if self == previous || visit != previous.visit || record != previous.record { return true }
            // Keep the selection visible on resize or disclosure changes.
            // If the user scrolled away to browse, leave that scroll alone.
            return previous.visible && (viewport != previous.viewport || height != previous.height)
        }
    }

    private func edge(at side: UnitPoint) -> some View {
        // A fine edge separates fixed controls from a longer list even
        // when the viewport ends between two fully visible labels.
        LinearGradient(colors: [Color.sidebar, Color.sidebar.opacity(0)],
                       startPoint: side, endPoint: side == .top ? .bottom : .top)
            .frame(height: compact ? 3 : 6)
            .overlay(alignment: side == .top ? .top : .bottom) {
                Rectangle().fill(.line).frame(height: 1).padding(.horizontal, 10)
            }
    }

    private func heading(_ text: String, _ action: String, _ symbol: String,
                         perform: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.mutedInk)
            Spacer(minLength: 0)
            IconButton(action, symbol, action: perform)
        }.padding(.leading, 10).padding(.trailing, 4).frame(height: SidebarRows.height(compact: compact))
    }
}

private struct SidebarFrames: PreferenceKey {
    enum Part { case list, active }
    static var defaultValue: [Part: Anchor<CGRect>] { [:] }

    static func reduce(value: inout [Part: Anchor<CGRect>], nextValue: () -> [Part: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, next in next }
    }
}

private extension View {
    func sidebarSelection(_ selected: Bool) -> some View {
        anchorPreference(key: SidebarFrames.self, value: .bounds) { selected ? [.active: $0] : [:] }
    }
}

struct ProjectLink: View {
    @EnvironmentObject var model: Workspace
    let project: Project
    let height: CGFloat
    @State private var hovered = false
    var body: some View {
        let destination: ModuleID = model.enabled(.tasks) ? .tasks : .projects
        let selected = model.page == destination && model.location.section != .taskMap && model.selection == project.id
        Button { model.go(destination, id: project.id) } label: {
            HStack(spacing: 10) {
                Circle().fill(Color.project(project.tint)).frame(width: 8, height: 8).frame(width: 19)
                Text(project.name).lineLimit(1).truncationMode(.middle).help(project.name)
                    .frame(maxWidth: .infinity, alignment: .leading)
                let count = model.openTaskCount(in: project.id)
                if count > 0 { SidebarValue(String(count)) }
            }.frame(height: height).padding(.horizontal, 10)
                .background(selected ? Color.brand.opacity(0.1) : hovered ? Color.mutedInk.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }
            .accessibilityAddTraits(selected ? .isSelected : [])
            .contextMenu {
                if model.enabled(.projects) {
                    Button("Show timeline", systemImage: ModuleID.projects.symbol) { model.go(.projects, id: project.id) }
                }
                if model.enabled(.tasks) {
                    Button("Show tasks", systemImage: "checklist") { model.go(.tasks, id: project.id) }
                }
                Divider()
                CopyRecordLink(.project, project.id)
                OpenWorkspaceMap(.project, project.id)
                Button("Edit project", systemImage: "pencil") { model.modal = .project(project) }
            }
    }
}

private extension ModuleID {
    var navigationHelp: String {
        guard let index = Self.allCases.firstIndex(of: self), index < 9 else { return title }
        return "\(title) (⌘\(index + 1))"
    }
}

struct NavigationRow: View {
    @EnvironmentObject var model: Workspace
    let module: ModuleID
    var compact = false
    @State private var hovered = false
    var body: some View {
        let selected = model.page == module && model.sidebarRecordID == nil
        Button { model.go(module) } label: {
            HStack(spacing: 10) {
                Image(systemName: module.symbol).symbolVariant(selected ? .fill : .none)
                    .font(.system(size: 15, weight: .medium)).frame(width: 19)
                    .foregroundStyle(selected ? Color.brand : .mutedInk)
                Text(module.title).font(.system(size: 14, weight: selected ? .semibold : .regular))
                    .lineLimit(1).minimumScaleFactor(0.90)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if module == .tasks {
                    let count = model.openTaskCount()
                    if count > 0 { SidebarValue(String(count)) }
                }
            }.padding(.horizontal, 10).frame(height: SidebarRows.height(compact: compact))
                .foregroundStyle(selected ? Color.brand : .ink)
                .background(selected ? Color.brand.opacity(0.115) : hovered ? Color.mutedInk.opacity(0.075) : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }
            .help(module.navigationHelp).accessibilityAddTraits(selected ? .isSelected : [])
            .contextMenu { FavoriteMenu(module: module) }
    }
}

struct TopNavigation: View {
    @EnvironmentObject var model: Workspace
    @State private var hovered: ModuleID?
    private enum Form {
        case inline, stacked, icons
        func width(_ title: String) -> CGFloat {
            if self == .icons { return 27 }
            let font = NSFont.systemFont(ofSize: self == .inline ? 12 : 11.5, weight: .semibold)
            let measured = (title as NSString).size(withAttributes: [.font: font]).width
            return ceil(measured) + (self == .inline ? 39 : 10)
        }
    }

    var body: some View {
        let route = ModuleRoute(model.prefs)
        GeometryReader { frame in
            let groups = [route.primary, route.secondary, [.settings]].filter { !$0.isEmpty }
            let items = groups.flatMap { $0 }
            let gaps = CGFloat(groups.count - 1)
            let free = frame.size.width - 136 - 11 * gaps - CGFloat(items.count + groups.count - 1) * 2
            let layout = [Form.inline, .stacked].first { style in
                items.reduce(CGFloat.zero) { $0 + style.width($1.title) } <= free
            } ?? .icons
            let overflow = CGFloat(items.count) * Form.icons.width("") > free
            HStack(spacing: 2) {
                Button { model.modal = .moduleBrowser } label: { DaymarkSymbol(size: 25) }
                    .buttonStyle(.plain).padding(.trailing, 9)
                    .accessibilityLabel("Browse modules").help("Browse modules (⇧⌘U)")
                if overflow {
                    ForEach(route.compactTabs(frame.size.width, active: model.page)) { module in
                        tab(module, layout: .icons)
                    }
                    separator
                    IconButton("All modules (⇧⌘U)", "ellipsis.circle") { model.modal = .moduleBrowser }
                    tab(.settings, layout: .icons).frame(width: 31)
                } else {
                    ForEach(items) { module in
                        if module == .settings && free > CGFloat(items.count) * 132 { Spacer(minLength: 0) }
                        if module != items.first && (module == route.secondary.first || module == .settings) {
                            separator
                        }
                        tab(module, layout: layout)
                    }
                }
            }.padding(.leading, 88).padding(.trailing, 14).frame(height: 52)
        }
        .frame(height: 52)
        .overlay(alignment: .bottom) { Rectangle().fill(.line).frame(height: 0.7) }
    }

    private var separator: some View {
        Rectangle().fill(.line).frame(width: 1, height: 22).padding(.horizontal, 5)
    }

    private func tab(_ module: ModuleID, layout: Form) -> some View {
        let selected = model.page == module
        let icon = Image(systemName: module.symbol)
            .symbolVariant(selected ? .fill : .none)
            .font(.system(size: 14, weight: .medium)).frame(width: 19, height: 17)
        let title = Text(module.title).font(.system(size: layout == .stacked ? 11.5 : 12,
                                                      weight: selected ? .semibold : .regular)).fixedSize()
        return Button { model.go(module) } label: {
            Group {
                switch layout {
                case .inline:
                    HStack(spacing: 5) { icon; title }
                case .stacked:
                    VStack(spacing: 2) { icon; title }
                case .icons:
                    icon
                }
            }
            .frame(minWidth: layout.width(module.title), maxWidth: max(132, layout.width(module.title)))
            .frame(height: layout == .stacked ? 42 : 34)
            .background(selected ? Color.brand.opacity(0.11) : hovered == module ? Color.mutedInk.opacity(0.07) : .clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(selected ? Color.brand : .mutedInk)
        .help(module.navigationHelp).accessibilityLabel(module.title).accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu { FavoriteMenu(module: module) }
        .onHover { inside in
            if inside { hovered = module } else if hovered == module { hovered = nil }
        }
    }
}

struct NavigationMenu: View {
    @EnvironmentObject var model: Workspace
    var body: some View {
        Menu {
            Button("Browse modules…", systemImage: "square.grid.3x3") { model.modal = .moduleBrowser }
            Section("Plan") { pages(false) }
            Section("Workspace") { pages(true) }
            Divider()
            Button("Settings", systemImage: ModuleID.settings.symbol) { model.go(.settings) }
        } label: { Label("Go to", systemImage: "square.grid.2x2") }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Navigate")
    }

    private func pages(_ workspace: Bool) -> some View {
        ForEach(ModuleID.allCases.filter { model.enabled($0) && $0 != .settings && $0.workspaceSection == workspace }) { m in
            let key = ModuleID.allCases.firstIndex(of: m) ?? 9
            Button(m.title + (key < 9 ? "    ⌘" + String(key + 1) : ""), systemImage: m.symbol) { model.go(m) }
        }
    }
}

struct PageTitle: View {
    @EnvironmentObject var model: Workspace
    let width: CGFloat
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.location.section == .taskMap ? "Dependency map" : model.location.section == .decisionLog ? "Decisions" : model.page == .workspaceMap ? "Workspace map" : model.page.title).font(.system(size: width > 620 ? 28 : 24, weight: .bold))
                    .tracking(-0.75).lineLimit(1)
                if model.page == .dashboard && model.prefs.showDate {
                    Text(model.now.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
                        .foregroundStyle(.mutedInk).font(.system(size: 14))
                }
            }
            Spacer(minLength: 2)
            if model.canSuggestTasks && !model.editingDashboard && [.dashboard,.tasks,.planner].contains(model.page) {
                if width > 825 {
                    Button { model.showFit() } label: {
                        Label("What fits?", systemImage: "clock.badge.checkmark")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(.tide)
                            .padding(.horizontal, 11).frame(height: 34)
                            .background(.tide.opacity(0.085), in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain).fixedSize().help("Find work for a free opening (⇧⌘F)")
                } else if width > 530 {
                    IconButton("What fits? (⇧⌘F)", "clock.badge.checkmark") { model.showFit() }
                }
            }
            if model.page == .dashboard {
                if !model.editingDashboard, model.enabled(.tasks) { HandoffBadge(width: width) }
                DashboardLayoutsMenu(width: width)
                if model.editingDashboard {
                    Button("Done") { model.editingDashboard = false }.buttonStyle(.borderedProminent)
                } else {
                    IconButton("Edit widgets", "slider.horizontal.3") { model.editingDashboard = true }
                }
            }
            Button { model.modal = .search } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                    if width > 670 {
                        Text("Search")
                        Spacer(minLength: 20)
                        Text("⌘K").font(.system(size: 11, weight: .medium))
                    }
                }.foregroundStyle(.mutedInk).padding(.horizontal, 10)
                    .frame(width: width > 670 ? 172 : 36, height: 34)
                    .background(.paper, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.line))
            }.buttonStyle(.plain).accessibilityLabel("Search Daymark").help("Search and commands (⌘K)")
            if model.enabled(.tasks) {
                Button { model.modal = .capture } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus").fontWeight(.medium)
                        if width > 510 { Text("New task").fontWeight(.medium) }
                    }.foregroundStyle(.white).padding(.horizontal, 12).frame(height: 34)
                        .background(Color(red: 0.215, green: 0.363, blue: 0.86), in: RoundedRectangle(cornerRadius: 10))
                }.buttonStyle(.plain).accessibilityLabel("New task").help("Quick capture (⌘N)")
            }
        }
    }
}
