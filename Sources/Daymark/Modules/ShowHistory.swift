import SwiftUI
import DaymarkCore

struct ShowHistory: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.narrowPage) private var narrow
    let order: ShowOrder
    let id: UUID
    @State private var selected = Set<UUID>()
    @State private var holds = true
    @State private var deleting: ShowOrder?
    @State private var review: Adoption?

    private struct Adoption: Identifiable {
        let id = UUID()
        let before: ShowOrder
        let after: ShowOrder
    }

    private var editable: Bool {
        model.liveShow?.orderID != order.id && !order.needsReview
    }

    var body: some View {
        if let run = order.history.first(where: { $0.id == id }) {
            PageScroll {
                VStack(alignment: .leading, spacing: 14) {
                    header(run)
                    rows(run)
                }.padding(.bottom, 8)
            }
            .sheet(item: $review) { changes in
                ShowAdoptReview(before: changes.before, after: changes.after)
            }
            .confirmationDialog("Delete this recorded run?", isPresented: Binding(
                get: { deleting != nil }, set: { if !$0 { deleting = nil } }
            ), presenting: deleting) { snapshot in
                Button("Delete run", role: .destructive) {
                    do {
                        try model.editShow("Run removed") { try $0.remove(snapshot, runID: run.id) }
                        model.go(.show, id: order.id)
                    } catch { model.reload(); model.report(error) }
                }
            } message: { _ in
                Text("The saved running order and all other runs stay intact.")
            }
        } else {
            EmptyPanel("Run unavailable", symbol: "clock.arrow.circlepath", message: "Use the toolbar to return to the current order.")
        }
    }

    private func header(_ run: ShowRun) -> some View {
        let duration = run.schedule.rows.compactMap(\.actual).reduce(0, +)
        let planned = run.schedule.rows.filter { $0.ended != nil }.reduce(0) { $0 + $1.cue.seconds }
        let pause = run.schedule.rows.reduce(0) { $0 + $1.held }
        return VStack(alignment: .leading, spacing: 15) {
            HStack {
                Picker("Past runs", selection: Binding(get: { id }, set: {
                    model.go(.show, id: order.id, section: .showHistory($0))
                })) {
                    ForEach(order.history) { item in
                        Text(item.first.formatted(date: .abbreviated, time: .standard)).tag(item.id)
                    }
                }.labelsHidden().fixedSize().accessibilityLabel("Past runs")
                InfoTag(run.rehearsal ? "Rehearsal" : "Show", symbol: "play.fill", color: .showInk, dense: true)
                if !run.completed { InfoTag("Ended early", color: .amber, dense: true) }
                Spacer(minLength: 0)
                if editable { IconButton("Delete this run", "trash") { deleting = order } }
            }
            HStack {
                Fact(label: "Planned", value: ShowText.duration(planned), symbol: "timer")
                Fact(label: "Actual", value: ShowText.duration(duration), symbol: "clock", color: .showInk)
                Fact(label: "Difference", value: ShowText.delta(duration - planned), symbol: "plusminus",
                     color: duration > planned ? .coral : .good)
                Fact(label: "On hold", value: ShowText.duration(pause), symbol: "pause")
            }
            if let finish = run.schedule.finish, let last = run.last, run.completed {
                Divider()
                HStack {
                    Label("Finish by \(ShowText.time(finish, from: run.schedule.start))", systemImage: "flag")
                        .foregroundStyle(.mutedInk)
                    Spacer()
                    Text("Ended \(ShowText.time(last, from: run.schedule.start))")
                    InfoTag(ShowText.difference(Int(last.timeIntervalSince(finish))), color: last > finish ? .coral : .good)
                }.monospacedDigit()
            } else if !run.completed {
                Text("Totals cover the \(run.performed) completed cues only.").font(.callout).foregroundStyle(.mutedInk)
            }
        }.panel()
    }

    private func rows(_ run: ShowRun) -> some View {
        let beats = run.schedule.rows
        let scale = beats.reduce(1) { max($0, $1.cue.seconds, $1.actual ?? 0) }
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Actual vs. plan").font(.system(size: 15, weight: .semibold))
                Spacer()
                if editable {
                    if beats.contains(where: { $0.held > 0 }) {
                        Toggle("Include holds", isOn: $holds).toggleStyle(.checkbox)
                            .onChange(of: holds) { selected.removeAll() }
                            .help("Include time on hold in durations copied to the next plan")
                    }
                    Button("Use lengths…") {
                        do {
                            let after = try order.adopting(selected, from: run, includeHolds: holds)
                            review = Adoption(before: order, after: after)
                        } catch { model.report(error) }
                    }.disabled(selected.isEmpty)
                }
            }
            Text(editable ? "Select measured durations to review for your next plan. Bars include holds. The tick marks the original length."
                 : "Bars include holds. The tick marks the original length. Finish the active run to change this plan.")
                .foregroundStyle(.mutedInk).font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Text("Cue").frame(maxWidth: .infinity, alignment: .leading)
                Text("Plan").frame(width: 69, alignment: .trailing)
                if !narrow { Text("After cuts").frame(width: 75, alignment: .trailing) }
                Text("Actual").frame(width: 75, alignment: .trailing)
                Text("Difference").frame(width: 85, alignment: .trailing)
            }.font(.system(size: 11.5, weight: .medium)).foregroundStyle(.mutedInk)
            LazyVStack(spacing: 14) {
                ForEach(beats) { beat in
                    historyLine(beat, scale: scale, start: run.schedule.start)
                }
            }
        }.panel()
    }

    private func historyLine(_ beat: ShowBeat, scale: Int, start: Date) -> some View {
        let measured = (beat.actual ?? 0) - (holds ? 0 : beat.held)
        let current = order.plan.cues.first { $0.id == beat.id }
        let canUse = current != nil && (1...ShowCue.maximumSeconds).contains(measured) && current?.seconds != measured
        let delta = (beat.actual ?? 0) - beat.cue.seconds
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    if editable {
                        Toggle("Use \(beat.cue.title)", isOn: Binding(
                            get: { selected.contains(beat.id) },
                            set: { include in
                                if include { selected.insert(beat.id) } else { selected.remove(beat.id) }
                            }
                        )).labelsHidden().toggleStyle(.checkbox).disabled(!canUse)
                            .help(current == nil ? "Removed from the current plan" :
                                    canUse ? "Review this duration for the next plan" : "Unchanged or outside the supported duration")
                    }
                    Text(beat.cue.title).lineLimit(1).fontWeight(.medium).help(beat.cue.title)
                    if let fixed = beat.fixedAt, let time = beat.started {
                        let offset = Int(time.timeIntervalSince(fixed))
                        let value = offset < 0 ? ShowText.duration(offset) + " early" : ShowText.difference(offset)
                        InfoTag(value, symbol: "lock.fill", color: .iris, dense: true)
                            .fixedSize().help("Fixed start \(ShowText.time(fixed, from: start))")
                    }
                    if beat.held > 0 {
                        InfoTag(ShowText.duration(beat.held), symbol: "pause.fill", color: .amber, dense: true)
                            .fixedSize().help("Time on hold")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text(ShowText.duration(beat.cue.seconds)).frame(width: 69, alignment: .trailing)
                if !narrow { Text(ShowText.duration(beat.target)).frame(width: 75, alignment: .trailing) }
                Text(beat.actual.map(ShowText.duration) ?? "—").frame(width: 75, alignment: .trailing)
                Text(beat.actual == nil ? "Unplayed" : ShowText.delta(delta))
                    .foregroundStyle(beat.actual == nil ? Color.mutedInk : delta > 0 ? .coral : .good)
                    .frame(width: 85, alignment: .trailing)
            }.lineLimit(1).minimumScaleFactor(0.84).monospacedDigit()
            if let actual = beat.actual, let time = beat.started {
                HStack(spacing: 10) {
                    Text(ShowText.time(time, from: start, precise: true)).monospacedDigit().foregroundStyle(.mutedInk)
                        .lineLimit(1).minimumScaleFactor(0.78).frame(width: 72, alignment: .leading)
                    GeometryReader { frame in
                        let unit = frame.size.width / CGFloat(scale)
                        ZStack(alignment: .leading) {
                            Capsule().fill(.wash).frame(height: 7)
                            Capsule().fill(Color.showInk.opacity(0.8)).frame(width: CGFloat(actual) * unit, height: 7)
                            Rectangle().fill(.ink).frame(width: 1.5, height: 13)
                                .offset(x: max(0, CGFloat(beat.cue.seconds) * unit - 1.5))
                        }.frame(height: 15)
                    }.frame(height: 15)
                    .accessibilityElement().accessibilityLabel(beat.cue.title)
                    .accessibilityValue("Planned \(ShowText.duration(beat.cue.seconds)), actual \(ShowText.duration(actual))")
                }.font(.system(size: 12))
            }
            Divider()
        }
    }
}

