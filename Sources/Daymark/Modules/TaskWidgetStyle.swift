import DaymarkCore
import SwiftUI

struct TaskProgressSnapshot: Sendable {
    static let pageSize = 3
    struct Lane: Sendable {
        let indices: [Int]
        let leading: [Int]
        let minutes: Int
    }
    // Share Workspace's immutable array. Sorting integer positions keeps full
    // tasks, notes and checklists out of the per-lane working buffers.
    let tasks: [WorkItem]
    let lanes: [TaskProgress: Lane]
    let first: TaskProgress

    init(_ tasks: [WorkItem]) {
        self.tasks = tasks
        let open = tasks.indices.lazy.filter { !tasks[$0].isDone }
        let groups = Dictionary(grouping: open, by: { tasks[$0].progress })
        lanes = groups.mapValues { indices in
            // Keep only the first page in order during the count pass. A
            // full sort is needed only when a person requests later pages.
            var leading = [Int]()
            var minutes = 0
            for i in indices {
                minutes += tasks[i].duration
                if leading.count == Self.pageSize, let last = leading.last,
                   !WorkItem.plannedOrder(tasks[i], tasks[last]) { continue }
                let at = leading.firstIndex { WorkItem.plannedOrder(tasks[i], tasks[$0]) } ?? leading.count
                leading.insert(i, at: at)
                if leading.count > Self.pageSize { leading.removeLast() }
            }
            return Lane(indices: indices, leading: leading, minutes: minutes)
        }
        if groups[.doing] != nil { first = .doing }
        else if groups[.todo] != nil { first = .todo }
        else { first = groups[.hold] != nil ? .hold : .todo }
    }
}

struct TaskProgressWidget: View {
    @EnvironmentObject private var model: Workspace
    @State private var choice: TaskProgress?
    @State private var page = 0
    private let capacity = TaskProgressSnapshot.pageSize
    private struct OrderKey: Equatable {
        let tasks: UUID?
        let stage: TaskProgress
    }

    var body: some View {
        let tasks = model.tasks
        let stamp = model.stamp(WorkItem.self)
        WidgetProjection(key: stamp, compute: { TaskProgressSnapshot(tasks) }) { snapshot in
            GeometryReader { area in
                let selected = choice ?? snapshot.first
                let lane = snapshot.lanes[selected]
                let items = lane?.indices ?? []
                let index = min(page, max(0, (items.count - 1) / capacity))
                let start = index * capacity
                let end = min(start + capacity, items.count)
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        ForEach(TaskProgress.allCases, id: \.self) { stage in
                            selector(stage, lane: snapshot.lanes[stage], active: stage == selected,
                                     wide: area.size.width >= 450)
                        }
                    }.frame(height: 54)
                    if items.isEmpty {
                        VStack(spacing: 5) {
                            Text(emptyTitle(selected)).fontWeight(.medium)
                            Text(emptyHint(selected)).foregroundStyle(.mutedInk)
                                .font(.callout).multilineTextAlignment(.center).lineLimit(3)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if start == 0 {
                        rows((lane?.leading ?? []).map { snapshot.tasks[$0] }, wide: area.size.width >= 450)
                    } else {
                        WidgetProjection(key: OrderKey(tasks: stamp, stage: selected), compute: {
                            items.sorted { WorkItem.plannedOrder(snapshot.tasks[$0], snapshot.tasks[$1]) }
                        }) { ordered in
                            rows(ordered[start..<end].map { snapshot.tasks[$0] }, wide: area.size.width >= 450)
                        }
                    }
                    HStack(spacing: 5) {
                        Button {
                            var item = WorkItem(title: "")
                            item.progress = selected
                            model.modal = .task(item, isNew: true)
                        } label: {
                            Label(area.size.width < 300 && items.count > capacity ? "Add" : "Add task", systemImage: "plus")
                                .frame(minHeight: 25).contentShape(Rectangle())
                        }.buttonStyle(.plain).foregroundStyle(.brand)
                            .help("Add a task to \(selected.label)").accessibilityLabel("Add a task to \(selected.label)")
                        Spacer(minLength: 0)
                        if let lane, area.size.width < 450 {
                            Label(Display.minutes(lane.minutes), systemImage: "timer")
                                .foregroundStyle(.mutedInk).lineLimit(1).minimumScaleFactor(0.85)
                                .help("Total estimate for \(selected.label)")
                                .accessibilityLabel("\(Display.minutes(lane.minutes)) estimated for \(selected.label)")
                        }
                        if items.count > capacity {
                            IconButton("Previous tasks in \(selected.label)", "chevron.left") { page = index - 1 }
                                .disabled(index == 0)
                            Text(area.size.width >= 350 ? "\(start + 1)–\(end) of \(items.count)" : "\(start + 1)–\(end)")
                                .monospacedDigit().foregroundStyle(.mutedInk)
                                .lineLimit(1).minimumScaleFactor(0.85)
                                .accessibilityLabel("Tasks \(start + 1) through \(end) of \(items.count)")
                            IconButton("Next tasks in \(selected.label)", "chevron.right") { page = index + 1 }
                                .disabled(end == items.count)
                        }
                    }.font(.system(size: 12, weight: .medium)).monospacedDigit().frame(height: 28)
                }
            }
        }
    }

