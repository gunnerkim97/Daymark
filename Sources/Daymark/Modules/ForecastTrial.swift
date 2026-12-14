import SwiftUI
import DaymarkCore

struct ForecastTrial: View {
    @EnvironmentObject private var model: Workspace
    let report: WorkloadForecast
    @Binding var minutes: Int
    @Binding var deadline: Date?
    let review: () -> Void
    @State private var issue: String?

    private var latest: Date {
        if let deadline, report.days.contains(where: { $0.id == deadline }) { return deadline }
        return report.days.last?.id ?? report.request.day
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("Can this fit?").font(.title3.bold())
                Spacer(minLength: 4)
                if !report.concerns.isEmpty {
                    let count = report.concerns.count
                    Button(action: review) {
                        HStack(spacing: 5) {
                            InfoTag("\(count) to review", symbol: "exclamationmark.triangle", color: .amber)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel(count == 1 ? "Review 1 task" : "Review \(count) tasks")
                        .help("Review timing issues. Tasks without a slot use no time in this estimate.")
                }
            }
            HStack {
                Text("Time needed")
                Spacer()
                Stepper(Display.minutes(minutes), value: $minutes, in: 1...1440, step: 5)
                    .fixedSize().monospacedDigit().accessibilityLabel("Trial duration")
            }
            FocusPresets(choices: [30, 60, 90, 120], value: $minutes)
            HStack {
                Text("Finish by")
                Spacer()
                Picker("Finish by", selection: Binding(get: { latest }, set: { deadline = $0 })) {
                    ForEach(report.days) { day in
                        Text(day.id, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day()).tag(day.id)
                    }
                }.labelsHidden().fixedSize()
            }
            if let result = try? report.trial(minutes: minutes, through: latest) {
                answer(result)
                if let issue {
                    Text(issue).font(.callout).foregroundStyle(.coral)
                }
                if !report.concerns.isEmpty {
                    Text("Tasks without a slot use no time in this estimate.")
                        .foregroundStyle(.mutedInk).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .onChange(of: minutes) { issue = nil }.onChange(of: deadline) { issue = nil }
    }

    private func answer(_ trial: WorkloadForecast.Trial) -> some View {
        let available = trial.first != nil
        return VStack(alignment: .leading, spacing: 10) {
            if let slot = trial.first {
                InfoTag("First opening", symbol: "checkmark", color: .good)
                Text(slot.day, format: .dateTime.weekday(.wide).month(.abbreviated).day()).font(.headline)
                HStack(spacing: 7) {
                    Text("\(Display.time(slot.minute)) – \(Display.time(slot.minute + minutes))")
                        .font(.system(size: 22, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                    if model.enabled(.tasks) {
                        Button("Draft task", systemImage: "square.and.pencil") { draft(slot, trial: trial) }
                            .buttonStyle(.borderedProminent).fixedSize()
                            .help("Open this time and deadline in a new task. Review before saving.")
                    }
                }
            } else {
                InfoTag("No single opening", symbol: "clock", color: .amber)
                Text(trial.total >= minutes ? "There’s enough time in smaller gaps." : "There isn’t enough open time before this deadline.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Text("Longest slot")
                Spacer()
                Text(Display.minutes(trial.longest)).fontWeight(.semibold)
            }
            HStack {
                Text("Open through deadline")
                Spacer()
                Text(Display.minutes(trial.total)).fontWeight(.semibold)
            }
            if let slot = trial.later {
                let title = slot.day.formatted(.dateTime.month(.abbreviated).day())
                Button("Try \(title) instead") { deadline = slot.day }
                    .help("The first opening after the deadline starts at \(Display.time(slot.minute)).")
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background((available ? Color.good : .amber).opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }

    private func draft(_ opening: WorkloadForecast.Opening, trial: WorkloadForecast.Trial) {
        guard model.enabled(.forecast), model.enabled(.tasks), trial.minutes == minutes, trial.deadline == latest else { return }
        let before = model.revision
        model.tick()
        guard before == model.revision, report.request.now == model.now,
              model.calendarConnection.ready(for: opening.day) else {
            issue = "Availability changed. Check the updated opening."
            return
        }
        var draft = WorkItem(title: "")
        draft.day = opening.day
        draft.minute = opening.minute
        draft.duration = trial.minutes
        draft.deadline = trial.deadline
        model.modal = .task(draft, isNew: true)
    }
}
