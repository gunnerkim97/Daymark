import SwiftUI
import DaymarkCore

enum TaskScope: String, CaseIterable, Identifiable {
    case all = "Open", inbox = "Inbox", today = "Today", upcoming = "Upcoming", overdue = "Overdue", done = "Done"
    var id: String { rawValue }
    func matches(_ item: WorkItem, date: Date) -> Bool {
        let today = Calendar.current.startOfDay(for: date)
        switch self {
        case .all: return !item.isDone
        case .inbox: return !item.isDone && item.day == nil
        case .today: return item.belongs(to: today) || (!item.isDone && item.deadline.map { Calendar.current.isDate($0, inSameDayAs: today) } == true)
        case .upcoming: return !item.isDone && (item.day ?? .distantPast) > today && !item.belongs(to: today)
        case .overdue: return item.isOverdue(asOf: today)
        case .done: return item.isDone
        }
    }
}

struct TasksPage: View {
    @EnvironmentObject var model: Workspace
    @State private var scope = TaskScope.all
    @State private var search = ""
    @State private var tag: String?
    @State private var sort = "Plan"
    @State private var selected: Set<UUID> = []
    @State private var selecting = false
    @State private var board = false
    @State private var quickText = ""
    private var activeView: TaskViewRule? { model.taskView(id: model.selection) }
    private var project: Project? { model.selection.flatMap { model.item(Project.self, id: $0) } }

    private var seed: TaskViewRule {
        var rule = activeView?.copy(named: "") ?? TaskViewRule()
        if activeView == nil {
            rule.projectID = project?.id
            if board { rule.state = .all }
            else {
                switch scope {
                case .all: break
                case .inbox: rule.planned = .unset
                case .today: rule.todayList = true; rule.state = .all
                case .upcoming: rule.planned = .future
                case .overdue: rule.overdue = true
                case .done: rule.state = .done
                }
            }
        }
        if !search.isEmpty { rule.text = search }
        if let tag {
            if rule.tagMode == .all {
                if !rule.tags.contains(tag) { rule.tags.append(tag) }
            } else {
                rule.tags = [tag]
                rule.tagMode = .any
            }
        }
        return rule
    }

    private var source: [WorkItem] {
        let id = project?.id
        let base = activeView?.filter(model.tasks, projects: model.projects, now: model.now) ?? model.tasks
        if id == nil && tag == nil && search.isEmpty { return base }
        return base.filter { task in
            (id == nil || task.projectID == id)
                && (tag.map { task.tags.contains($0) } ?? true)
                && (search.isEmpty || ([task.title, task.notes] + task.tags + task.steps.map(\.title)).joined(separator: " ").localizedCaseInsensitiveContains(search))
        }
    }

