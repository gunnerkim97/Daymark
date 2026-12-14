import DaymarkCore
import SwiftUI

enum BeforePanel: Identifiable {
    case editor(WorkItem?, BeforeTopic?)
    case confirm(BeforeTopic, BeforeAction)
    var id: String {
        switch self {
        case .editor(let task, let topic):
            "edit-" + (task?.id.uuidString ?? "") + (topic?.id.uuidString ?? "")
        case .confirm(let item, let action):
            action.rawValue + item.id.uuidString
        }
    }
}

enum BeforeScope: String, Identifiable, CaseIterable {
    case ready = "To check", week = "Next 7 days", reviewed = "Reviewed", rules = "Rules"
    var id: String { rawValue }
    var section: PageSection {
        switch self {
        case .ready: .main
        case .week: .beforeWeek
        case .reviewed: .beforeReviewed
        case .rules: .beforeRules
        }
    }
    init(_ section: PageSection) {
        switch section {
        case .beforeRules: self = .rules
        case .beforeWeek: self = .week
        case .beforeReviewed: self = .reviewed
        default: self = .ready
        }
    }
}

struct BeforePage: View {
    @EnvironmentObject private var model: Workspace
    @State private var panel: BeforePanel?

    var body: some View {
        Group {
            if !model.beforeEnabled {
                VStack(spacing: 15) {
                    EmptyPanel("Tasks is turned off", symbol: "checklist",
                               message: "Enable Tasks to review your saved checks.").frame(height: 115)
                    Button("Open Settings") { model.go(.settings) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let target = model.location.section == .beforeRules ? nil : model.selection
                BeforeLive(taskID: target) { board in
                    if let id = model.selection {
                        if model.location.section == .beforeRules {
                            if let topic = board.topic(id) {
                                BeforeRulePage(topic: topic, panel: $panel)
                            } else {
                                missing("Rule unavailable")
                            }
                        } else if let task = model.item(WorkItem.self, id: id), !task.isDone,
                                  task.projectID == nil || model.enabled(.projects) {
                            BeforeTaskPage(task: task, job: board.job(id), panel: $panel)
                        } else {
                            missing("Task unavailable")
                        }
                    } else if board.topics.isEmpty {
                        BeforeStarter(panel: $panel)
                    } else {
                        BeforeList(board: board, panel: $panel)
                    }
                }
            }
        }
        .onChange(of: model.pageVisit, initial: true) { _, visit in
            guard visit.location.page == .before, model.beforeEnabled, visit.location.section == .beforeNew else { return }
            model.location.section = .main
            let selected = visit.location.id.flatMap { model.item(WorkItem.self, id: $0) }
            if selected?.isDone != true { panel = .editor(selected, nil) }
        }
        .onChange(of: model.beforeEnabled) { if !model.beforeEnabled { panel = nil } }
        .sheet(item: $panel) { target in
            switch target {
            case .editor(let task, let active):
                BeforeEditor(task: task, topic: active).environmentObject(model)
            case .confirm(let topic, let mode):
                BeforeConfirmation(topic: topic, action: mode).environmentObject(model)
            }
        }
    }

    private func missing(_ title: String) -> some View {
        VStack(spacing: 12) {
            EmptyPanel(title, symbol: "checkmark.shield",
                       message: "The work may be complete, unavailable or turned off.").frame(height: 128)
            Button("View checks") { model.go(.before) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct BeforeStarter: View {
    @EnvironmentObject private var model: Workspace
    @Binding var panel: BeforePanel?

    var body: some View {
        let open = model.tasks.contains { !$0.isDone && ($0.projectID == nil || model.enabled(.projects)) }
        PageScroll {
            VStack(alignment: .leading, spacing: 17) {
                Image(systemName: "checkmark.shield").font(.system(size: 31, weight: .medium))
                    .foregroundStyle(.beforeInk).padding(13)
                    .background(Color.beforeInk.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
                Text("What should you check next time?").font(.system(size: 23, weight: .semibold)).tracking(-0.5)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Choose one task or a project and tag. Daymark can remind you as you open Focus or prepare an agent request.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Example").font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
                    TagFlow {
                        InfoTag("Focus", symbol: "timer", color: .iris)
                        InfoTag("Gallery", symbol: "folder", color: .mutedInk)
                        InfoTag("#print", color: .beforeInk)
                    }
                    Text("Check the spine on a folded sample.").font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 16)
                Button(open ? "New check" : "Create a task", systemImage: "plus") {
                    if open { panel = .editor(nil, nil) }
                    else { model.modal = .capture }
                }.buttonStyle(.borderedProminent).controlSize(.large)
                Label("Checks stay out of your prompts.", systemImage: "lock")
                    .font(.callout).foregroundStyle(.mutedInk)
            }.frame(maxWidth: 490).frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
    }
}

private struct BeforeList: View {
    @EnvironmentObject private var model: Workspace
    let board: BeforeBoard
    @Binding var panel: BeforePanel?
    @State private var query = ""
    @State private var retired = false

    private var scope: BeforeScope { .init(model.location.section) }
    private var week: [BeforeBoard.Day] { board.week(from: model.now) }
    private var day: BeforeBoard.Day? {
        guard let target = model.selectedDate else { return week.first }
        return week.first { Calendar.current.isDate($0.date, inSameDayAs: target) } ?? week.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            ModuleToolbar {
                Picker("Check list", selection: Binding(get: { scope }, set: { next in
                    model.location.section = next.section
                    model.location.date = nil
                    query = ""
                })) {
                    ForEach(BeforeScope.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 335)
                Spacer(minLength: 4)
                Button("New check", systemImage: "plus") { panel = .editor(nil, nil) }
                    .buttonStyle(.borderedProminent)
            }
            PageScroll {
                VStack(alignment: .leading, spacing: 14) {
                    switch scope {
                    case .rules:
                        rules
                    case .week:
                        if let day {
                            VStack(alignment: .leading, spacing: 10) {
                                BeforeWeekChart(days: week, selected: day.date) { date in
                                    query = ""
                                    model.location.date = date
                                }
                                Text("Tasks that still need a check, by planned day and deadline.")
                                    .font(.callout).foregroundStyle(.mutedInk)
                                    .fixedSize(horizontal: false, vertical: true)
                            }.panel(padding: 13)
                            HStack {
                                Text(day.date, format: .dateTime.weekday(.wide).month(.wide).day()).font(.headline)
                                Spacer()
                                Text(day.jobs.count == 1 ? "1 task" : "\(day.jobs.count) tasks")
                                    .monospacedDigit().foregroundStyle(.mutedInk)
                            }.padding(.horizontal, 3)
                            jobs(day.jobs)
                        }
                    case .ready:
                        counts
                        jobs(board.pending)
                    case .reviewed:
                        Text("Checked, skipped or retired on an open task. Choose a task to bring a check back.")
                            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                        jobs(board.jobs.filter { $0.matches.contains(where: { $0.decision != nil }) })
                    }
                }.padding(.bottom, 15)
            }
        }
    }

    private var counts: some View {
        HStack(spacing: 11) {
            count(board.today.count, "Tasks today", .beforeInk) {
                model.go(.before, date: Calendar.current.startOfDay(for: model.now), section: .beforeWeek)
            }
            Divider()
            count(board.pending.count, "Tasks to check", .iris) { query = "" }
            Divider()
            count(board.topics.count, "Saved rules", .tide) {
                retired = false
                model.go(.before, section: .beforeRules)
            }
        }.fixedSize(horizontal: false, vertical: true).panel()
    }

    private func count(_ value: Int, _ title: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(value.formatted()).font(.system(size: 24, weight: .semibold, design: .rounded))
                    .foregroundStyle(color).monospacedDigit()
                Text(title).font(.callout.weight(.medium)).foregroundStyle(.mutedInk).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private func jobs(_ input: [BeforeBoard.Job]) -> some View {
        let filtered = input.filter { row in
            query.isEmpty || row.task.title.localizedStandardContains(query)
                || row.projectName?.localizedStandardContains(query) == true
        }
        if input.count > 7 || !query.isEmpty {
            TextField("Find task or project", text: $query).textFieldStyle(.roundedBorder)
        }
        if filtered.isEmpty {
            if !query.isEmpty {
                Button("Clear search") { query = "" }
            } else {
                EmptyPanel(scope == .reviewed ? "No reviews yet" : "No checks here",
                           symbol: "checkmark.shield",
                           message: scope == .reviewed ? "Your choices for open tasks will appear here." :
                           "Review saved rules to see when a check will appear.")
                    .frame(minHeight: 128)
                Button("View rules") { model.go(.before, section: .beforeRules) }
            }
        } else {
            BeforeTaskRows(jobs: filtered, reviewed: scope == .reviewed)
        }
    }

    @ViewBuilder private var rules: some View {
        HStack {
            Text("Rules").font(.headline)
            Spacer()
            Toggle("Retired only", isOn: $retired).toggleStyle(.checkbox)
        }
        let rows = board.topics.filter { !retired || $0.rule.retired }
        if rows.isEmpty {
            EmptyPanel("No retired rules", symbol: "archivebox", message: "Turn off Retired only to see current checks.")
                .frame(minHeight: 135)
        } else {
            LazyVStack(spacing: 9) {
                ForEach(rows) { topic in
                    Button { model.go(.before, id: topic.id, section: .beforeRules) } label: {
                        HStack(spacing: 11) {
                            VStack(alignment: .leading, spacing: 7) {
                                Text(verbatim: topic.text ?? (topic.rule.retired ? "Retired Memory check" : "Check unavailable"))
                                    .font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                                if let problem = topic.problem {
                                    Text(problem).font(.callout).foregroundStyle(.mutedInk)
                                        .lineLimit(2).multilineTextAlignment(.leading)
                                } else {
                                    BeforeCause(rule: topic.rule, project: topic.projectName)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            if topic.rule.retired {
                                InfoTag("Retired", color: .mutedInk, dense: true)
                            } else if topic.problem != nil {
                                InfoTag("Review", color: .amber, dense: true)
                            } else if topic.rule.shareCounts {
                                InfoTag("Shared totals", color: .tide, dense: true)
                            }
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(topic.active ? topic.matches.count.formatted() : "—")
                                    .font(.headline.monospacedDigit()).foregroundStyle(.beforeInk)
                                Text("Tasks").font(.caption).foregroundStyle(.mutedInk)
                            }.frame(width: 50, alignment: .trailing)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                        }.contentShape(Rectangle()).panel(padding: 14)
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

struct BeforeTaskRows: View {
    @EnvironmentObject private var model: Workspace
    let jobs: [BeforeBoard.Job]
    let reviewed: Bool

    var body: some View {
        let countLabel = reviewed ? "Reviewed" : "To check"
        HStack(spacing: 12) {
            Text("Task").frame(maxWidth: .infinity, alignment: .leading)
            Text("Focus").frame(width: 57, alignment: .trailing)
            Text("Agent").frame(width: 57, alignment: .trailing)
            Text(countLabel).frame(width: 69, alignment: .trailing)
            Color.clear.frame(width: 11, height: 1)
        }.font(.callout).foregroundStyle(.mutedInk).padding(.horizontal, 15)
        LazyVStack(spacing: 8) {
            ForEach(jobs) { job in
                let checks = reviewed ? job.matches.filter { $0.decision != nil } : job.pending
                Button {
                    model.go(.before, id: job.id, date: model.selectedDate, section: model.location.section)
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(verbatim: job.task.title).font(.headline).lineLimit(2)
                                .multilineTextAlignment(.leading).help(job.task.title)
                            HStack(spacing: 7) {
                                if job.today { InfoTag("Today", color: .beforeInk, dense: true) }
                                Text(verbatim: job.projectName ?? "No project")
                                    .font(.callout).lineLimit(1).foregroundStyle(.mutedInk)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(BeforeMoment.allCases) { moment in
                            let count = checks.lazy.filter { $0.rule.moment == moment }.count
                            Text(count == 0 ? "—" : count.formatted())
                                .foregroundStyle(count == 0 ? Color.mutedInk : moment.tint)
                                .frame(width: 57, alignment: .trailing)
                                .accessibilityLabel("\(count) \(moment.name) checks")
                        }
                        Text(checks.count.formatted()).fontWeight(.semibold)
                            .foregroundStyle(.beforeInk).frame(width: 69, alignment: .trailing)
                            .accessibilityLabel("\(checks.count) \(countLabel)")
                        Image(systemName: "chevron.right").font(.caption)
                            .foregroundStyle(.mutedInk).frame(width: 11)
                    }.monospacedDigit().contentShape(Rectangle()).panel(padding: 15)
                }.buttonStyle(.plain)
            }
        }
    }
}
