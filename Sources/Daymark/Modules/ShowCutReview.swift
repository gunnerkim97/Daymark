import SwiftUI
import DaymarkCore

struct ShowCutReview: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: Workspace
    @State private var preview: ShowRecovery
    @State private var strategy = ShowRecovery.Strategy.shared
    @State private var protected = Set<UUID>()
    @State private var error: String?

    init(preview: ShowRecovery) {
        _preview = State(initialValue: preview)
    }

    private var fresh: Bool { model.liveShow == preview.live }
    private var changes: [ShowRecovery.Change] { preview.changes.filter { $0.seconds > 0 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("Review cuts").font(.title2).fontWeight(.semibold)
                Spacer()
                InfoTag("This run only", symbol: "play.circle", color: .showInk)
            }
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                projection(at: model.showNow)
            }
            if !preview.changes.isEmpty {
                HStack {
                    Text("Where to cut").font(.headline)
                    Spacer()
                    Picker("Where to cut", selection: $strategy) {
                        Text("Proportional").tag(ShowRecovery.Strategy.shared)
                        Text("Earlier first").tag(ShowRecovery.Strategy.earlier)
                        Text("Later first").tag(ShowRecovery.Strategy.later)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 307)
                        .onChange(of: strategy) { refresh(preview.reviewedAt) }
                }
                .help("Proportional shares the cut according to each cue’s flexible time.")
                ShowCutTable(changes: preview.changes, protected: $protected) { refresh(preview.reviewedAt) }
                Text("Only checked cues after the current one can change. Each keeps at least its minimum.").font(.callout)
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            } else {
                Label("There’s no flexible time left before this deadline. The current cue and protected minimums stay intact.",
                      systemImage: "lock").foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            if !fresh {
                Text("The run changed. Close this review and check the current cue.").foregroundStyle(.coral)
            } else if let error { Text(error).foregroundStyle(.coral) }
            Divider()
            HStack {
                Button(preview.changes.isEmpty ? "Close" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if !preview.changes.isEmpty {
                    Button("Recalculate", systemImage: "arrow.clockwise") { refresh(model.showNow) }
                        .disabled(!fresh).help("Update these amounts for the current wall time")
                    Button("Apply cuts") {
                        do {
                            try model.applyShowRecovery(preview)
                            dismiss()
                        } catch { model.reload(); self.error = error.localizedDescription }
                    }.keyboardShortcut(.defaultAction).disabled(changes.isEmpty || !fresh || error != nil)
                }
            }
        }.padding(22).frame(width: 544).background(.canvas)
    }

    private func projection(at now: Date) -> some View {
        let deadline = preview.deadline
        let before = ShowTimeline(live: preview.live, at: now).deadlines.first { $0.index == deadline.index } ?? deadline
        let after = preview.preview(at: now).deadlines.first { $0.index == deadline.index } ?? deadline
        let start = preview.live.run.schedule.start
        return ShowCutOutcome(before: before, after: after, start: start, saved: preview.saved)
    }

    private func refresh(_ time: Date) {
        guard let value = ShowRecovery(live: preview.live, at: time, strategy: strategy, protecting: protected) else {
            error = "This deadline now fits without cuts."
            return
        }
        preview = value
        error = nil
    }
}

