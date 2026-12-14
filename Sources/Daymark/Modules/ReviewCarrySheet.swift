import SwiftUI
import DaymarkCore

struct ReviewCarrySheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let tasks: [WorkItem]
    @State private var selected: Set<UUID>
    @State private var destination: Date
    @State private var warning: ReviewCarry?
    @State private var issue: String?

    init(tasks: [WorkItem], now: Date) {
        self.tasks = tasks
        let today = Calendar.current.startOfDay(for: now)
        let target = tasks.contains { $0.belongs(to: today) } ? Planner().addingDays(1, to: today) : today
        _destination = State(initialValue: target)
        _selected = State(initialValue: Set(tasks.map(\.id)))
    }

    private var currentPlan: ReviewCarry {
        ReviewCarry(tasks: tasks, selected: selected, destination: destination)
    }

    var body: some View {
        let plan = currentPlan
        let eligible = tasks.filter { ($0.day ?? .distantFuture) < plan.destination }
        let allSelected = eligible.count == plan.changes.count
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Carry work forward").font(.system(size: 18, weight: .semibold))
                Spacer()
                DatePicker("Move to", selection: $destination, in: Calendar.current.startOfDay(for: model.now)...,
                           displayedComponents: .date).datePickerStyle(.field)
            }
            Text("Moving clears start times and pauses reminders. Deadlines stay the same.")
                .font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Button(allSelected ? "Clear selection" : "Select all") {
                        selected = allSelected ? [] : Set(eligible.map(\.id))
                    }.buttonStyle(.plain).foregroundStyle(.brand).disabled(eligible.isEmpty)
                    Spacer()
                    Text("\(plan.changes.count) selected").monospacedDigit().foregroundStyle(.mutedInk)
                }
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(tasks) { row($0, plan: plan) }
                    }
                }.frame(height: min(210, max(74, CGFloat(tasks.count) * 47)))
            }.panel(padding: 13)
            HStack {
                Fact(label: "Estimated work", value: Display.minutes(plan.estimatedMinutes), symbol: "clock")
                Fact(label: "Start times cleared", value: "\(plan.timedCount)", symbol: "calendar")
                Fact(label: "Past deadline", value: "\(plan.late.count)", symbol: "flag", color: plan.late.isEmpty ? .mutedInk : .coral)
            }
            if let issue {
                Text(verbatim: issue).foregroundStyle(.coral).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true).help(issue)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(plan.late.isEmpty ? "Move tasks" : "Review deadlines…", action: submit)
                    .keyboardShortcut(.defaultAction).disabled(plan.changes.isEmpty || !model.enabled(.tasks))
            }
        }.padding(22).frame(width: 535).foregroundStyle(.ink)
        .alert("Move work past its deadline?", isPresented: Binding(get: { warning != nil }, set: { if !$0 { warning = nil } }),
               presenting: warning) { plan in
            Button("Cancel", role: .cancel) {}
            if plan.late.count < plan.changes.count {
                Button("Move only tasks within deadline") {
                    let safe = Set(plan.changes.map(\.id)).subtracting(plan.late)
                    apply(ReviewCarry(tasks: tasks, selected: safe, destination: plan.destination))
                }
            }
            Button("Move all selected", role: .destructive) { apply(plan, confirmingLate: true) }
        } message: { plan in
            let late = plan.changes.filter { plan.late.contains($0.id) }
            let names = late.prefix(3).map { String($0.before.title.prefix(85)) }.joined(separator: "\n")
            Text("Deadlines will stay the same.\n" + names + (late.count > 3 ? "\nAnd \(late.count - 3) more" : ""))
        }
    }

    private func row(_ task: WorkItem, plan: ReviewCarry) -> some View {
        let eligible = (task.day ?? .distantFuture) < plan.destination
        return Toggle(isOn: Binding(get: { eligible && selected.contains(task.id) }, set: { checked in
            if checked { selected.insert(task.id) } else { selected.remove(task.id) }
        })) {
            HStack(spacing: 9) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: task.title).fontWeight(.medium).lineLimit(1).help(task.title)
                    HStack(spacing: 9) {
                        if let day = task.day {
                            Text(day, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                        }
                        if let minute = task.minute { Label(Display.time(minute), systemImage: "clock") }
                    }.font(.system(size: 12)).monospacedDigit().foregroundStyle(.mutedInk)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if !eligible {
                    InfoTag("Already planned", color: .mutedInk, dense: true)
                } else if let deadline = task.deadline {
                    InfoTag("Due " + deadline.formatted(.dateTime.month().day()), symbol: "flag.fill",
                            color: plan.late.contains(task.id) ? .coral : .mutedInk, dense: true)
                }
                Text(Display.minutes(task.duration)).font(.system(size: 12)).monospacedDigit().frame(width: 66, alignment: .trailing)
            }.frame(minHeight: 40).contentShape(Rectangle())
        }.toggleStyle(.checkbox).disabled(!eligible).accessibilityHint(plan.late.contains(task.id) ? "After its deadline" : "")
    }

    // A retained Return action can capture an earlier preview. Read the
    // current selection and destination each time the user confirms.
    private func submit() {
        let latest = currentPlan
        guard !latest.changes.isEmpty else { return }
        if latest.late.isEmpty { apply(latest) }
        else { warning = latest }
    }

    private func apply(_ plan: ReviewCarry, confirmingLate: Bool = false) {
        guard model.enabled(.tasks) else { return }
        do {
            try plan.apply(to: model.db, confirmingLate: confirmingLate)
            model.reload()
            dismiss()
            let count = plan.changes.count
            let prefix = count == 1 ? "Moved 1 task to " : "Moved \(count) tasks to "
            model.toast(prefix + plan.destination.formatted(.dateTime.month().day())) { [weak model] in
                model?.write { try plan.undo(in: $0) }
            }
        } catch {
            issue = error.localizedDescription
            model.reload()
        }
    }
}