    private var filtered: [WorkItem] {
        let rule = activeView
        let items = rule != nil ? source : source.filter { scope.matches($0, date: model.now) }
        return items.sorted { a,b in
            if rule?.state == .done || (rule == nil && scope == .done) {
                return (a.completedAt ?? .distantPast) > (b.completedAt ?? .distantPast)
            }
            if sort == "Priority", a.priority != b.priority { return a.priority > b.priority }
            if sort == "Deadline", a.deadline != b.deadline { return a.deadline ?? .distantFuture < b.deadline ?? .distantFuture }
            if sort == "Newest" { return a.createdAt > b.createdAt }
            return WorkItem.plannedOrder(a,b)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            ModuleToolbar {
                Menu {
                    Button("All projects") { model.go(.tasks) }
                    ForEach(model.projects) { project in Button(project.name + (project.archived ? " (archived)" : "")) { model.go(.tasks, id: project.id) } }
                    Divider()
                    if let project, !project.archived, model.enabled(.projects) {
                        Button("Show timeline", systemImage: ModuleID.projects.symbol) { model.go(.projects, id: project.id) }
                    }
                    Button("Dependency map", systemImage: "point.3.connected.trianglepath.dotted") {
                        model.openTaskMap(project: project?.id)
                    }
                    Button("Add a list of tasks…", systemImage: "text.badge.plus") { model.modal = .batch(model.activeProjectID, "") }
                    Button("New project…") { model.modal = .project(Project(name: "")) }
                } label: { Label(project?.name ?? "All projects", systemImage: "folder").lineLimit(1) }.frame(minWidth: 132, maxWidth: 184, alignment: .leading)
                if let project {
                    IconButton("Edit project", "pencil") { model.modal = .project(project) }
                }
                Spacer(minLength: 0)
                TaskViewPicker(selected: activeView, seed: seed)
                IconButton("Triage inbox and overdue tasks (⇧⌘I)", "tray.and.arrow.down") {
                    model.modal = .triage(project?.id)
                }
                IconButton("Task templates (⇧⌘T)", "square.on.square") {
                    model.modal = .templates([], project?.id)
                }
                if !board {
                    TextField("Filter tasks", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 206)
                }
                Menu {
                    Picker("Order", selection: $sort) { ForEach(["Plan","Priority","Deadline","Newest"], id: \.self) { Text($0) } }
                    Divider()
                    Button("All tags") { tag = nil }
                    ForEach(Set(model.tasks.flatMap(\.tags)).sorted(), id: \.self) { value in
                        Button("#" + value) { tag = value }
                    }
                } label: { Image(systemName: "line.3.horizontal.decrease.circle") }.menuStyle(.borderlessButton).fixedSize().help("Sort and filter by tag")
                IconButton(board ? "List" : "Board", board ? "list.bullet" : "rectangle.split.3x1") {
                    board.toggle(); selecting = false; selected = []; search = ""
                }
            }
            if let activeView { TaskViewSummary(rule: activeView) }
            if let tag {
                Button("#\(tag)", systemImage: "xmark.circle.fill") { self.tag = nil }.buttonStyle(.plain).foregroundStyle(.brand)
            }
            if let project, !project.details.isEmpty { Text(project.details).foregroundStyle(.mutedInk).lineLimit(2) }
            if model.selection != nil && project == nil && activeView == nil {
                EmptyPanel("View unavailable", symbol: "rectangle.stack", message: "This project or saved view was removed.")
                Button("Show open tasks") { model.go(.tasks) }
                Spacer()
            } else if board {
                TaskBoard(items: source)
            } else {
                HStack(spacing: 10) {
                    if activeView == nil {
                        Picker("Tasks", selection: $scope) {
                            ForEach(TaskScope.allCases) { scope in Text(scope.rawValue).tag(scope) }
                        }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 570, alignment: .leading)
                    } else {
                        Text("Matching tasks").font(.system(size: 13, weight: .medium)).foregroundStyle(.mutedInk)
                    }
                    Spacer(minLength: 2)
                    Button(selecting ? "Cancel" : "Select") { selected = []; selecting.toggle() }.buttonStyle(.plain).foregroundStyle(.brand)
                }
                let list = filtered
                if selecting {
                    TaskSelectionBar(visible: list, selected: $selected) {
                        selecting = false
                        selected.removeAll()
                    }
                }
                PageScroll {
                    LazyVStack(spacing: 0) {
                        if !selecting && activeView == nil {
                            HStack(spacing: 10) {
                                Image(systemName: "plus").fontWeight(.medium).foregroundStyle(.brand).frame(width: 22)
                                TextField("Add a task", text: $quickText).textFieldStyle(.plain).font(.system(size: 14)).onSubmit(add)
                                if !quickText.isEmpty { Button("Add", action: add) }
                            }.padding(.horizontal, 16).frame(height: 48)
                            Divider()
                        }
                        if list.isEmpty {
                            EmptyPanel(search.isEmpty ? "Nothing here yet" : "No matches", symbol: "checkmark.circle",
                                       message: activeView != nil ? "Try adjusting the view or clear the filter." :
                                                   search.isEmpty ? "Press ⌘N to capture a task." : "Try another title, step or tag.")
                                .frame(height: 205)
                        } else {
                            ForEach(list) { task in
                                HStack(spacing: 8) {
                                    if selecting {
                                        Toggle("Select \(task.title)", isOn: Binding(get: { selected.contains(task.id) }, set: {
                                            if $0 { selected.insert(task.id) } else { selected.remove(task.id) }
                                        })).labelsHidden()
                                    }
                                    TaskLine(task: task)
                                }.padding(.horizontal, 15)
                                if task.id != list.last?.id { Divider().padding(.leading, 50) }
                            }
                        }
                    }.padding(.vertical, 3).panel(padding: 0)
                }
                HStack {
                    Text("\(list.count) \(list.count == 1 ? "task" : "tasks")")
                    Spacer()
                    Text(Display.minutes(list.filter { !$0.isDone }.reduce(0) { $0 + $1.duration }) + " remaining").monospacedDigit()
                }.font(.system(size: 12)).foregroundStyle(.mutedInk).padding(.horizontal, 4)
            }
        }.onChange(of: model.location, initial: true) { _, location in
            scope = location.section == .inbox ? .inbox : location.date == nil ? .all : .today
            search = ""; tag = nil; selecting = false; selected = []; board = false
        }.onChange(of: scope) { selected.removeAll() }
            .onChange(of: search) { selected.removeAll() }
            .onChange(of: tag) { selected.removeAll() }
            .onChange(of: model.revision) { if selecting { selected.formIntersection(filtered.map(\.id)) } }
    }
    func add() {
        let title = quickText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        var item = WorkItem(title: title)
        item.projectID = project?.id
        if let tag { item.tags = [tag] }
        switch scope {
        case .today: item.day = Calendar.current.startOfDay(for: Date())
        case .upcoming: item.day = Planner().addingDays(1, to: Date())
        case .done, .overdue: scope = .all
        default: break
        }
        if model.save(item) { quickText = ""; search = "" }
    }
}

