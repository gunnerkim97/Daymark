import SwiftUI
import DaymarkCore

struct GoalCheckIn: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let progress: GoalProgress
    @State private var date: Date
    @State private var values = [UUID: String]()
    @State private var note = ""
    @State private var confidence: OutcomeGoal.CheckIn.Outlook?
    @State private var error: String?

    init(progress: GoalProgress) {
        self.progress = progress
        _date = State(initialValue: min(progress.today, progress.goal.end))
    }
    private var goal: OutcomeGoal { progress.goal }
    private var manual: [GoalProgress.Reading] { progress.readings.filter { $0.target.source == .value } }
    private var valid: Bool {
        let fields = values.values.filter { !$0.isEmpty }
        return (!fields.isEmpty || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || confidence != nil)
            && note.count <= 750 && fields.allSatisfy { (0...OutcomeGoal.limit).contains(Int($0) ?? -1) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("Check in").font(.title3.weight(.semibold))
                Spacer()
                DatePicker("Date", selection: $date, in: goal.start...max(goal.start, min(goal.end, progress.today)),
                           displayedComponents: .date).labelsHidden().fixedSize()
            }
            HStack(spacing: 14) {
                GoalGauge(progress: progress, size: 47)
                VStack(alignment: .leading, spacing: 4) {
                    Text(goal.title).font(.headline).lineLimit(2)
                    Text(progress.dayLabel).foregroundStyle(.mutedInk).font(.callout)
                }
                Spacer()
            }.panel(padding: 12)
            if !manual.isEmpty {
                Text("New readings").font(.headline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(manual) { item in
                            HStack {
                                Text(item.target.name).lineLimit(1).help(item.target.name)
                                Spacer()
                                let prior = item.events.last { $0.day <= date }?.amount ?? item.target.baseline
                                TextField(String(prior), text: Binding(get: { values[item.id] ?? "" }, set: { values[item.id] = $0 }))
                                    .frame(width: 102).multilineTextAlignment(.trailing).accessibilityLabel(item.target.name)
                                Text(item.target.label).foregroundStyle(.mutedInk).frame(width: 88, alignment: .leading)
                                    .lineLimit(1).help(item.target.label)
                            }.frame(height: 29)
                        }
                    }.padding(.horizontal, 2)
                }.frame(height: min(106, CGFloat(manual.count) * 37 - 7))
                Text("Enter totals. Leave a field empty to keep the previous value.").font(.caption).foregroundStyle(.mutedInk)
            }
            HStack {
                Text("Outlook").fontWeight(.medium)
                Spacer()
                Picker("Outlook", selection: $confidence) {
                    Text("Skip").tag(OutcomeGoal.CheckIn.Outlook?.none)
                    ForEach(OutcomeGoal.CheckIn.Outlook.allCases, id: \.self) { state in Text(state.title).tag(Optional(state)) }
                }.pickerStyle(.segmented).fixedSize().labelsHidden()
            }
            TextField("What changed? What needs attention?", text: $note, axis: .vertical)
                .lineLimit(2...3).textFieldStyle(.roundedBorder)
            HStack {
                if let error { Text(error).font(.caption).foregroundStyle(.coral).lineLimit(2) }
                else if !valid { Text("Add a reading, outlook or note.").font(.caption).foregroundStyle(.mutedInk) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.buttonStyle(.borderedProminent).keyboardShortcut("s").disabled(!valid)
            }
        }.padding(19).frame(width: 504).foregroundStyle(.ink).tint(.brand).background(.canvas)
    }

    private func save() {
        guard valid else { return }
        let readings = manual.compactMap { item in
            Int(values[item.id] ?? "").map { OutcomeGoal.CheckIn.Value(item.id, $0) }
        }
        do {
            let entry = OutcomeGoal.CheckIn(day: date, note: note, outlook: confidence, readings: readings)
            let updated = try goal.checkingIn(entry, now: model.now)
            if model.changeGoal(goal, to: updated, notice: "Check-in saved") { dismiss() }
            else { error = model.errorText ?? "Close this draft and review the latest readings." }
        } catch { self.error = error.localizedDescription }
    }
}

