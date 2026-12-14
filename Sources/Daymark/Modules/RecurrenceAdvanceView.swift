import SwiftUI
import DaymarkCore

struct RecurrenceAdvanceView: View {
    private enum Choice: String, CaseIterable {
        case next = "Next date", today = "Today or later", from = "On or after"
    }
    private struct Outcome: Sendable {
        let threshold: Date?
        var proposal: RecurrenceAdvance?
        var issue: String?
    }
    @Environment(\.dismiss) private var dismiss
    private let item: WorkItem
    private let today: Date
    private let back: () -> Void
    private let apply: (WorkItem) -> Void
    @State private var choice: Choice
    @State private var threshold: Date
    @State private var result: Outcome?

    init(item: WorkItem, now: Date, back: @escaping () -> Void, apply: @escaping (WorkItem) -> Void) {
        self.item = item
        self.today = Calendar.current.startOfDay(for: now)
        self.back = back
        self.apply = apply
        let date = item.day ?? today
        _choice = State(initialValue: date < today ? .today : .next)
        _threshold = State(initialValue: max(today, Planner().addingDays(1, to: date)))
    }

    private var target: Date? {
        switch choice {
        case .next: return nil
        case .today: return today
        case .from: return Calendar.current.startOfDay(for: threshold)
        }
    }

    var body: some View {
        let request = target
        let current = result?.threshold == request ? result : nil
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 9) {
                Image(systemName: "forward.end").font(.system(size: 17, weight: .medium)).foregroundStyle(.iris)
                Text("Skip ahead").font(.title2.bold())
                Spacer()
                InfoTag(item.repeatLabel, symbol: "repeat", color: .iris)
            }
            Text(item.title.isEmpty ? "New task" : item.title)
                .font(.system(size: 14, weight: .semibold)).lineLimit(2).help(item.title)
            HStack {
                Picker("Resume from", selection: $choice) {
                    ForEach(Choice.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                if choice == .from {
                    DatePicker("Earliest day", selection: $threshold, displayedComponents: .date).labelsHidden()
                }
            }
            if let proposal = current?.proposal {
                movement(proposal)
            } else if let issue = current?.issue {
                Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 104).panel()
            } else {
                ProgressView("Finding a date…").frame(maxWidth: .infinity, minHeight: 140)
            }
            Text("Keeps the open task, checklist progress and links. Skipped dates don’t count as completions. Save the task to confirm the move.")
                .foregroundStyle(.mutedInk).font(.callout).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                Button("Back", systemImage: "chevron.left", action: back)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use new date") {
                    guard let result, result.threshold == target, let proposal = result.proposal else { return }
                    apply(proposal.after)
                    dismiss()
                }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(current?.proposal == nil)
            }
        }.padding(22).frame(width: 524)
            .task(id: request) {
                // A long gap in a daily schedule can span thousands of dates.
                let snapshot = item
                let work = Task.detached(priority: .userInitiated) {
                    do { return Outcome(threshold: request, proposal: try RecurrenceAdvance(task: snapshot, onOrAfter: request)) }
                    catch { return Outcome(threshold: request, issue: error.localizedDescription) }
                }
                let output = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
                if !Task.isCancelled { result = output }
            }
    }

    private func movement(_ proposal: RecurrenceAdvance) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                dateCard(proposal.before, label: "Current", color: .mutedInk)
                Image(systemName: "arrow.right").foregroundStyle(.mutedInk)
                dateCard(proposal.after, label: "New date", color: .brand)
            }
            TagFlow(gap: 8) {
                InfoTag(proposal.skipped == 1 ? "1 date skipped" : "\(proposal.skipped) dates skipped",
                        symbol: "forward.end", color: .iris)
                if let remaining = proposal.after.recurrence?.remaining {
                    InfoTag(remaining == 1 ? "Last occurrence" : "\(remaining) remaining", symbol: "repeat", color: .tide)
                }
                if !item.steps.isEmpty {
                    InfoTag("\(item.steps.filter(\.isDone).count) of \(item.steps.count) checked",
                            symbol: "checklist", color: .good)
                }
            }
        }
    }

    private func dateCard(_ task: WorkItem, label: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(label).foregroundStyle(color)
                Spacer()
                if let minute = task.minute { Text(Display.time(minute)).monospacedDigit().foregroundStyle(.mutedInk) }
            }.font(.system(size: 12, weight: .medium))
            if let day = task.day {
                Text(day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()))
                    .font(.system(size: 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            if let deadline = task.deadline {
                InfoTag("Due " + deadline.formatted(.dateTime.month(.abbreviated).day().year()),
                        symbol: "flag.fill", color: .amber, dense: true)
            }
        }.frame(maxWidth: .infinity, minHeight: 76, alignment: .leading).panel(padding: 15)
            .accessibilityElement(children: .combine)
    }
}