struct TaskLine: View {
    @EnvironmentObject var model: Workspace
    let task: WorkItem
    var compact = false
    var showDetails = false
    @Environment(\.narrowPage) private var narrow
    @State private var hovering = false
    private var project: Project? { model.projects.first { $0.id == task.projectID } }
    var body: some View {
        HStack(spacing: 9) {
            TaskCheck(task: task)
            Button { model.editTask(task) } label: {
                HStack(spacing: 9) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(task.title).strikethrough(task.isDone).foregroundStyle(task.isDone ? Color.mutedInk : .ink)
                                .font(.system(size: compact ? 13 : 14, weight: .medium)).lineLimit(compact ? 1 : 2)
                                .multilineTextAlignment(.leading)
                            if compact, let part = task.part {
                                InfoTag("\(part.number)/\(part.total)", color: .iris, dense: true).accessibilityLabel(part.label)
                            }
                            if compact && !task.waitsFor.isEmpty && model.dependencies.blocked(task) {
                                Image(systemName: "link").font(.caption.bold()).foregroundStyle(.amber)
                                    .accessibilityLabel("Waiting for another task")
                            }
                            if task.priority > 0 && !task.isDone && !compact {
                                Text(String(repeating: "!", count: min(3, task.priority)))
                                    .font(.system(size: 12, weight: .bold)).foregroundStyle(task.priorityTint).fixedSize()
                                    .accessibilityLabel(task.priorityName + " priority").help(task.priorityName + " priority")
                            }
                        }
                        if !compact { TaskLabels(task: task, project: project) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, compact ? 0 : 9)
                    if compact {
                        if showDetails {
                            if !task.steps.isEmpty {
                                InfoTag("\(task.steps.filter(\.isDone).count)/\(task.steps.count)",
                                        symbol: "checklist", color: .mutedInk, dense: true)
                            }
                            if let project {
                                InfoTag(project.name, symbol: "folder.fill", color: .project(project.tint), dense: true)
                                    .frame(maxWidth: 122, alignment: .leading)
                            }
                            Group {
                                if let minute = task.minute { startTime(minute) }
                                else { Text("Flexible").foregroundStyle(.mutedInk).font(.system(size: 12)) }
                            }.frame(width: 65, alignment: .trailing)
                        } else if let minute = task.minute {
                            startTime(minute)
                        } else if let project {
                            Circle().fill(Color.project(project.tint)).frame(width: 7, height: 7).help(project.name)
                        }
                    } else {
                        if !narrow { deadline }
                        VStack(alignment: .trailing, spacing: 5) {
                            if let day = task.day {
                                Text(day.formatted(.dateTime.weekday().month(.abbreviated).day()))
                                    .foregroundStyle(task.isOverdue(asOf: model.now) ? Color.coral : .ink)
                            } else {
                                Label("Inbox", systemImage: "tray").foregroundStyle(.mutedInk)
                            }
                            HStack(spacing: 8) {
                                if let minute = task.minute { startTime(minute) }
                                Text(Display.minutes(task.duration)).foregroundStyle(.mutedInk)
                            }
                            if narrow { deadline }
                        }.font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(1)
                            .padding(.vertical, narrow && task.deadline != nil ? 8 : 0)
                            .frame(width: 116, alignment: .trailing)
                    }
                }.frame(maxWidth: .infinity).contentShape(Rectangle())
            }.buttonStyle(.plain).help(task.title)
            if !compact {
                Menu { commands } label: { Image(systemName: "ellipsis").frame(width: 20, height: 26) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().opacity(hovering ? 1 : 0.6).accessibilityLabel("Actions for \(task.title)")
            }
        }.frame(minHeight: compact ? 35 : 62).contentShape(Rectangle()).onHover { hovering = $0 }.contextMenu { commands }
            .draggable(task.id.uuidString)
    }
    @ViewBuilder private var deadline: some View {
        if let date = task.deadline {
            let expired = !task.isDone && date < Calendar.current.startOfDay(for: model.now)
            InfoTag("Due " + date.formatted(.dateTime.month(.abbreviated).day()),
                    symbol: "flag.fill", color: expired ? .coral : .amber, dense: true)
                .fixedSize().help(date.formatted(date: .long, time: .omitted))
        }
    }
    private func startTime(_ minute: Int) -> some View {
        let late = !task.isDone && (task.start?.addingTimeInterval(Double(task.duration) * 60) ?? .distantFuture) < model.now
        return HStack(spacing: 4) {
            if late { Image(systemName: "clock.arrow.circlepath").help("Past its planned end") }
            Text(Display.time(minute)).monospacedDigit()
        }.font(.system(size: 12, weight: .medium)).foregroundStyle(late ? Color.amber : .brand)
    }
    @ViewBuilder var commands: some View {
        Button("Edit…") { model.editTask(task) }
        CopyRecordLink(.task, task.id)
        OpenWorkspaceMap(.task, task.id)
        Button(task.isDone ? "Reopen" : "Complete") { model.toggle(task) }
        Divider()
        Button("Today") { move(0) }
        Button("Tomorrow") { move(1) }
        Button("Move to Inbox") { move(nil) }
        if model.enabled(.briefing) && model.enabled(.tasks) && !task.isDone {
            BriefTaskMenu(task: task)
        }
        if model.enabled(.focus) { Button("Focus on this task") { model.go(.focus, id: task.id) } }
        if model.enabled(.research) { Button("Research this…") { model.go(.research, id: task.id) } }
        if model.enabled(.agents) {
            Button("Ask an agent…") { model.go(.agents, id: task.id) }
            if model.items(AgentRun.self).contains(where: { $0.taskID == task.id }) {
                Button("Agent status", systemImage: "waveform") { model.go(.agents, id: task.id, section: .workerStatus) }
            }
            Button("Delegate to team…") { model.modal = .team(task.id) }
        }
        if model.enabled(.tasks) {
            Button("Dependency map", systemImage: "point.3.connected.trianglepath.dotted") { model.openTaskMap(task.id) }
            PinToBoard(item: BoardItem(taskID: task.id))
        }
        if task.canDivide { Button("Split into parts…", systemImage: "rectangle.split.3x1") { model.modal = .divide(task) } }
        if model.enabled(.library) { Button("Recall related passages…") { model.modal = .recall("", task: task.id) } }
        Button("Save as template…") { model.modal = .templates([task], task.projectID) }
        Button("Duplicate") {
            var copy = task
            copy.id = UUID(); copy.nextID = nil; copy.completedAt = nil; copy.createdAt = Date()
            copy.part = nil
            copy.steps = task.steps.map { Step(title: $0.title) }
            model.modal = .task(copy, isNew: true)
        }
        Divider()
        Button("Delete", role: .destructive) { model.deleteTask(task) }
    }
    func move(_ offset: Int?) {
        var item = task
        item.day = offset.map { Planner().addingDays($0, to: Date()) }
        if offset == nil { item.minute = nil }
        let change = PlannerChange(task, day: item.day, minute: item.minute)
        if model.write({ try Planner().apply([change], to: $0, allowConflicts: true) }) {
            model.toast("Task moved") {
                model.write { try Planner().apply([change.reversed], to: $0, allowConflicts: true) }
            }
        }
    }
}