struct ShowStart: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let order: ShowOrder
    @State private var rehearsal = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("Start the first cue").font(.title2).fontWeight(.semibold)
            Picker("Run type", selection: $rehearsal) {
                Text("Live show").tag(false)
                Text("Rehearsal").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                forecast(at: model.showNow)
            }
            Text(rehearsal
                 ? "Fixed times move with the start of this rehearsal. You can reuse recorded durations afterward."
                 : "The first cue starts now. Fixed times stay on the original date, even during holds.")
                .fixedSize(horizontal: false, vertical: true)
            Label("Only Go advances a cue. Reaching zero won’t move on.", systemImage: "hand.raised")
                .foregroundStyle(.mutedInk).font(.callout).fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).foregroundStyle(.coral) }
            Divider()
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(rehearsal ? "Start rehearsal" : "Start live now") {
                    do {
                        try model.startShow(order, rehearsal: rehearsal)
                        dismiss()
                    } catch { model.reload(); self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(model.liveShow != nil || !model.enabled(.show))
            }
        }.padding(22).frame(width: 456).background(.canvas)
            .onAppear { rehearsal = !Calendar.current.isDate(order.plan.day, inSameDayAs: model.showNow) }
    }

    @ViewBuilder private func forecast(at time: Date) -> some View {
        if let schedule = try? order.plan.starting(rehearsal: rehearsal, at: time),
           let first = schedule.rows.first {
            let timeline = ShowTimeline(starting: schedule, at: time)
            VStack(alignment: .leading, spacing: 11) {
                Text(schedule.title).font(.callout).foregroundStyle(.mutedInk).lineLimit(1)
                HStack {
                    Text(first.cue.title).font(.title3).fontWeight(.semibold).lineLimit(2)
                    Spacer()
                    Text(ShowText.duration(first.target)).monospacedDigit().fontWeight(.medium)
                }
                Divider()
                HStack {
                    Text(rehearsal ? "Rehearsal start" : "Scheduled start").foregroundStyle(.mutedInk)
                    Spacer()
                    Text(schedule.start.formatted(date: .abbreviated, time: .shortened))
                }
                if let fixed = first.fixedAt, fixed > time {
                    Text("This starts the first cue before its fixed time of \(ShowText.time(fixed)).")
                        .font(.callout).foregroundStyle(.amber)
                }
                if let deadline = timeline.deadline {
                    HStack {
                        Label(deadline.title, systemImage: deadline.cueID == nil ? "flag.fill" : "lock.fill")
                            .lineLimit(1).foregroundStyle(.iris)
                        Text(ShowText.time(deadline.time, from: schedule.start)).monospacedDigit()
                        Spacer()
                        InfoTag(ShowText.difference(deadline.difference), color: deadline.late > 0 ? .coral : .good, dense: true)
                            .fixedSize()
                    }
                } else {
                    HStack {
                        Text("Expected finish").foregroundStyle(.mutedInk)
                        Spacer()
                        Text(ShowText.time(timeline.end, from: time)).monospacedDigit()
                    }
                }
            }.panel(padding: 15)
        }
    }
}

struct ShowCutOutcome: View {
    let before: ShowTimeline.Deadline
    let after: ShowTimeline.Deadline
    let start: Date
    let saved: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(before.title, systemImage: before.cueID == nil ? "flag.fill" : "lock.fill")
                    .font(.headline).foregroundStyle(.iris).lineLimit(1).help(before.title)
                Spacer()
                Text("Fixed \(ShowText.time(before.time, from: start))").foregroundStyle(.mutedInk).fixedSize()
            }
            HStack {
                Fact(label: "Without cuts", value: ShowText.time(before.arrival, from: start), symbol: "clock")
                Fact(label: "Time saved", value: ShowText.duration(saved), symbol: "scissors", color: .showInk)
                Fact(label: "After cuts", value: ShowText.time(after.arrival, from: start), symbol: "clock.badge.checkmark", color: after.late > 0 ? .coral : .good)
            }
            Divider()
            Label(after.late > 0 ? "Still \(ShowText.duration(after.late)) late" : before.late > 0 ? "Back on time" : ShowText.difference(after.difference),
                  systemImage: after.late > 0 ? "exclamationmark.triangle" : "checkmark.circle")
                .fontWeight(.semibold).monospacedDigit().foregroundStyle(after.late > 0 ? Color.coral : .good)
                .accessibilityValue("Time saved \(ShowText.duration(saved))")
        }.panel(padding: 15)
    }
}

struct ShowCutTable: View {
    let changes: [ShowRecovery.Change]
    @Binding var protected: Set<UUID>
    let onChange: () -> Void

    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 10) {
                Text("Allow cuts").frame(maxWidth: .infinity, alignment: .leading)
                Text("Now").frame(width: 70, alignment: .trailing)
                Text("Proposed").frame(width: 80, alignment: .trailing)
                Text("Save").frame(width: 70, alignment: .trailing)
            }.font(.callout).foregroundStyle(.mutedInk).padding(.horizontal, 12)
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(changes) { change in row(change) }
                }
            }
            .frame(height: min(136, CGFloat(changes.count) * 54))
            .background(.paper, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func row(_ change: ShowRecovery.Change) -> some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(
                get: { !protected.contains(change.id) },
                set: { allow in
                    if allow { protected.remove(change.id) } else { protected.insert(change.id) }
                    onChange()
                }
            )) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(change.beat.cue.title).lineLimit(1).fontWeight(.medium).help(change.beat.cue.title)
                    Text("Minimum \(ShowText.duration(change.beat.cue.minimum))").font(.caption).foregroundStyle(.mutedInk)
                }
            }.toggleStyle(.checkbox).frame(maxWidth: .infinity, alignment: .leading)
            Text(ShowText.duration(change.beat.target)).frame(width: 70, alignment: .trailing).foregroundStyle(.mutedInk)
            Text(ShowText.duration(change.revised)).frame(width: 80, alignment: .trailing).fontWeight(.semibold)
            Text(ShowText.duration(change.seconds)).frame(width: 70, alignment: .trailing)
                .foregroundStyle(change.seconds > 0 ? Color.showInk : .mutedInk)
        }.monospacedDigit().padding(.horizontal, 12).frame(height: 53)
    }
}
