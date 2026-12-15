import SwiftUI

struct PocketTimeReview: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dismiss) private var dismiss
    @State private var start: Int
    @State private var problem: String?
    let choice: PocketTimeChoice
    let booked: (Date) -> Void

    init(choice: PocketTimeChoice, booked: @escaping (Date) -> Void) {
        self.choice = choice
        self.booked = booked
        _start = State(initialValue: choice.opening.suggested)
    }

    private var end: Int { start + choice.task.duration }
    private var starts: ClosedRange<Int> { choice.opening.starts }

    var body: some View {
        Form {
            Section {
                TimeTaskLabel(task: choice.task, project: choice.project)
                LabeledContent("Date", value: choice.request.day.formatted(date: .abbreviated, time: .omitted))
                LabeledContent("Start", value: ScheduleStyle.time(start)).monospacedDigit()
                LabeledContent("End", value: ScheduleStyle.time(end)).monospacedDigit()
            }
            Section {
                openingBar
                if starts.lowerBound < starts.upperBound {
                    Slider(value: Binding(get: { Double(start) }, set: { start = Int($0.rounded()) }),
                           in: Double(starts.lowerBound)...Double(starts.upperBound), step: 1)
                        .accessibilityLabel("Start time").accessibilityValue(ScheduleStyle.time(start))
                    Stepper(value: $start, in: starts) {
                        Text("Adjust by a minute")
                    }
                    .accessibilityValue(ScheduleStyle.time(start))
                }
            } header: {
                Text(starts.lowerBound == starts.upperBound ? "Exact fit" : "Move within this opening")
            } footer: {
                if choice.request.gap > 0 {
                    Text("Leaves at least \(ScheduleStyle.duration(choice.request.gap)) between Daymark blocks.")
                }
            }
            Section {
                Button(action: schedule) {
                    Label("Schedule task", systemImage: "calendar.badge.plus")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("s", modifiers: .command)
                .accessibilityIdentifier("planner-confirm-time")
            } footer: {
                Text("Only this task’s day and time will change. Paired devices sharing tasks can receive the change.")
            }
        }
        .navigationTitle("Review time").navigationBarTitleDisplayMode(.inline)
        .alert("Review the latest openings", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("Back to openings") {
                store.attempt { try store.refresh() }
                dismiss()
            }
        } message: { Text(problem ?? "") }
    }

    private var openingBar: some View {
        let interval = choice.opening.interval
        let from = ScheduleStyle.time(interval.lowerBound)
        let through = ScheduleStyle.time(interval.upperBound)
        return VStack(spacing: 8) {
            GeometryReader { proxy in
                let unit = proxy.size.width / CGFloat(interval.count)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.15))
                    Capsule().fill(Color.accentColor)
                        .frame(width: max(2, unit * CGFloat(choice.task.duration)))
                        .offset(x: unit * CGFloat(start - interval.lowerBound))
                }.clipped()
            }.frame(height: 12)
            HStack {
                Text(from)
                Spacer()
                Text(through)
            }
            .monospacedDigit().font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Open from \(from) to \(through)")
    }

    private func schedule() {
        do {
            try store.reserveTime(choice, minute: start)
            booked(choice.request.day)
        } catch {
            problem = error.localizedDescription
        }
    }
}