private struct TaskLabels: View {
    @EnvironmentObject private var model: Workspace
    let task: WorkItem
    let project: Project?

    var body: some View {
        if task.part != nil || (!task.waitsFor.isEmpty && !task.isDone) || project != nil || !task.tags.isEmpty || !task.steps.isEmpty || task.repetition != .never {
            ViewThatFits(in: .horizontal) {
                labels(limit: 3, repeatName: true)
                if task.tags.count > 1 { labels(limit: 1, repeatName: true) }
                labels(limit: 0, repeatName: false)
                HStack(spacing: 5) {
                    if let part = task.part {
                        InfoTag("\(part.number)/\(part.total)", symbol: "rectangle.split.3x1", color: .iris, dense: true)
                    }
                    linked(compact: true)
                    if let project {
                        InfoTag(project.name, symbol: "folder.fill", color: .project(project.tint), dense: true)
                    }
                    if !task.steps.isEmpty { steps }
                    if !task.tags.isEmpty { InfoTag("+\(task.tags.count)", color: .mutedInk, dense: true).fixedSize() }
                    if task.repetition != .never { Image(systemName: "repeat").foregroundStyle(.mutedInk) }
                }
            }.padding(.top, 2)
        }
    }

    @ViewBuilder private func linked(compact: Bool = false) -> some View {
        if !task.waitsFor.isEmpty && !task.isDone {
            let graph = model.dependencies
            let missing = task.waitsFor.contains { graph.items[$0] == nil }
            let waiting = graph.waitingOn(task)
            let title = missing ? "Missing link" : waiting.isEmpty ? "Ready" : "Waiting"
            let hue: Color = missing ? .coral : waiting.isEmpty ? .good : .amber
            let icon = missing ? "exclamationmark.triangle" : waiting.isEmpty ? "checkmark.circle" : "link"
            Group {
                if compact { Image(systemName: icon).foregroundStyle(hue).font(.caption) }
                else { InfoTag(title, symbol: icon, color: hue, dense: true) }
            }.accessibilityLabel(title).help(waiting.isEmpty ? "Prerequisites complete" :
                    waiting.map { graph.items[$0]?.title ?? "Missing task" }.joined(separator: "\n"))
        }
    }