    private func selector(_ stage: TaskProgress, lane: TaskProgressSnapshot.Lane?, active: Bool, wide: Bool) -> some View {
        let count = lane?.indices.count ?? 0
        let estimate = Display.minutes(lane?.minutes ?? 0)
        let tint = active ? Color.brand : stage.tint
        return Button {
            choice = stage
            page = 0
        } label: {
            Group {
                if wide {
                    HStack(spacing: 7) {
                        VStack(alignment: .leading, spacing: 3) {
                            Label(stage.label, systemImage: stage.symbol)
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(active ? tint : stage.tint)
                                .minimumScaleFactor(0.9)
                            Text(count == 0 ? "No tasks" : estimate + " estimated")
                                .font(.system(size: 11.5)).foregroundStyle(.mutedInk).monospacedDigit()
                                .minimumScaleFactor(0.85)
                        }
                        Spacer(minLength: 0)
                        Text(count.formatted()).font(.system(size: 21, weight: .semibold)).monospacedDigit()
                            .minimumScaleFactor(0.7)
                    }.padding(.horizontal, 12)
                } else {
                    VStack(spacing: 2) {
                        HStack(spacing: 5) {
                            Image(systemName: stage.symbol).font(.system(size: 13, weight: .medium))
                                .foregroundStyle(stage.tint)
                            Text(count.formatted()).font(.system(size: 19, weight: .semibold)).monospacedDigit()
                                .minimumScaleFactor(0.7)
                        }
                        Text(stage.label).font(.system(size: 11.5, weight: .medium)).foregroundStyle(active ? tint : .mutedInk)
                    }
                }
            }.lineLimit(1).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(active ? tint.opacity(0.09) : .wash, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(active ? Color.brand : .clear, lineWidth: 1.4))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help("See tasks in \(stage.label)")
            .accessibilityLabel(stage.label)
            .accessibilityValue("\(count) tasks, \(estimate) estimated")
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func rows(_ items: [WorkItem], wide: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(items) { task in row(task, wide: wide) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func row(_ task: WorkItem, wide: Bool) -> some View {
        HStack(spacing: 7) {
            TaskCheck(task: task)
            Button { model.editTask(task) } label: {
                HStack(spacing: 7) {
                    Text(task.title).fontWeight(.medium).frame(maxWidth: .infinity, alignment: .leading)
                    if wide, let project = task.projectID.flatMap({ model.item(Project.self, id: $0) }) {
                        InfoTag(project.name, symbol: "folder.fill", color: .project(project.tint), dense: true)
                            .frame(maxWidth: 112, alignment: .leading)
                    }
                    if wide {
                        Text(Display.minutes(task.duration)).font(.system(size: 12)).foregroundStyle(.mutedInk)
                            .frame(width: 62, alignment: .trailing)
                    }
                    Group {
                        if let day = task.day {
                            Text(Calendar.current.isDate(day, inSameDayAs: model.now) ? "Today" :
                                 day.formatted(.dateTime.month(.abbreviated).day()))
                        } else if let due = task.deadline {
                            Label(due.formatted(.dateTime.month(.abbreviated).day()), systemImage: "flag")
                        } else { Text("Inbox") }
                    }.font(.system(size: 12)).foregroundStyle(task.isOverdue(asOf: model.now) ? Color.coral : .mutedInk)
                        .frame(width: wide ? 70 : nil, alignment: .trailing).fixedSize(horizontal: true, vertical: false)
                }.lineLimit(1).monospacedDigit().frame(height: 34).contentShape(Rectangle())
            }.buttonStyle(.plain).help(task.title).accessibilityHint("Edit task")
        }.contextMenu { TaskCommands(task: task) }
    }

    private func emptyTitle(_ stage: TaskProgress) -> String {
        switch stage {
        case .todo: return "Nothing in the queue"
        case .doing: return "No work in progress"
        case .hold: return "Nothing on hold"
        }
    }
    private func emptyHint(_ stage: TaskProgress) -> String {
        switch stage {
        case .todo: return "Add a task for later."
        case .doing: return "Move a task here when you start."
        case .hold: return "Put a task here to pause automatic planning."
        }
    }
}
