import SwiftUI
import DaymarkCore

/// The same work can be arranged by progress or scheduled day. Dragging
/// across progress columns deliberately preserves all calendar fields.
struct TaskBoard: View {
    @EnvironmentObject private var model: Workspace
    let items: [WorkItem]
    let sort: String
    @Binding var search: String
    @State private var grouping = Grouping.progress
    @State private var showDone = true

    private enum Grouping: String { case progress, schedule }
    private var columns: [TaskBoardLane] {
        var lanes: [TaskBoardLane] = grouping == .progress ? [.todo, .doing, .hold] : [.inbox, .planned]
        if showDone { lanes.append(.done) }
        return lanes
    }
    private func lane(_ task: WorkItem) -> TaskBoardLane {
        if task.isDone { return .done }
        if grouping == .schedule { return task.day == nil ? .inbox : .planned }
        switch task.progress {
        case .todo: return .todo
        case .doing: return .doing
        case .hold: return .hold
        }
    }
    private func order(_ a: WorkItem, _ b: WorkItem) -> Bool {
        if a.isDone && b.isDone, a.completedAt != b.completedAt { return (a.completedAt ?? .distantPast) > (b.completedAt ?? .distantPast) }
        if sort == "Priority", a.priority != b.priority { return a.priority > b.priority }
        if sort == "Deadline", a.deadline != b.deadline { return a.deadline ?? .distantFuture < b.deadline ?? .distantFuture }
        if sort == "Newest", a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
        return WorkItem.plannedOrder(a, b)
    }
    var body: some View {
        let groups = Dictionary(grouping: items, by: lane)
        let completed = groups[.done]?.count ?? 0
        let lanes = columns
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 12) {
                Picker("Arrange board by", selection: $grouping) {
                    Text("Progress").tag(Grouping.progress)
                    Text("Schedule").tag(Grouping.schedule)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                TextField("Filter cards", text: $search).frame(maxWidth: 220)
                if !search.isEmpty {
                    IconButton("Clear filter", "xmark.circle.fill") { search = "" }
                }
                Spacer(minLength: 0)
                Toggle("Show Done", isOn: $showDone).toggleStyle(.checkbox)
                    .accessibilityLabel("Show the completed column, \(completed) tasks")
                    .fixedSize().help("Show the completed column")
            }
            GeometryReader { size in
                let narrow = size.size.width < 760
                let visible = max(1, min(lanes.count, Int((size.size.width + 12) / 241)))
                let width = floor((size.size.width - CGFloat(visible - 1) * 12) / CGFloat(visible))
                ScrollViewReader { proxy in
                    VStack(spacing: 10) {
                        if visible < lanes.count {
                            HStack(spacing: 6) {
                                Text("Jump to").font(.callout).foregroundStyle(.mutedInk).fixedSize()
                                ForEach(lanes) { lane in
                                    Button {
                                        proxy.scrollTo(lane.id, anchor: .trailing)
                                    } label: {
                                        HStack(spacing: 5) {
                                            Text(lane.rawValue).lineLimit(1)
                                            Text("\(groups[lane]?.count ?? 0)").monospacedDigit().foregroundStyle(.mutedInk)
                                        }.font(.system(size: narrow ? 11.5 : 12, weight: .medium))
                                            .padding(.horizontal, 8).padding(.vertical, 6)
                                            .background(lane.tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                                            .contentShape(Rectangle())
                                    }.buttonStyle(.plain).foregroundStyle(lane.tint).help("Scroll to \(lane.rawValue)")
                                        .accessibilityLabel("Jump to \(lane.rawValue), \(groups[lane]?.count ?? 0) tasks")
                                }
                                Spacer(minLength: 0)
                            }
                        }
                        GeometryReader { area in
                            ScrollView(.horizontal) {
                                HStack(alignment: .top, spacing: 12) {
                                    ForEach(lanes) { lane in
                                        TaskColumn(lane: lane, lanes: lanes,
                                                   items: (groups[lane] ?? []).sorted(by: order),
                                                   all: items, groupingByDate: grouping == .schedule)
                                            .frame(width: width, height: max(120, area.size.height - 16)).id(lane.id)
                                    }
                                }
                            }.id(grouping)
                        }
                    }
                }
            }
        }
    }
}

