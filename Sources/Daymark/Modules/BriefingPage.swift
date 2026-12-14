import SwiftUI
import DaymarkCore

extension Workspace {
    func briefing(_ day: Date) -> BriefSnapshot {
        let key = BriefPlan(day: day)
        let planner = enabled(.tasks) && enabled(.planner)
        let useCalendar = planner && calendarConnection.enabled && calendarConnection.ready(for: day)
        return BriefSnapshot(day: day, plan: item(BriefPlan.self, id: key.id),
                             tasks: enabled(.tasks) ? tasks : [],
                             projects: enabled(.projects) ? projects : [],
                             agents: enabled(.agents) ? items(AgentRun.self) : [],
                             routines: enabled(.routines) ? items(Routine.self) : [],
                             calendarBlocks: useCalendar ? calendarConnection.blocks : [],
                             now: now, dependencies: enabled(.tasks) ? dependencies : nil,
                             decisions: enabled(.library) ? decisions : nil)
    }

    @discardableResult func updateBrief(_ original: BriefPlan, proposal: BriefPlan, message: String) -> Bool {
        guard enabled(.briefing) else { return false }
        var saved: BriefPlan?
        if write({ saved = try proposal.save(in: $0, replacing: original) }), let saved, saved != original {
            toast(message) { [weak self] in
                self?.write { try saved.restore(original, in: $0) }
            }
            return true
        }
        return false
    }

    func openBriefAlert(_ alert: BriefAlert) {
        switch alert.reason {
        case .blocked, .agentFailure: go(.agents, id: alert.source)
        case .routineFailure: go(.routines, id: alert.source)
        case .decisionReview: openDecisions(alert.source)
        case .milestone: go(.projects, id: alert.source, date: alert.date)
        case .overdue, .due, .overlap, .waiting:
            guard let task = item(WorkItem.self, id: alert.source) else { toast("Task no longer available"); return }
            editTask(task)
        }
    }
}

struct BriefingPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var editing: BriefPlan?
    @State private var sharing = false
    @State private var reviewRead = false
    @State private var showCalendar = false

    var body: some View {
        let day = model.selectedDate ?? model.now
        let value = model.briefing(day)
        VStack(alignment: .leading, spacing: 12) {
            ModuleToolbar {
                Button { showCalendar = true } label: {
                    HStack(spacing: 6) {
                        Text(day.formatted(.dateTime.weekday(.abbreviated).month().day().year())).font(.headline)
                        Image(systemName: "chevron.down").font(.caption)
                    }
                }.buttonStyle(.plain).popover(isPresented: $showCalendar) {
                    DatePicker("Briefing for", selection: Binding(get: { day }, set: { select($0); showCalendar = false }),
                               displayedComponents: .date).datePickerStyle(.graphical).padding().labelsHidden()
                }
                Spacer()
                ControlGroup {
                    Button { select(Planner().addingDays(-1, to: day)) } label: { Image(systemName: "chevron.left") }
                        .help("Previous day").accessibilityLabel("Previous day")
                    Button("Today") { select(nil) }.disabled(value.isToday && model.selectedDate == nil)
                    Button { select(Planner().addingDays(1, to: day)) } label: { Image(systemName: "chevron.right") }
                        .help("Next day").accessibilityLabel("Next day")
                }.fixedSize()
                IconButton("Print a plan or save PDF", "printer") { model.modal = .paper(day) }
                Button("Share…", systemImage: "square.and.arrow.up") { sharing = true }.fixedSize()
                    .help("Preview a summary before copying or drafting a request")
            }
            GeometryReader { area in
                PageScroll {
                    if area.size.width >= 820 {
                        HStack(alignment: .top, spacing: 16) {
                            left(value).frame(width: floor((area.size.width - 16) * 0.51))
                            VStack(alignment: .leading, spacing: 16) {
                                BriefAlertList(value: value, read: $reviewRead)
                                schedule(value)
                            }
                        }.padding(.bottom, 14)
                    } else {
                        VStack(alignment: .leading, spacing: 16) {
                            BriefPriorities(value: value) { editing = value.plan }
                            BriefAlertList(value: value, read: $reviewRead)
                            schedule(value)
                        }.padding(.bottom, 14)
                    }
                }
            }
        }
        .onChange(of: value.plan.id, initial: true) {
            reviewRead = false
            if model.enabled(.tasks), model.enabled(.planner), model.calendarConnection.enabled {
                model.calendarConnection.load(around: day)
            }
        }
        .sheet(item: $editing) { plan in
            BriefEditor(plan: plan)
        }
        .sheet(isPresented: $sharing) { BriefSummary(value: value) }
    }

    private func select(_ date: Date?) {
        model.location = Location(page: .briefing, date: date)
    }

    private func left(_ value: BriefSnapshot) -> some View {
        BriefPriorities(value: value) { editing = value.plan }
    }

    @ViewBuilder private func schedule(_ value: BriefSnapshot) -> some View {
        if model.enabled(.tasks) {
            BriefSchedule(value: value)
        }
    }
}