    private var steps: some View {
        let count = task.steps.filter(\.isDone).count
        return InfoTag("\(count)/\(task.steps.count)", symbol: "checklist",
                       color: count == task.steps.count ? .good : .mutedInk, dense: true)
            .accessibilityLabel("\(count) of \(task.steps.count) steps done")
    }

    private func labels(limit: Int, repeatName: Bool) -> some View {
        HStack(spacing: 5) {
            if let part = task.part {
                InfoTag(part.label, symbol: "rectangle.split.3x1", color: .iris, dense: true)
            }
            linked()
            if let project {
                InfoTag(project.name, symbol: "folder.fill", color: .project(project.tint), dense: true)
            }
            if !task.steps.isEmpty { steps }
            if task.repetition != .never {
                if repeatName { InfoTag(task.repeatLabel, symbol: "repeat", color: .mutedInk, dense: true) }
                else { Image(systemName: "repeat").foregroundStyle(.mutedInk) }
            }
            ForEach(Array(task.tags.prefix(limit).enumerated()), id: \.offset) { _, value in
                InfoTag(value, symbol: "number", color: .mutedInk, dense: true)
            }
            if task.tags.count > limit {
                InfoTag("+\(task.tags.count - limit)", color: .mutedInk, dense: true)
                    .help(task.tags.dropFirst(limit).joined(separator: "\n"))
            }
        }.fixedSize(horizontal: true, vertical: false)
    }
}

