import SwiftUI
import DaymarkCore

struct GoalEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let original: OutcomeGoal?
    let saved: (UUID) -> Void
    @State private var title: String
    @State private var why: String
    @State private var first: Date
    @State private var end: Date
    @State private var metrics: [OutcomeGoal.Target]
    @State private var adding = false
    @State private var editing: OutcomeGoal.Target?
    @State private var message: String?
    @FocusState private var focus: Bool

    init(original: OutcomeGoal? = nil, saved: @escaping (UUID) -> Void = { _ in }) {
        self.original = original
        self.saved = saved
        let start = original?.start ?? Calendar.current.startOfDay(for: Date())
        _title = State(initialValue: original?.title ?? "")
        _why = State(initialValue: original?.why ?? "")
        _first = State(initialValue: start)
        _end = State(initialValue: original?.end ?? Planner().addingDays(89, to: start))
        _metrics = State(initialValue: original?.targets ?? [])
    }

    private var valid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !metrics.isEmpty && first <= end
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(original == nil ? "New goal" : "Edit goal").font(.title3.weight(.semibold))
                Spacer()
                if original == nil && title.isEmpty && metrics.isEmpty {
                    Menu("Try an example") {
                        Button("Publish a collection") { example(.value) }
                        if model.enabled(.tasks) { Button("Review twelve proofs") { example(.tasks) } }
                        if model.enabled(.focus) { Button("Write for ten hours") { example(.focus) } }
                    }.fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    Image(systemName: "target").font(.system(size: 21)).foregroundStyle(.iris)
                    TextField("What will you achieve?", text: $title).textFieldStyle(.plain)
                        .font(.system(size: 18, weight: .semibold)).focused($focus).accessibilityLabel("Outcome")
                }
                TextField("Why does this matter? (optional)", text: $why, axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...2)
            }.panel(padding: 13)
            HStack {
                DatePicker("From", selection: $first, displayedComponents: .date).fixedSize()
                    .disabled(original != nil).onChange(of: first) {
                        if end < first { end = Planner().addingDays(29, to: first) }
                    }
                Spacer()
                DatePicker("Through", selection: $end, displayedComponents: .date).fixedSize()
                Menu {
                    ForEach([7,30,60,90,180,365], id: \.self) { days in
                        Button("\(days) days") { end = Planner().addingDays(days-1, to: first) }
                    }
                } label: { Image(systemName: "calendar.badge.clock") }
                    .menuIndicator(.hidden).fixedSize().accessibilityLabel("Choose period")
            }
            Divider()
            HStack {
                Text("Measures").font(.headline)
                Text("\(metrics.count) / \(OutcomeGoal.maxTargets)").font(.caption).foregroundStyle(.mutedInk)
                Spacer()
                Button("Add measure", systemImage: "plus") { adding = true }
                    .disabled(metrics.count >= OutcomeGoal.maxTargets)
            }
            if metrics.isEmpty {
                VStack(spacing: 9) {
                    Text("How will you measure it?").font(.headline)
                    Text("Combine a number you track with work Daymark can count.")
                        .foregroundStyle(.mutedInk).font(.callout)
                }.frame(maxWidth: .infinity, minHeight: 132).panel(padding: 12)
            } else {
                let columns = GoalColumns(targets: metrics)
                let existing = Set(original?.targets.map(\.id) ?? [])
                let removable = metrics.contains { !existing.contains($0.id) }
                ScrollView {
                    VStack(spacing: 7) {
                        ForEach(metrics) { item in
                            HStack(spacing: 9) {
                                Button { editing = item } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: item.source.symbol).foregroundStyle(item.source.color).frame(width: 21)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(item.name).fontWeight(.medium).lineLimit(1)
                                            Text(item.source.title).font(.caption).foregroundStyle(.mutedInk)
                                        }
                                        Spacer()
                                        columns.value(item.baseline, for: item, separator: "→")
                                        Image(systemName: "pencil").foregroundStyle(.mutedInk)
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .help(item.name)
                                    .padding(.trailing, removable && existing.contains(item.id) ? 37 : 0)
                                if !existing.contains(item.id) {
                                    IconButton("Remove measure", "xmark") { metrics.removeAll { $0.id == item.id } }
                                }
                            }.panel(padding: 11)
                        }
                    }
                }.frame(height: 184)
            }
            Text(original == nil ? "Each measure has equal weight. Extra progress on one cannot cover a shortfall on another." :
                    "Changing a target recalculates the entire graph. Recorded values stay the same.")
                .font(.caption).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            HStack {
                if let message { Text(message).font(.caption).foregroundStyle(.coral).lineLimit(2).help(message) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(original == nil ? "Create goal" : "Save") { save() }
                    .buttonStyle(.borderedProminent).disabled(!valid).keyboardShortcut("s")
            }
        }.padding(18).frame(width: 526).foregroundStyle(.ink).background(.canvas).tint(.brand)
        .onAppear { focus = true }
        .sheet(isPresented: $adding) { GoalMeasureEditor { value in metrics.append(value) } }
        .sheet(item: $editing) { value in
            GoalMeasureEditor(original: value, fixed: original?.targets.contains(where: { $0.id == value.id }) == true) { replacement in
                if let i = metrics.firstIndex(where: { $0.id == value.id }) { metrics[i] = replacement }
            }
        }
    }

    private func save() {
        var goal = original ?? OutcomeGoal(title: title, why: why, start: first, end: end, targets: metrics)
        goal.end = Calendar.current.startOfDay(for: end)
        goal.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        goal.why = why.trimmingCharacters(in: .whitespacesAndNewlines)
        goal.targets = metrics
        do {
            try goal.validate()
            if model.changeGoal(original, to: goal, notice: original == nil ? "Goal created" : "Goal updated") {
                saved(goal.id)
                dismiss()
            } else { message = model.errorText ?? "Review the current goal before saving." }
        } catch { message = error.localizedDescription }
    }
    private func example(_ source: OutcomeGoal.Target.Source) {
        switch source {
        case .value:
            title = "Publish a collection"
            metrics = [.init(name: "Finished pieces", to: 8, unit: "pieces")]
        case .tasks:
            title = "Review twelve proofs"
            metrics = [.init(name: "Signed off", source: .tasks, to: 12, tag: "proof")]
        case .focus:
            title = "Write for ten hours"
            metrics = [.init(name: "Writing time", source: .focus, to: 600)]
        case .habit: break
        }
    }
}

