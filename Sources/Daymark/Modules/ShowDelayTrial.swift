import SwiftUI
import DaymarkCore

/// Try the same cut calculation before an event. This sheet has no workspace
/// writer and the result is deliberately not a live recovery proposal.
struct ShowDelayTrial: View {
    @Environment(\.dismiss) private var dismiss
    let schedule: ShowSchedule
    @State private var cueID: UUID
    @State private var minutes: Int
    @State private var protected = Set<UUID>()

    init(schedule: ShowSchedule, cue: UUID? = nil, minutes: Int = 5) {
        self.schedule = schedule
        _cueID = State(initialValue: cue ?? schedule.rows[0].id)
        _minutes = State(initialValue: minutes)
    }

    var body: some View {
        let result = try? ShowDelay(schedule: schedule, cueID: cueID, seconds: minutes * 60, protecting: protected)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Test a delay").font(.title2).fontWeight(.semibold)
                Spacer()
                InfoTag("Preview only", symbol: "slider.horizontal.3", color: .showInk)
            }
            Picker("Cue", selection: $cueID) {
                ForEach(Array(schedule.rows.enumerated()), id: \.element.id) { index, beat in
                    Text("\(index + 1)   \(beat.cue.title)").lineLimit(1).tag(beat.id)
                }
            }.onChange(of: cueID) { protected.removeAll() }
                .help(result?.cue.title ?? "Select the cue that runs long")
            HStack(spacing: 12) {
                Text("Overrun")
                Slider(value: Binding(get: { Double(minutes) }, set: { minutes = Int($0.rounded()) }),
                       in: 0...60, step: 1)
                    .accessibilityLabel("Extra minutes").accessibilityValue("\(minutes) minutes")
                Stepper("\(minutes) min", value: $minutes, in: 0...60).fixedSize()
                    .monospacedDigit().accessibilityLabel("Adjust overrun")
            }
            if let result {
                if let before = result.deadline, let after = result.adjusted, let allowance = result.allowance {
                    ShowCutOutcome(before: before, after: after, start: schedule.start, saved: result.saved)
                    if allowance >= 0 {
                        Text("This cue can run up to \(ShowText.duration(allowance)) over with the allowed cuts.")
                            .font(.callout).foregroundStyle(.mutedInk).monospacedDigit()
                    } else {
                        Text("Even without an overrun, the plan falls short by \(ShowText.duration(allowance)).")
                            .font(.callout).foregroundStyle(.coral).monospacedDigit()
                    }
                    if !result.changes.isEmpty {
                        ShowCutTable(changes: result.changes, protected: $protected, onChange: {})
                    } else {
                        Text("No flexible cues before this deadline.").foregroundStyle(.mutedInk)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 9) {
                        Label("Finish \(ShowText.time(result.end, from: schedule.start))", systemImage: "flag")
                            .font(.headline).foregroundStyle(.showInk)
                        Text("There’s no later fixed time. Set a fixed start or finish in the order to see possible cuts.")
                            .fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading).panel()
                }
            } else {
                Text("Choose a cue to see how a delay would affect the plan.").foregroundStyle(.mutedInk)
            }
            Divider()
            HStack {
                Text("This leaves the plan and operator clock untouched.").font(.callout).foregroundStyle(.mutedInk)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 540).background(.canvas)
            .onExitCommand { dismiss() }
    }
}