struct TaskCheck: View {
    @EnvironmentObject var model: Workspace
    let task: WorkItem
    var body: some View {
        Button { model.toggle(task) } label: {
            Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(task.isDone ? Color.good : task.priority == 3 ? .coral : task.priority == 2 ? .amber : task.priority == 1 ? .brand : .mutedInk.opacity(0.68))
                .frame(width: 23, height: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel((task.isDone ? "Reopen " : "Complete ") + task.title)
            .accessibilityValue(task.priority > 0 ? task.priorityName + " priority" : "")
    }
}

struct TaskBoard: View {
    @EnvironmentObject var model: Workspace
    let items: [WorkItem]
    var body: some View {
        GeometryReader { geo in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(["Inbox","Planned","Done"], id: \.self) { lane in
                        let list = items.filter { ($0.isDone ? "Done" : $0.day == nil ? "Inbox" : "Planned") == lane }
                        VStack(alignment: .leading, spacing: 10) {
                            HStack { Text(lane).font(.headline); Spacer(); Text("\(list.count)").foregroundStyle(.secondary) }
                            ScrollView {
                                LazyVStack(spacing: 8) {
                                    ForEach(list.sorted(by: WorkItem.plannedOrder)) { task in
                                        VStack(alignment: .leading, spacing: 5) {
                                            TaskLine(task: task, compact: true)
                                            TaskLabels(task: task, project: model.projects.first { $0.id == task.projectID })
                                                .padding(.leading, 32)
                                            HStack(spacing: 8) {
                                                if let day = task.day { Text(day, format: .dateTime.weekday().month().day()) }
                                                Spacer(minLength: 0)
                                                Label(Display.minutes(task.duration), systemImage: "timer").monospacedDigit()
                                            }.font(.system(size: 12)).foregroundStyle(.mutedInk).padding(.leading, 32).padding(.vertical, 4)
                                        }.panel(padding: 9)
                                    }
                                }
                            }
                        }.frame(width: max(224, (geo.size.width - 28) / 3 - 20)).padding(10)
                            .background(.wash, in: RoundedRectangle(cornerRadius: 14))
                            .dropDestination(for: String.self) { data, _ in
                                guard let raw = data.first, let id = UUID(uuidString: raw), let item = items.first(where: { $0.id == id }) else { return false }
                                guard let target = TaskMutation.BoardLane(rawValue: lane) else { return false }
                                return model.changeTasks(.board(target), tasks: [item])
                            }
                    }
                }.frame(height: geo.size.height)
            }
        }
    }
}

struct TasksWidget: View {
    @EnvironmentObject var model: Workspace
    var body: some View {
        let items = model.tasks.filter { TaskScope.today.matches($0, date: model.now) }.sorted(by: WorkItem.plannedOrder)
        let done = items.filter(\.isDone).count
        VStack(spacing: 0) {
            if items.isEmpty {
                FirstTask()
            } else {
                HStack {
                    Text("\(done) of \(items.count) done")
                    Spacer()
                    Text(Display.minutes(items.filter { !$0.isDone }.reduce(0) { $0 + $1.duration }) + " left")
                }.font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                GeometryReader { geo in
                    Capsule().fill(.wash).overlay(alignment: .leading) {
                        Capsule().fill(done == items.count ? Color.good : .brand)
                            .frame(width: geo.size.width * CGFloat(done) / CGFloat(items.count))
                    }
                }.frame(height: 5).padding(.top, 7).padding(.bottom, 4)
                GeometryReader { area in
                    VStack(spacing: 0) {
                        ForEach(items.prefix(4)) { task in
                            TaskLine(task: task, compact: true, showDetails: area.size.width >= 480)
                        }
                    }
                }.frame(height: CGFloat(min(items.count, 4)) * 35)
                Spacer(minLength: 0)
                HStack {
                    Button("Add for today", systemImage: "plus") { model.newTask(day: model.now) }
                    Spacer()
                    if items.count > 4 { Button("View all \(items.count)") { model.go(.tasks, date: model.now) } }
                }.font(.system(size: 12, weight: .medium)).foregroundStyle(.brand).buttonStyle(.plain)
            }
        }
    }
}

