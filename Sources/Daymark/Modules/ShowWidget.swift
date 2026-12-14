import SwiftUI
import DaymarkCore

/// The card answers "Will we reach the next fixed cue on time?" The clock,
/// next cue, deadline and every piece of the strip are separate destinations.
struct ShowWidget: View {
    @EnvironmentObject private var model: Workspace

    var body: some View {
        if let live = model.liveShow {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let timeline = ShowTimeline(live: live, at: model.showNow)
                ShowCard(orderID: live.orderID, live: live, schedule: live.run.schedule, timeline: timeline)
            }
        } else if let order = model.featuredShow {
            if let schedule = try? order.plan.schedule() {
                ShowCard(orderID: order.id, live: nil, schedule: schedule, timeline: ShowTimeline(plan: schedule),
                         draft: order.needsReview)
            } else {
                Button("Review local times", systemImage: "clock") { model.go(.show, id: order.id) }
            }
        } else {
            VStack(spacing: 12) {
                EmptyPanel("No running orders", symbol: ModuleID.show.symbol,
                           message: "Time a rehearsal and protect a cue that must start on time.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("New running order…", systemImage: "plus") { model.go(.show, section: .newShow) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct ShowCard: View {
    @EnvironmentObject private var model: Workspace
    let orderID: UUID
    let live: ShowLive?
    let schedule: ShowSchedule
    let timeline: ShowTimeline
    var draft = false

    private var active: ShowTimeline.Slot { timeline.current ?? timeline.slots[0] }
    private var remaining: [ShowTimeline.Slot] { Array(timeline.slots.dropFirst(active.index)) }

    var body: some View {
        GeometryReader { frame in
            if frame.size.width >= 490 {
                HStack(spacing: 19) {
                    VStack(alignment: .leading, spacing: 12) {
                        headline
                        Spacer(minLength: 0)
                        featured
                        Spacer(minLength: 0)
                        strip
                    }.frame(width: frame.size.width * 0.46)
                    Divider()
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Coming up").font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                        ForEach(remaining.dropFirst().prefix(3)) { slot in
                            Button { open(slot.id) } label: {
                                HStack(spacing: 7) {
                                    Text(ShowText.time(slot.start, from: schedule.start))
                                        .monospacedDigit().foregroundStyle(.mutedInk)
                                    Text(slot.beat.cue.title).lineLimit(1).help(slot.beat.cue.title)
                                    Spacer(minLength: 0)
                                    if slot.beat.fixedAt != nil {
                                        Image(systemName: "lock.fill").foregroundStyle(.iris).font(.caption)
                                    }
                                }.contentShape(Rectangle()).frame(minHeight: 22)
                            }.buttonStyle(.plain)
                        }
                        if remaining.count == 1 {
                            Text("Last cue").foregroundStyle(.mutedInk)
                        }
                        Spacer(minLength: 0)
                        deadline
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    headline
                    featured
                    strip
                    if let next = remaining.dropFirst().first {
                        Button { open(next.id) } label: {
                            HStack(spacing: 8) {
                                Text("Next").foregroundStyle(.mutedInk)
                                Text(next.beat.cue.title).lineLimit(1)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.mutedInk)
                            }.frame(height: 25).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Open \(next.beat.cue.title)")
                    } else {
                        Text(live == nil ? "Duration " + ShowText.duration(active.beat.target) : "Final cue")
                            .foregroundStyle(.mutedInk).frame(height: 25)
                    }
                    Spacer(minLength: 0)
                    deadline
                }
            }
        }
    }

    private var headline: some View {
        Button { open(nil) } label: {
            HStack(spacing: 7) {
                if let live { ShowStatus(live: live) }
                else if draft { InfoTag("Draft", color: .amber, dense: true) }
                else { Text(ShowText.date(schedule.start)).fontWeight(.medium).foregroundStyle(.showInk).fixedSize() }
                Text(schedule.title).lineLimit(1).foregroundStyle(.mutedInk)
                Spacer(minLength: 0)
            }.font(.system(size: 12)).frame(height: 22).contentShape(Rectangle())
        }.buttonStyle(.plain).help(schedule.title)
    }

    private var featured: some View {
        Button { open(active.id) } label: {
            HStack(alignment: .center, spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(active.beat.cue.title).font(.system(size: 15, weight: .semibold))
                        .lineLimit(2).multilineTextAlignment(.leading)
                    if !active.beat.cue.speaker.isEmpty {
                        Text(active.beat.cue.speaker).font(.system(size: 12)).foregroundStyle(.mutedInk).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if let seconds = timeline.remaining {
                    ShowCounter(remaining: seconds, compact: true).frame(maxWidth: 96, alignment: .trailing)
                } else {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("Starts").font(.system(size: 12)).foregroundStyle(.mutedInk)
                        Text(ShowText.time(active.start, from: schedule.start)).monospacedDigit()
                            .font(.system(size: 22, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.75)
                    }.frame(maxWidth: 100, alignment: .trailing)
                }
            }.frame(height: 60).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Inspect \(active.beat.cue.title)")
    }

    private var strip: some View {
        ShowStrip(slots: remaining, compact: true, choose: { open($0) })
    }

    @ViewBuilder private var deadline: some View {
        if let value = timeline.deadline {
            Button { open(value.cueID) } label: {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(value.title).lineLimit(1).fontWeight(.medium)
                        Label(ShowText.time(value.time, from: schedule.start), systemImage: value.cueID == nil ? "flag.fill" : "lock.fill")
                            .foregroundStyle(.iris).font(.system(size: 12))
                    }
                    Spacer(minLength: 0)
                    InfoTag(ShowText.difference(value.difference), color: value.late > 0 ? .coral : .good, dense: true)
                        .monospacedDigit().fixedSize()
                }
                .padding(.horizontal, 9).frame(height: 48).background(.wash, in: RoundedRectangle(cornerRadius: 9))
            }.buttonStyle(.plain).help("Inspect \(value.title)")
        } else {
            Button { open(nil) } label: {
                HStack {
                    Label("Expected finish", systemImage: "flag").foregroundStyle(.mutedInk)
                    Spacer()
                    Text(ShowText.time(timeline.end, from: schedule.start)).fontWeight(.medium).monospacedDigit()
                }.frame(height: 36).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }

    private func open(_ cue: UUID?) {
        model.go(.show, id: orderID, section: cue.map(PageSection.showCue) ?? .main)
    }
}
