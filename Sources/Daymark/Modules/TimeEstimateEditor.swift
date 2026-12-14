import SwiftUI
import DaymarkCore

struct TimeEstimateEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: UUID?
    @State private var end: Date
    @State private var duration: String
    @State private var picking = false
    @State private var error: String?
    @FocusState private var editingMinutes: Bool
    let original: FocusSession?
    let saved: (FocusSession) -> Void

    init(taskID: UUID?, end: Date, original: FocusSession? = nil, saved: @escaping (FocusSession) -> Void = { _ in }) {
        self.original = original
        self.saved = saved
        _chosen = State(initialValue: taskID)
        _end = State(initialValue: original?.endedAt ?? Calendar.current.dateInterval(of: .minute, for: end)?.start ?? end)
        _duration = State(initialValue: original.map { String($0.accumulated / 60) } ?? "")
    }

    private var minutes: Int? {
        guard let number = Int(duration), (1...480).contains(number) else { return nil }
        return number
    }

    private var task: WorkItem? { chosen.flatMap { model.item(WorkItem.self, id: $0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(original == nil ? "Log time" : "Correct manual entry", systemImage: "clock")
                .font(.system(size: 18, weight: .semibold))
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    if let task {
                        Text(verbatim: task.title).fontWeight(.medium).lineLimit(2).help(task.title)
                        HStack {
                            if task.isDone { InfoTag("Completed", symbol: "checkmark", color: .good, dense: true) }
                            FocusTaskFacts(task: task)
                        }
                    } else {
                        Text(chosen == nil ? "Link this work to a task" : "Task unavailable").foregroundStyle(.mutedInk)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if original == nil {
                    Button(task == nil ? "Choose task" : "Change") { picking = true }
                        .fixedSize().popover(isPresented: $picking) {
                            FocusTaskPicker(selected: chosen, includeCompleted: true) { id in
                                chosen = id
                                picking = false
                                editingMinutes = true
                            }
                        }
                }
            }.panel(padding: 13)
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 12) {
                GridRow {
                    Text("Ended")
                    DatePicker("Work ended", selection: $end, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                        .datePickerStyle(.field).labelsHidden()
                }
                GridRow {
                    Text("Duration")
                    HStack(spacing: 8) {
                        TextField("1–480", text: $duration).frame(width: 68).monospacedDigit()
                            .focused($editingMinutes).accessibilityLabel("Minutes worked")
                        Text("minutes")
                        ForEach([15, 30, 60], id: \.self) { amount in
                            Button(Display.minutes(amount)) { duration = String(amount) }.controlSize(.small)
                                .help("Set duration to \(amount) minutes")
                        }
                    }
                }
            }
            if let minutes {
                let start = end.addingTimeInterval(-Double(minutes * 60))
                HStack(spacing: 10) {
                    Label(stamp(start), systemImage: "clock")
                    Image(systemName: "arrow.right").imageScale(.small)
                    Text(stamp(end))
                }.font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(.tide)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !duration.isEmpty {
                Text("Enter between 1 and 480 whole minutes.").foregroundStyle(.amber)
            }
            Text("Record one continuous work session. Leave out breaks and time already on a timer. This keeps your estimate and task status unchanged.")
                .foregroundStyle(.mutedInk).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(original == nil ? "Log time" : "Save changes", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!valid)
            }
        }.frame(width: 447, alignment: .leading).padding(22).foregroundStyle(.ink)
            .onAppear { editingMinutes = chosen != nil }
            .onChange(of: chosen) { error = nil }
            .onChange(of: end) { error = nil }
            .onChange(of: duration) { error = nil }
    }

    private var valid: Bool {
        guard model.enabled(.tasks), model.enabled(.focus), model.enabled(.review), task != nil,
              let minutes else { return false }
        return original?.endedAt != end || original?.accumulated != minutes * 60
    }

    private func stamp(_ value: Date) -> String {
        value.formatted(date: .abbreviated, time: .shortened) + " " + (TimeZone.current.abbreviation(for: value) ?? TimeZone.current.identifier)
    }

    private func save() {
        guard valid, let chosen, let minutes else { return }
        do {
            let service = TimeEstimateLog(database: model.db)
            let change: TimeEstimateLog.Change
            if let original {
                change = try service.correct(original, minutes: minutes, endedAt: end)
            } else {
                change = try service.add(taskID: chosen, minutes: minutes, endedAt: end)
            }
            model.reload()
            saved(change.session)
            dismiss()
            model.toast(original == nil ? "Time logged" : "Time corrected") { [weak model] in
                model?.write { try TimeEstimateLog(database: $0).undo(change) }
            }
        } catch {
            model.reload()
            self.error = error.localizedDescription
        }
    }
}