struct ShowAdoptReview: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let before: ShowOrder
    let after: ShowOrder
    @State private var error: String?

    var body: some View {
        let pairs = Array(zip(before.plan.cues, after.plan.cues)).filter { $0 != $1 }
        VStack(alignment: .leading, spacing: 15) {
            Text("Use recorded lengths").font(.title2).fontWeight(.semibold)
            Text("This changes the saved plan for future runs. Earlier performances and fixed start times stay intact.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(pairs, id: \.0.id) { old, new in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(old.title).lineLimit(1).fontWeight(.medium).help(old.title)
                                Spacer()
                                Text(ShowText.duration(old.seconds)).foregroundStyle(.mutedInk)
                                Image(systemName: "arrow.right").foregroundStyle(.mutedInk)
                                Text(ShowText.duration(new.seconds)).fontWeight(.semibold)
                            }
                            if new.minimum != old.minimum {
                                Text("Minimum changes from \(ShowText.duration(old.minimum)) to \(ShowText.duration(new.minimum)).")
                                    .foregroundStyle(.amber).font(.callout)
                            }
                        }.monospacedDigit().panel(padding: 11)
                    }
                }
            }.frame(height: CGFloat(min(4, pairs.count)) * 71)
            if let plan = try? after.plan.schedule(), let deadline = ShowTimeline(plan: plan).deadline, deadline.late > 0 {
                Label("This leaves “\(deadline.title)” \(ShowText.duration(deadline.late)) late.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.coral).lineLimit(2)
            }
            if let error { Text(error).foregroundStyle(.coral) }
            Divider()
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Update plan") {
                    do {
                        try model.editShow("Running order updated") { try $0.save(after, replacing: before) }
                        dismiss()
                        model.go(.show, id: after.id)
                    } catch { model.reload(); self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 490).background(.canvas)
    }
}