private struct TaskColumn: View {
    @EnvironmentObject private var model: Workspace
    let lane: TaskBoardLane
    let lanes: [TaskBoardLane]
    let items: [WorkItem]
    let all: [WorkItem]
    let groupingByDate: Bool
    @State private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: lane.symbol).foregroundStyle(lane.tint).font(.system(size: 14, weight: .medium))
                Text(lane.rawValue).font(.headline)
                InfoTag("\(items.count)", color: lane.tint, dense: true)
                    .accessibilityLabel("\(items.count) tasks")
                Spacer(minLength: 0)
                if lane != .done {
                    IconButton("New task in \(lane.rawValue)", "plus", action: add)
                }
            }.frame(height: 29).help(lane.hint)
            if items.isEmpty {
                VStack(spacing: 8) {
                    if all.isEmpty, lane == .todo || lane == .inbox {
                        Text("No tasks in this view").font(.callout).foregroundStyle(.mutedInk)
                        Button("Add a task", systemImage: "plus", action: add)
                    } else {
                        Image(systemName: lane.symbol).font(.system(size: 20)).foregroundStyle(lane.tint)
                        Text(lane.hint).font(.callout).lineSpacing(2).foregroundStyle(.mutedInk)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(14).frame(maxWidth: .infinity, minHeight: 109)
                    .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(lane.tint.opacity(0.35),
                                                                           style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(spacing: 9) {
                        ForEach(items) { item in
                            TaskBoardCard(item: item, current: lane, choices: lanes, showStage: groupingByDate)
                        }
                    }
                }
            }
            if !items.isEmpty && lane != .done {
                HStack {
                    Label(Display.minutes(items.reduce(0) { $0 + $1.duration }), systemImage: "timer")
                    Spacer()
                    let count = items.filter { $0.isOverdue(asOf: model.now) }.count
                    if count > 0 { Text("\(count) overdue").foregroundStyle(.coral) }
                }.font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk).monospacedDigit()
            }
        }
        .padding(11).background(targeted ? lane.tint.opacity(0.13) : .wash, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(targeted ? lane.tint : .clear, lineWidth: 1.5).allowsHitTesting(false))
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { texts, _ in
            guard texts.count == 1, let id = texts.first.flatMap(UUID.init(uuidString:)),
                  !items.contains(where: { $0.id == id }), let task = all.first(where: { $0.id == id }),
                  model.enabled(.tasks) else { return false }
            return model.changeTasks(lane.action, tasks: [task])
        } isTargeted: { targeted = $0 }
    }

    private func add() {
        var item = WorkItem(title: "")
        item.projectID = model.activeProjectID
        switch lane {
        case .doing: item.progress = .doing
        case .hold: item.progress = .hold
        case .planned: item.day = Calendar.current.startOfDay(for: model.now)
        default: break
        }
        model.modal = .task(item, isNew: true)
    }
}

private struct TaskBoardCard: View {
    @EnvironmentObject private var model: Workspace
    let item: WorkItem
    let current: TaskBoardLane
    let choices: [TaskBoardLane]
    let showStage: Bool

    var body: some View {
        let project = item.projectID.flatMap { model.item(Project.self, id: $0) }
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                TaskCheck(task: item)
                Button { model.editTask(item) } label: {
                    Text(item.title).font(.system(size: 14, weight: .medium)).strikethrough(item.isDone)
                        .foregroundStyle(item.isDone ? Color.mutedInk : .ink)
                        .multilineTextAlignment(.leading).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 23, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help(item.title)
                Menu {
                    Section("Move to") {
                        ForEach(choices.filter { $0 != current }) { column in
                            let title = item.isDone ? "Reopen in " + column.rawValue : column.rawValue
                            Button(title, systemImage: column.symbol) { model.changeTasks(column.action, tasks: [item]) }
                        }
                    }
                    Divider()
                    TaskCommands(task: item, includeProgress: showStage)
                } label: {
                    Image(systemName: "ellipsis").frame(width: 21, height: 24).foregroundStyle(.mutedInk)
                }.menuStyle(.borderlessButton).fixedSize().menuIndicator(.hidden)
                    .accessibilityLabel("Actions for \(item.title)").help("Move or edit this task")
            }
            TagFlow {
                if let project {
                    InfoTag(project.name, symbol: "folder.fill", color: .project(project.tint), dense: true)
                }
                if showStage && !item.isDone && item.progress != .todo {
                    InfoTag(item.progress.label, symbol: item.progress.symbol, color: item.progress.tint, dense: true)
                }
                if !item.isDone && model.dependencies.blocked(item) {
                    InfoTag("Waiting", symbol: "link", color: .amber, dense: true)
                }
                if item.priority > 0 && !item.isDone {
                    InfoTag(item.priorityName, symbol: "flag.fill", color: item.priorityTint, dense: true)
                }
                if !item.steps.isEmpty {
                    InfoTag("\(item.steps.filter(\.isDone).count)/\(item.steps.count)", symbol: "checklist", color: .mutedInk, dense: true)
                }
                if let part = item.part { InfoTag(part.label, color: .iris, dense: true) }
                if let deadline = item.deadline, !item.isDone {
                    InfoTag("Due " + deadline.formatted(.dateTime.month(.abbreviated).day()), symbol: "flag",
                            color: deadline < Calendar.current.startOfDay(for: model.now) ? .coral : .amber, dense: true)
                }
                ForEach(Array(item.tags.prefix(2).enumerated()), id: \.offset) { _, value in
                    InfoTag(value, symbol: "number", color: .tide, dense: true)
                }
                if item.tags.count > 2 {
                    InfoTag("+\(item.tags.count - 2)", color: .mutedInk, dense: true)
                        .help(item.tags.dropFirst(2).joined(separator: ", "))
                        .accessibilityLabel("\(item.tags.count - 2) more tags")
                }
            }
            HStack(spacing: 5) {
                if let date = item.completedAt ?? item.day {
                    Text(date.formatted(.dateTime.month(.abbreviated).day()))
                        .minimumScaleFactor(0.8).frame(width: 45, alignment: .leading)
                    if let minute = item.minute, !item.isDone {
                        Text(Display.time(minute)).monospacedDigit().foregroundStyle(.brand).fixedSize()
                    }
                }
                if item.repetition != .never { Image(systemName: "repeat").help(item.repeatLabel) }
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                    Text(Display.minutes(item.duration)).minimumScaleFactor(0.85)
                        .frame(width: 51, alignment: .trailing)
                }.accessibilityElement(children: .combine)
                    .accessibilityLabel("Estimate \(Display.minutes(item.duration))")
            }.font(.system(size: 12)).monospacedDigit().foregroundStyle(.mutedInk).lineLimit(1)
        }
        .panel(padding: 11)
        .draggable(item.id.uuidString) { Label(item.title, systemImage: "checkmark.circle").padding(12).panel(padding: 0) }
        .contextMenu { TaskCommands(task: item) }
    }
}
