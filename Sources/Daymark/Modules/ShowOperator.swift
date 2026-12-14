import SwiftUI
import DaymarkCore

struct ShowControls: View {
    @EnvironmentObject private var model: Workspace
    let live: ShowLive
    let next: ShowTimeline.Slot?
    var mini = false
    @State private var early: ShowLive?
    @State private var error: String?

    var body: some View {
        HStack(spacing: mini ? 8 : 10) {
            let held = live.heldAt != nil
            Button(held ? "Resume" : "Hold", systemImage: held ? "play.fill" : "pause.fill") {
                attempt { try model.holdShow(live) }
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .help(held ? "Resume the cue countdown (⇧⌘P)" : "Pause the countdown. Deadlines keep running (⇧⌘P)")
            Button {
                if let fixed = next?.beat.fixedAt, model.showNow < fixed {
                    early = live
                } else { attempt { try model.advanceShow(live) } }
            } label: {
                Label(next == nil ? "Finish" : "Go", systemImage: next == nil ? "checkmark" : "forward.end.fill")
                    .font(.system(size: mini ? 12.5 : 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, mini ? 12 : 16)
                    .frame(minWidth: mini ? 70 : 88, minHeight: mini ? 24 : 30)
                    .background(Color.adaptive(0x385FDB, 0x365BCC), in: Capsule())
                    .contentShape(Capsule())
            }
            .keyboardShortcut(.return, modifiers: .command)
            .buttonStyle(.plain)
            .help(next.map { "Start \($0.beat.cue.title) now (⌘Return)" } ?? "End and save this run (⌘Return)")
        }
        // Install shortcuts against this reviewed version, including when
        // Undo goes back to a cue with the same ID in a single clock tick.
        .id(live.revision)
        .controlSize(mini ? .regular : .large).fixedSize()
        .disabled(!model.enabled(.show))
        .confirmationDialog("Start before the fixed time?", isPresented: Binding(
            get: { early != nil }, set: { if !$0 { early = nil } }
        ), presenting: early) { saved in
            Button("Start early") { attempt { try model.advanceShow(saved) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            if let fixed = next?.beat.fixedAt, let next {
                Text("“\(next.beat.cue.title)” is fixed at \(ShowText.time(fixed)). Starting now records the earlier time.")
            }
        }
        .alert("Check the current cue", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }

    private func attempt(_ action: () throws -> Void) {
        guard model.enabled(.show) else { return }
        if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
        do { try action() }
        catch { model.reload(); self.error = error.localizedDescription }
    }
}

struct ShowOperator: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.narrowPage) private var narrow
    let live: ShowLive
    let timeline: ShowTimeline
    let choose: (UUID) -> Void
    let recover: (ShowRecovery) -> Void

    var body: some View {
        let beat = live.current
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center, spacing: narrow ? 12 : 24) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        ShowStatus(live: live)
                        if live.heldAt != nil && live.run.rehearsal {
                            Text("Rehearsal").foregroundStyle(.tide)
                        }
                        Text("Cue \(live.index + 1) of \(live.run.schedule.rows.count)")
                            .foregroundStyle(.mutedInk).monospacedDigit()
                    }.font(.system(size: 12, weight: .medium))
                    Text(beat.cue.title)
                        .font(.system(size: narrow ? 21 : 25, weight: .semibold))
                        .lineLimit(2).help(beat.cue.title)
                    if !beat.cue.speaker.isEmpty {
                        Label(beat.cue.speaker, systemImage: "person").lineLimit(1)
                            .foregroundStyle(.mutedInk).help(beat.cue.speaker)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                ShowCounter(remaining: timeline.remaining ?? 0).frame(maxWidth: narrow ? 162 : 196, alignment: .trailing)
                if !narrow { ShowControls(live: live, next: timeline.next) }
            }
            if !beat.cue.direction.isEmpty {
                Label(beat.cue.direction, systemImage: "text.bubble")
                    .foregroundStyle(.mutedInk).lineLimit(2).help(beat.cue.direction)
            }
            HStack(spacing: 12) {
                if let next = timeline.next {
                    Button { choose(next.id) } label: {
                        HStack(spacing: 8) {
                            Text("Next").foregroundStyle(.mutedInk)
                            Text(next.beat.cue.title).fontWeight(.medium).lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.mutedInk)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Inspect \(next.beat.cue.title)")
                } else { Text("Last cue").foregroundStyle(.mutedInk) }
                Spacer(minLength: 4)
                if narrow { ShowControls(live: live, next: timeline.next) }
                else {
                    HStack(spacing: 14) {
                        Label(ShowText.time(model.showNow, precise: true), systemImage: "clock")
                            .accessibilityLabel("Current time \(ShowText.time(model.showNow, precise: true))")
                        if timeline.deadline?.cueID != nil {
                            Label("Finish \(ShowText.time(timeline.end, from: live.run.schedule.start))", systemImage: "flag")
                                .help("Expected finish at the current pace")
                        }
                    }.foregroundStyle(.mutedInk).font(.callout).monospacedDigit().fixedSize()
                }
            }
            Divider()
            if let deadline = timeline.deadline {
                ShowDeadline(deadline: deadline, start: live.run.schedule.start, choose: choose) {
                    if deadline.late > 0 {
                        Button("Review cuts…", systemImage: "scissors") {
                            if let proposal = ShowRecovery(live: live, at: model.showNow) { recover(proposal) }
                        }.keyboardShortcut("c", modifiers: [.command, .shift])
                            .help("Review changes for this run only (⇧⌘C)")
                    }
                }
            } else {
                HStack {
                    Label("Expected finish", systemImage: "flag").foregroundStyle(.mutedInk)
                    Spacer()
                    Text(ShowText.time(timeline.end, from: live.run.schedule.start)).monospacedDigit().fontWeight(.medium)
                }
            }
        }.panel()
    }
}

struct ShowDeadline<Action: View>: View {
    @Environment(\.narrowPage) private var narrow
    let deadline: ShowTimeline.Deadline
    let start: Date
    let choose: (UUID) -> Void
    @ViewBuilder var action: () -> Action