struct GoalMeasureEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let original: OutcomeGoal.Target?
    let fixed: Bool
    let saved: (OutcomeGoal.Target) -> Void
    @State private var source: OutcomeGoal.Target.Source
    @State private var name: String
    @State private var baseline: String
    @State private var target: String
    @State private var unit: String
    @State private var project: UUID?
    @State private var tag: String
    @State private var habit: UUID?
    @State private var error: String?

    init(original: OutcomeGoal.Target? = nil, fixed: Bool = false, saved: @escaping (OutcomeGoal.Target) -> Void) {
        self.original = original
        self.fixed = fixed
        self.saved = saved
        _source = State(initialValue: original?.source ?? .value)
        _name = State(initialValue: original?.name ?? "")
        _baseline = State(initialValue: String(original?.baseline ?? 0))
        _target = State(initialValue: original.map { String($0.target) } ?? "")
        _unit = State(initialValue: original?.unit ?? "")
        _project = State(initialValue: original?.projectID)
        _tag = State(initialValue: original?.tag ?? "")
        _habit = State(initialValue: original?.habitID)
    }
    private var valid: Bool {
        guard let final = Int(target), let start = source == .value ? Int(baseline) : 0 else { return false }
        return start != final && (0...OutcomeGoal.limit).contains(start) && (0...OutcomeGoal.limit).contains(final) &&
            !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (source != .habit || habit != nil)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(original == nil ? "Add a measure" : "Edit measure").font(.title3.weight(.semibold))
            HStack {
                Image(systemName: source.symbol).foregroundStyle(source.color).font(.system(size: 18))
                TextField("What are you counting?", text: $name)
                    .textFieldStyle(.plain).font(.system(size: 16, weight: .medium))
            }.panel(padding: 13)
            Grid(alignment: .leading, horizontalSpacing: 15, verticalSpacing: 12) {
                GridRow {
                    Text("Measure")
                    Picker("Measure", selection: $source) {
                        ForEach(OutcomeGoal.Target.Source.allCases, id: \.self) { value in
                            Text(value.title).tag(value).disabled(!available(value))
                        }
                    }.labelsHidden().disabled(fixed)
                }
                if source == .value {
                    GridRow {
                        Text("Start at")
                        TextField("0", text: $baseline).disabled(fixed)
                    }
                    GridRow {
                        Text("Unit")
                        TextField("Readers, seconds, drafts…", text: $unit).disabled(fixed)
                    }
                }
                if (source == .focus || source == .tasks) && model.enabled(.projects) && model.enabled(.tasks) {
                    GridRow {
                        Text("Project")
                        Picker("Project", selection: $project) {
                            Text("All work").tag(UUID?.none)
                            ForEach(model.projects) { item in Text(item.name).tag(Optional(item.id)) }
                        }.labelsHidden().lineLimit(1).disabled(fixed)
                    }
                }
                if source == .tasks {
                    GridRow {
                        Text("Task tag")
                        TextField("Optional, without #", text: $tag).disabled(fixed)
                    }
                }
                if source == .habit {
                    GridRow {
                        Text("Habit")
                        Picker("Habit", selection: $habit) {
                            Text("Select habit").tag(UUID?.none)
                            if model.enabled(.habits) {
                                ForEach(model.items(Habit.self)) { item in Text(item.title).tag(Optional(item.id)) }
                            }
                        }.labelsHidden().disabled(fixed)
                    }
                }
                GridRow {
                    Text("Target")
                    TextField(source == .value ? "New value" : "How many?", text: $target)
                }
            }
            Text(hint).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true).font(.callout)
            HStack {
                if let error { Text(error).foregroundStyle(.coral).font(.caption) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(original == nil ? "Add" : "Done") { finish() }.disabled(!valid)
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }.padding(18).frame(width: 430).foregroundStyle(.ink).background(.canvas).tint(.brand)
    }
    private func available(_ source: OutcomeGoal.Target.Source) -> Bool {
        switch source {
        case .value: return true
        case .focus: return model.enabled(.focus)
        case .tasks: return model.enabled(.tasks)
        case .habit: return model.enabled(.habits) && !model.items(Habit.self).isEmpty
        }
    }
    private var hint: String {
        switch source {
        case .value: return "Check in with a new total. To track a decrease, enter a target below the starting value."
        case .focus: return "Counts minutes of finished work sessions during the goal period. Breaks are excluded."
        case .tasks: return "Each matching task counts once on the day you finish it. Reopening a task removes its contribution."
        case .habit: return "Counts one day each time you reach this habit’s daily target during the period."
        }
    }
    private func finish() {
        guard valid, let final = Int(target) else { return }
        var value = original ?? OutcomeGoal.Target(name: name, to: final)
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard label.count <= 90, unit.count <= 20 else { error = "Shorten the name or unit."; return }
        value.name = label
        value.target = final
        if !fixed {
            guard available(source) else { error = "Enable the source module."; return }
            value.source = source
            value.baseline = source == .value ? Int(baseline) ?? 0 : 0
            value.unit = source == .value ? unit.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            value.projectID = source == .focus || source == .tasks ? project : nil
            value.habitID = source == .habit ? habit : nil
            let normalized = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            if source == .tasks && (normalized.hasPrefix("#") || normalized.count > 64) {
                error = "Use a short tag without #."
                return
            }
            value.tag = source == .tasks && !normalized.isEmpty ? normalized : nil
        }
        saved(value)
        dismiss()
    }
}
