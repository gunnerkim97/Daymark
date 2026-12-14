import SwiftUI
import DaymarkCore

struct ProjectPlanTasks: View {
    @Binding var plan: ProjectPlan
    @Binding var editing: UUID?
    @FocusState private var focused: UUID?
    @State private var confirming = false
    @State private var pending: UUID?
    @State private var clear = false

    var body: some View {
        let count = plan.tasks.count
        let total = plan.tasks.reduce(0) { $0 + $1.minutes }
        let links = plan.tasks.reduce(0) { $0 + $1.after.count }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "folder.fill").foregroundStyle(Color.project(plan.color))
                Text(plan.name).font(.headline).lineLimit(1).help(plan.name)
                Spacer(minLength: 8)
                InfoTag(count == 1 ? "1 task" : "\(count) tasks", symbol: "checklist", color: .mutedInk)
                InfoTag(Display.minutes(total), symbol: "clock", color: .tide)
            }.frame(height: 25)
            if plan.tasks.isEmpty {
                EmptyPanel("Add your first task", symbol: "checklist", message: "Use the button below to add work to this project.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(Array(plan.tasks.enumerated()), id: \.element.id) { index, row in
                                if let binding = task(row.id) {
                                    ProjectPlanTaskRow(task: binding, number: index + 1, earlier: Array(plan.tasks.prefix(index)),
                                                       focused: $focused, canMoveUp: plan.canSwap(index, index - 1),
                                                       canMoveDown: plan.canSwap(index, index + 1)) { change in
                                        update(row.id, change: change)
                                    }.id(row.id)
                                }
                            }
                        }.padding(1)
                    }
                    .onChange(of: editing, initial: true) { _, id in
                        guard let id else { return }
                        scroll.scrollTo(id, anchor: .center)
                        focused = id
                        editing = nil
                    }
                }
            }
            HStack(spacing: 10) {
                Button("Add task", systemImage: "plus") {
                    let task = ProjectPlan.Task("")
                    plan.tasks.append(task)
                    editing = task.id
                }.buttonStyle(.link).disabled(count >= ProjectPlan.limit).help("Add a task")
                Spacer()
                if links > 0 {
                    Text(links == 1 ? "1 prerequisite" : "\(links) prerequisites").foregroundStyle(.mutedInk)
                    Button("Clear links…") { clear = true }
                } else if count > 1 {
                    Button("Link in list order", systemImage: "link") {
                        for index in 1..<count {
                            let previous = plan.tasks[index - 1].id
                            plan.tasks[index].after.insert(previous)
                        }
                    }.help("Make each task wait for the one above it")
                }
            }.font(.callout).frame(height: 25)
        }
        .confirmationDialog("Remove this task and its links?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Remove task", role: .destructive) { if let pending { plan.remove(pending) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Other tasks will no longer wait for it. Its milestone will also be removed.") }
        .confirmationDialog("Remove all prerequisites from this plan?", isPresented: $clear, titleVisibility: .visible) {
            Button("Clear links", role: .destructive) {
                for index in plan.tasks.indices { plan.tasks[index].after = [] }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// The array can be reordered or reduced by the menu while an outgoing
    /// TextField still has a live binding. Never direct its write to a new row.
    private func task(_ id: UUID) -> Binding<ProjectPlan.Task>? {
        guard let initial = plan.tasks.first(where: { $0.id == id }) else { return nil }
        return Binding(get: { plan.tasks.first(where: { $0.id == id }) ?? initial }, set: { updated in
            if let index = plan.tasks.firstIndex(where: { $0.id == id }) { plan.tasks[index] = updated }
        })
    }

    private func update(_ id: UUID, change: ProjectPlanTaskRow.Change) {
        guard let index = plan.tasks.firstIndex(where: { $0.id == id }) else { return }
        switch change {
        case .remove:
            if plan.tasks[index].milestone != nil || plan.tasks.contains(where: { $0.after.contains(id) }) {
                pending = id
                confirming = true
            } else { plan.remove(id) }
        case .up, .down:
            let next = change == .up ? index - 1 : index + 1
            if plan.canSwap(index, next) { plan.tasks.swapAt(index, next) }
        }
    }
}

private struct ProjectPlanTaskRow: View {
    enum Change { case up, down, remove }
    @Binding var task: ProjectPlan.Task
    let number: Int
    let earlier: [ProjectPlan.Task]
    let focused: FocusState<UUID?>.Binding
    let canMoveUp: Bool
    let canMoveDown: Bool
    let change: (Change) -> Void
    @State private var choosing = false
    @State private var timing = false
    @State private var target = false

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Text("\(number)").font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(.brand)
                .frame(width: 23, height: 23).background(.brand.opacity(0.09), in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    TextField("Task title", text: $task.title, axis: .vertical)
                        .textFieldStyle(.plain).lineLimit(1...2).font(.system(size: 14, weight: .medium))
                        .focused(focused, equals: task.id).accessibilityLabel("Task \(number) title")
                    Spacer(minLength: 1)
                    Button { timing = true } label: {
                        InfoTag(Display.minutes(task.minutes), symbol: "clock", color: .tide)
                    }.fixedSize().buttonStyle(.plain).help("Edit estimate")
                        .accessibilityLabel("Estimate for task \(number), \(Display.minutes(task.minutes))")
                        .popover(isPresented: $timing) {
                            ProjectPlanMinutes(value: task.minutes) { value in
                                task.minutes = value
                                timing = false
                            }
                        }
                    Menu {
                        Button("Move up", systemImage: "arrow.up") { change(.up) }.disabled(!canMoveUp)
                        Button("Move down", systemImage: "arrow.down") { change(.down) }.disabled(!canMoveDown)
                        Divider()
                        Button("Remove task", role: .destructive) { change(.remove) }
                    } label: {
                        Image(systemName: "ellipsis").foregroundStyle(.mutedInk).frame(width: 22, height: 23)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .help("Move or remove this task").accessibilityLabel("Task \(number) actions")
                }
                HStack(spacing: 12) {
                    if earlier.isEmpty {
                        InfoTag("Ready first", symbol: "arrow.right", color: .good, dense: true)
                    } else { link }
                    milestone
                    Spacer(minLength: 0)
                }.font(.system(size: 12)).frame(height: 20)
            }
        }.padding(.horizontal, 11).padding(.vertical, 10)
            .background(.paper, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(focused.wrappedValue == task.id ? Color.brand : .line))
    }

    private var link: some View {
        let chosen = earlier.enumerated().filter { task.after.contains($0.element.id) }
        let numbers = chosen.map { String($0.offset + 1) }.joined(separator: ", ")
        return Button { choosing = true } label: {
            if chosen.isEmpty {
                Label("Add prerequisite", systemImage: "link").foregroundStyle(.mutedInk)
            } else {
                InfoTag(chosen.count > 4 ? "\(chosen.count) prerequisites" : "After " + numbers,
                        symbol: "link", color: .amber, dense: true)
            }
        }.buttonStyle(.plain).accessibilityLabel("Prerequisites for task \(number)")
            .accessibilityValue(chosen.isEmpty ? "None" : numbers)
            .help(chosen.isEmpty ? "Wait for other tasks" : chosen.map { $0.element.title }.joined(separator: "\n"))
            .popover(isPresented: $choosing) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("What needs to finish first?").font(.headline)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(earlier.enumerated()), id: \.element.id) { index, candidate in
                                Toggle(isOn: Binding(get: { task.after.contains(candidate.id) }, set: { selected in
                                    if selected { task.after.insert(candidate.id) } else { task.after.remove(candidate.id) }
                                })) {
                                    HStack(spacing: 7) {
                                        Text("\(index + 1)").monospacedDigit().foregroundStyle(.mutedInk)
                                        Text(candidate.title).lineLimit(2)
                                        Spacer(minLength: 1)
                                    }
                                }.toggleStyle(.checkbox)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(2)
                    }.frame(height: CGFloat(min(6, earlier.count)) * 38)
                    HStack {
                        Button("Clear") { task.after = [] }.buttonStyle(.link).disabled(task.after.isEmpty)
                        Spacer()
                        Button("Done") { choosing = false }.keyboardShortcut(.defaultAction)
                    }
                }.padding(15).frame(width: 316)
            }
    }

    private var milestone: some View {
        Button { target = true } label: {
            if let day = task.milestone {
                InfoTag(day.formatted(.dateTime.month(.abbreviated).day().year()), symbol: "diamond.fill", color: .iris, dense: true)
            } else {
                Label("Milestone", systemImage: "diamond").foregroundStyle(.mutedInk)
            }
        }.buttonStyle(.plain).help("Set a milestone date")
            .accessibilityLabel("Milestone for task \(number)")
            .accessibilityValue(task.milestone?.formatted(date: .abbreviated, time: .omitted) ?? "None")
            .popover(isPresented: $target) {
                ProjectPlanTarget(date: task.milestone) { day in
                    task.milestone = day
                    target = false
                }
            }
    }
}