    var body: some View {
        let target = ShowText.time(deadline.time, from: start)
        let arrival = ShowText.time(deadline.arrival, from: start)
        HStack(spacing: narrow ? 10 : 16) {
            VStack(alignment: .leading, spacing: 5) {
                if let id = deadline.cueID {
                    Button { choose(id) } label: {
                        Label(deadline.title, systemImage: "lock.fill")
                            .lineLimit(1).fontWeight(.semibold).foregroundStyle(.iris)
                    }.buttonStyle(.plain).help("Open the fixed cue\n" + deadline.title)
                } else {
                    Label("Finish by \(target)", systemImage: "flag.fill").fontWeight(.semibold).foregroundStyle(.iris)
                }
                HStack(spacing: 9) {
                    if deadline.cueID != nil { Text("Fixed \(target)").fixedSize() }
                    if deadline.cueID == nil || deadline.late > 0 {
                        Text("Expected \(arrival)").lineLimit(1).minimumScaleFactor(0.78)
                    }
                }.font(.system(size: 12)).foregroundStyle(.mutedInk).monospacedDigit()
            }.frame(maxWidth: .infinity, alignment: .leading)
            InfoTag(ShowText.difference(deadline.difference),
                    symbol: deadline.late > 0 ? "clock.badge.exclamationmark" : "checkmark",
                    color: deadline.late > 0 ? .coral : .good).monospacedDigit().fixedSize()
            action().fixedSize()
        }
    }
}

struct ShowOverview: View {
    @Environment(\.narrowPage) private var narrow
    let order: ShowOrder
    let schedule: ShowSchedule
    let timeline: ShowTimeline
    let choose: (UUID) -> Void
    let trial: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if order.needsReview {
                Label("Draft for review. Check the cues and fixed times before starting.", systemImage: "doc.text.magnifyingglass")
                    .foregroundStyle(.amber)
            }
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(ShowText.date(schedule.start)).font(.callout).foregroundStyle(.mutedInk)
                    HStack(spacing: 7) {
                        Text(ShowText.time(schedule.start))
                        Image(systemName: "arrow.right").font(.system(size: 15, weight: .medium)).foregroundStyle(.mutedInk)
                        Text(ShowText.time(timeline.end, from: schedule.start))
                    }
                    .font(.system(size: narrow ? 21 : 26, weight: .semibold, design: .rounded)).monospacedDigit()
                }.fixedSize()
                Spacer(minLength: 0)
                HStack(spacing: narrow ? 12 : 26) {
                    Fact(label: "Cue time", value: ShowText.duration(schedule.planned), symbol: "timer")
                    Fact(label: "Flexible", value: ShowText.duration(schedule.flexible), symbol: "scissors", color: .showInk)
                    if !narrow {
                        if let finish = schedule.finish {
                            Fact(label: "Finish by", value: ShowText.time(finish, from: schedule.start), symbol: "flag", color: .iris)
                        } else {
                            Fact(label: "Fixed starts", value: "\(schedule.rows.filter { $0.fixedAt != nil }.count)",
                                 symbol: "lock", color: .iris)
                        }
                    }
                }.frame(maxWidth: narrow ? 230 : 400)
            }
            if let deadline = timeline.deadline {
                Divider()
                ShowDeadline(deadline: deadline, start: schedule.start, choose: choose) {
                    Button("Test a delay…", systemImage: "slider.horizontal.3", action: trial)
                        .help("Try a longer cue without changing this plan")
                }
            } else {
                Label("Set a fixed cue or finish time to see how much the plan can slip.", systemImage: "lock.open")
                    .font(.callout).foregroundStyle(.mutedInk)
            }
        }.panel()
    }
}