struct BriefPriorities: View {
    @EnvironmentObject private var model: Workspace
    let value: BriefSnapshot
    let edit: () -> Void
    var body: some View {
        let tasks = model.enabled(.tasks)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(tasks ? "Priorities" : "Intention", systemImage: "scope").font(.system(size: 16, weight: .semibold))
                Spacer()
                if (tasks && !value.priorities.isEmpty) || (!tasks && !value.plan.intention.isEmpty) {
                    Button("Edit", systemImage: "pencil", action: edit)
                }
            }
            if !value.plan.intention.isEmpty {
                Text(value.plan.intention).font(.system(size: 17, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true).lineSpacing(2).foregroundStyle(.ink)
                    .padding(.horizontal, 13).padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.tide.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
            }
            if tasks && !value.priorities.isEmpty {
                HStack(spacing: 10) {
                    Text("\(value.completed) of \(value.priorities.count) done")
                    Spacer()
                    Text(Display.minutes(value.minutes) + " left")
                }.font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                HStack(spacing: 4) {
                    ForEach(value.priorities) { task in
                        Capsule().fill(task.isDone ? Color.good : .line).frame(height: 5)
                    }
                }.accessibilityHidden(true)
                VStack(spacing: 0) {
                    ForEach(value.priorities) { task in
                        HStack(spacing: 9) {
                            TaskCheck(task: task)
                            Button { model.editTask(task) } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(task.title).font(.system(size: 14, weight: .medium)).lineLimit(2)
                                        .foregroundStyle(task.isDone ? Color.mutedInk : .ink).strikethrough(task.isDone)
                                    HStack(spacing: 6) {
                                        InfoTag(Display.minutes(task.duration), symbol: "timer", color: .tide, dense: true)
                                        if !task.isDone && model.dependencies.blocked(task) {
                                            InfoTag("Waiting", symbol: "link", color: .amber, dense: true)
                                        }
                                        if let date = task.day {
                                            if !Calendar.current.isDate(date, inSameDayAs: value.date) {
                                                InfoTag(date.formatted(.dateTime.month(.abbreviated).day()), symbol: "calendar", color: .mutedInk, dense: true)
                                            } else if let time = task.minute {
                                                InfoTag(Display.time(time), symbol: "clock", color: .brand, dense: true)
                                            }
                                        } else { InfoTag("Inbox", symbol: "tray", color: .mutedInk, dense: true) }
                                    }
                                }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain).help(task.title)
                            if model.enabled(.focus) && !task.isDone {
                                IconButton("Focus on " + task.title, "timer") { model.go(.focus, id: task.id) }
                            }
                        }.padding(.vertical, 10)
                        if task.id != value.priorities.last?.id { Divider().padding(.leading, 32) }
                    }
                }
            } else if tasks && value.missing == 0 && model.openTaskCount() > 0 {
                Text("Choose up to three open tasks. Their scheduled times stay the same.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                Button(value.plan.intention.isEmpty ? "Choose priorities" : "Edit briefing", action: edit)
                    .buttonStyle(.borderedProminent)
            } else if (tasks && value.missing == 0) || (!tasks && value.plan.intention.isEmpty) {
                if value.plan.intention.isEmpty {
                    Text(tasks ? "Add a task for this day or start with a short intention." : "Write one sentence about what matters most.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    if tasks {
                        Button("Add a task", systemImage: "plus") { model.newTask(day: value.date) }
                            .buttonStyle(.borderedProminent)
                    }
                    Button(value.plan.intention.isEmpty ? "Write an intention" : "Edit intention", action: edit)
                }
            }
            if tasks && value.missing > 0 {
                Button("Review unavailable tasks", systemImage: "questionmark.folder", action: edit)
                    .buttonStyle(.plain).foregroundStyle(.amber)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }
}