private struct ProjectPlanMinutes: View {
    @State private var minutes: String
    @FocusState private var focused: Bool
    let save: (Int) -> Void
    init(value: Int, save: @escaping (Int) -> Void) {
        _minutes = State(initialValue: String(value))
        self.save = save
    }

    var body: some View {
        let number = Int(minutes) ?? 0
        VStack(alignment: .leading, spacing: 12) {
            Text("Estimate").font(.headline)
            HStack(spacing: 7) {
                ForEach([15, 25, 30, 45, 60], id: \.self) { value in
                    Button(Display.minutes(value)) { save(value) }
                }
            }
            HStack(spacing: 6) {
                TextField("Minutes", text: $minutes).frame(width: 66).focused($focused).monospacedDigit()
                Text("minutes")
                Spacer()
                Button("Set") { save(number) }.keyboardShortcut(.defaultAction).disabled(!(1...1440).contains(number))
            }
            if !(1...1440).contains(number) { Text("Choose 1 to 1,440 minutes.").font(.caption).foregroundStyle(.coral) }
        }.padding(15).fixedSize().onAppear { focused = true }
    }
}

private struct ProjectPlanTarget: View {
    @State private var day: Date
    let existing: Bool
    let save: (Date?) -> Void
    init(date: Date?, save: @escaping (Date?) -> Void) {
        _day = State(initialValue: date ?? Planner().addingDays(7, to: Date()))
        existing = date != nil
        self.save = save
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Milestone target", systemImage: "diamond.fill").foregroundStyle(.iris).font(.headline)
            Text("This adds a dated checkpoint for the task. Its schedule stays open.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            DatePicker("Target date", selection: $day, displayedComponents: .date)
            HStack {
                if existing { Button("Remove") { save(nil) }.buttonStyle(.link) }
                Spacer()
                Button("Set target") { save(day) }.keyboardShortcut(.defaultAction)
            }
        }.padding(15).frame(width: 276)
    }
}