private struct FirstTask: View {
    @EnvironmentObject var model: Workspace
    @State private var title = ""
    @FocusState private var focused: Bool
    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 420
            HStack(spacing: wide ? 28 : 0) {
                VStack(alignment: .leading, spacing: wide ? 16 : 12) {
                    Text(model.tasks.isEmpty ? "Start with one thing" : "A clear day")
                        .font(.system(size: wide ? 22 : 18, weight: .semibold)).tracking(-0.45)
                    HStack(spacing: 8) {
                        Image(systemName: "circle").font(.system(size: 16)).foregroundStyle(.mutedInk)
                        TextField("What’s on your mind?", text: $title).textFieldStyle(.plain)
                            .focused($focused).onSubmit(add)
                        if !title.isEmpty {
                            Button(action: add) { Image(systemName: "arrow.up.circle.fill").font(.title3).foregroundStyle(.brand) }
                                .buttonStyle(.plain).accessibilityLabel("Add for today")
                        }
                    }.padding(.horizontal, 12).frame(height: 40)
                        .background(.canvas, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(focused ? Color.brand : .line))
                    HStack(spacing: 16) {
                        Button { if title.isEmpty { model.newTask(day: model.now) } else { add() } } label: {
                            Label("Add for today", systemImage: "plus")
                        }.foregroundStyle(.brand)
                        if model.tasks.isEmpty && model.items(ExamplePack.self).isEmpty {
                            Button("Try examples") { model.modal = .examples }.foregroundStyle(.mutedInk)
                        } else {
                            Button("View tasks") { model.go(.tasks) }.foregroundStyle(.mutedInk)
                        }
                    }.font(.system(size: 12, weight: .medium)).buttonStyle(.plain)
                }.frame(maxWidth: 425, alignment: .leading)
                if wide {
                    Spacer(minLength: 0)
                    Button { if model.enabled(.planner) { model.go(.planner, date: model.now) } else { model.newTask(day: model.now) } } label: {
                        CalendarArtwork(date: model.now)
                    }.buttonStyle(.plain).accessibilityLabel(model.enabled(.planner) ? "Open today in Planner" : "Add for today")
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
    private func add() {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var task = WorkItem(title: text)
        task.day = Calendar.current.startOfDay(for: Date())
        if model.save(task) { title = ""; model.toast("Added to today") }
    }
}

private struct CalendarArtwork: View {
    let date: Date
    var body: some View {
        ZStack {
            Circle().fill(.brand.opacity(0.065)).frame(width: 150)
            Circle().fill(Color(red: 1, green: 0.79, blue: 0.31)).frame(width: 39).offset(x: 42,y: -42)
            RoundedRectangle(cornerRadius: 15).fill(.brand.opacity(0.46))
                .frame(width: 93, height: 102).rotationEffect(.degrees(-9)).offset(x: -9,y: 4)
            VStack(spacing: 0) {
                Text(date, format: .dateTime.weekday(.wide)).font(.system(size: 12, weight: .semibold))
                    .frame(width: 94, height: 27).foregroundStyle(.white)
                    .background(Color(red: 0.24, green: 0.40, blue: 0.91))
                Text(date, format: .dateTime.day()).font(.system(size: 45, weight: .semibold, design: .rounded))
                    .foregroundStyle(.ink).frame(width: 94, height: 73).background(.paper)
            }.clipShape(RoundedRectangle(cornerRadius: 14)).shadow(color: .black.opacity(0.13), radius: 9,y: 5)
                .rotationEffect(.degrees(7)).offset(x: 5,y: -1)
            Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                .foregroundStyle(.white, .good).font(.system(size: 32)).background(.paper, in: Circle()).offset(x: 43,y: 43)
        }.frame(width: 156, height: 156)
    }
}