struct GoalEvidence: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let progress: GoalProgress
    let reading: GoalProgress.Reading
    private var target: OutcomeGoal.Target { reading.target }
    private var project: Project? {
        guard model.enabled(.projects), let id = target.projectID else { return nil }
        return model.item(Project.self, id: id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(target.name).font(.title3.weight(.semibold)).lineLimit(2)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 8) {
                InfoTag(target.source.title, symbol: target.source.symbol, color: target.source.color)
                if let name = project?.name { InfoTag(name, symbol: "folder", color: .tide).help(name) }
                if let tag = target.tag { InfoTag(tag, symbol: "number", color: .brand) }
            }
            if let issue = reading.issue {
                VStack(spacing: 12) {
                    Text(issue).font(.headline)
                    Text("Progress will return when the source is available.").foregroundStyle(.mutedInk)
                    Button("Module settings") { dismiss(); model.go(.settings, section: .modules) }
                }.padding(.vertical, 24).frame(maxWidth: .infinity).panel()
            } else {
                HStack(spacing: 15) {
                    Fact(label: "Baseline", value: "\(target.baseline)", symbol: "flag", color: .mutedInk)
                    Divider().frame(height: 35)
                    Fact(label: "Latest", value: "\(reading.current)", symbol: "chart.bar", color: target.source.color)
                    Divider().frame(height: 35)
                    Fact(label: "Target", value: "\(target.target) \(target.label)", symbol: "target", color: .iris)
                    Spacer(minLength: 0)
                }.panel()
                if reading.events.isEmpty {
                    EmptyPanel("No activity yet", symbol: target.source.symbol,
                               message: target.source == .value ? "Add a check-in with the first reading." : "No matching records during this period.")
                        .frame(maxWidth: .infinity).panel()
                } else {
                    Text("\(reading.events.count) records").font(.headline)
                    ScrollView {
                        LazyVStack(spacing: 7) {
                            ForEach(reading.events.reversed()) { entry in
                                evidenceRow(entry)
                            }
                        }
                    }.frame(height: min(218, CGFloat(reading.events.count) * 65))
                }
                action
            }
        }.padding(18).frame(width: 498).foregroundStyle(.ink).tint(.brand).background(.canvas)
    }

    @ViewBuilder private var action: some View {
        if !progress.goal.archived && progress.daysLeft > 0 {
            switch target.source {
            case .tasks:
                if model.enabled(.tasks) {
                    Button("Draft a matching task", systemImage: "plus") {
                        var task = WorkItem(title: "")
                        task.day = max(progress.goal.start, progress.today)
                        task.deadline = progress.goal.end
                        task.projectID = target.projectID
                        if let tag = target.tag { task.tags = [tag] }
                        dismiss()
                        model.modal = .task(task, isNew: true)
                    }.buttonStyle(.borderedProminent)
                }
            case .focus:
                Button("Open Focus", systemImage: "timer") { dismiss(); model.go(.focus) }
            case .habit:
                Button("Open habit", systemImage: "leaf") { dismiss(); model.go(.habits, id: target.habitID) }
            case .value: EmptyView()
            }
        }
    }
    @ViewBuilder private func evidenceRow(_ entry: GoalProgress.Event) -> some View {
        switch target.source {
        case .tasks:
            if model.enabled(.tasks), let task = model.item(WorkItem.self, id: entry.id) {
                Button { dismiss(); model.editTask(task) } label: {
                    row(entry, title: task.title, detail: "Done", opens: true)
                }.buttonStyle(.plain)
            }
        case .focus:
            if model.enabled(.focus), let work = model.item(FocusSession.self, id: entry.id) {
                let duration = "\(entry.amount / 60)m \(entry.amount % 60)s"
                if model.enabled(.tasks), let taskID = work.taskID, let task = model.item(WorkItem.self, id: taskID) {
                    Button { dismiss(); model.editTask(task) } label: {
                        row(entry, title: work.title, detail: duration, opens: true)
                    }.buttonStyle(.plain).help("Open linked task")
                } else { row(entry, title: work.title, detail: duration) }
            }
        case .habit:
            if model.enabled(.habits), let id = target.habitID, let habit = model.item(Habit.self, id: id) {
                Button { dismiss(); model.go(.habits, id: id, date: entry.day) } label: {
                    row(entry, title: habit.title, detail: "Met", opens: true)
                }.buttonStyle(.plain)
            }
        case .value:
            let log = progress.goal.checkIns.first { $0.id == entry.id }
            let title = (log?.note.isEmpty == false ? log?.note : nil) ?? "Check-in"
            row(entry, title: title, detail: "\(entry.amount) \(target.label)")
        }
    }
    private func row(_ entry: GoalProgress.Event, title: String, detail: String, opens: Bool = false) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).fontWeight(.medium).lineLimit(1).help(title)
                Text(entry.day, format: .dateTime.month().day().year()).font(.caption).foregroundStyle(.mutedInk)
            }
            Spacer()
            InfoTag(detail, color: target.source.color)
            if opens { Image(systemName: "chevron.right").foregroundStyle(.mutedInk).font(.caption) }
        }.panel(padding: 11).contentShape(Rectangle())
    }
}
