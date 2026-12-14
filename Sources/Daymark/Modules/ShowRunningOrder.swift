import SwiftUI
import DaymarkCore

struct ShowRunningOrder: View {
    @Environment(\.narrowPage) private var narrow
    let timeline: ShowTimeline
    let start: Date
    let selected: UUID?
    let choose: (UUID) -> Void
    let edit: ((UUID) -> Void)?
    private var live: Bool { timeline.currentIndex != nil }

    var body: some View {
        let remaining = Array(timeline.slots.dropFirst(timeline.currentIndex ?? 0))
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Running order").font(.system(size: 15, weight: .semibold))
                Spacer()
                ShowLegend(slots: remaining)
            }
            ShowStrip(slots: remaining, selected: selected, choose: choose)
            HStack(spacing: 12) {
                Text("Cue").frame(maxWidth: .infinity, alignment: .leading)
                if !narrow { Text(live ? "Planned" : "Starts").frame(width: 75, alignment: .trailing) }
                Text(live ? "Start" : narrow ? "Starts" : "Ends").frame(width: 79, alignment: .trailing)
                Text("Minimum").frame(width: 77, alignment: .trailing)
                Text(live ? "Run time" : "Duration").frame(width: 79, alignment: .trailing)
                Color.clear.frame(width: 15, height: 1)
            }
            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.mutedInk)
            .padding(.horizontal, 9).padding(.top, 4)
            LazyVStack(spacing: 2) {
                ForEach(timeline.slots) { slot in
                    ShowCueLine(slot: slot, live: live, selected: selected == slot.id, start: start,
                                choose: { choose(slot.id) }, edit: edit)
                        .id(slot.id)
                }
            }
            HStack {
                if live {
                    Label("Actual times for completed cues", systemImage: "checkmark.circle")
                        .font(.callout).foregroundStyle(.mutedInk)
                }
                Spacer()
                Text("Expected finish").foregroundStyle(.mutedInk)
                Text(ShowText.time(timeline.end, from: start))
                    .fontWeight(.semibold).monospacedDigit()
            }.padding(.horizontal, 9)
        }.panel()
    }
}

private struct ShowCueLine: View {
    @Environment(\.narrowPage) private var narrow
    let slot: ShowTimeline.Slot
    let live: Bool
    let selected: Bool
    let start: Date
    let choose: () -> Void
    let edit: ((UUID) -> Void)?
    @State private var hovered = false

    private var cue: ShowCue { slot.beat.cue }
    private var tint: Color { slot.live ? .showInk : slot.beat.fixedAt != nil ? .iris : .ink }
    private var secondary: Color { slot.live ? .showInk : .mutedInk }
    private var length: Int { slot.beat.actual ?? slot.beat.target }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: choose) {
                HStack(spacing: 12) {
                    HStack(spacing: 8) {
                        number
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 5) {
                                if slot.beat.fixedAt != nil {
                                    Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.iris)
                                }
                                Text(cue.title).fontWeight(slot.live ? .semibold : .medium).lineLimit(selected ? 4 : 1)
                            }
                            if !cue.speaker.isEmpty {
                                Text(cue.speaker).font(.system(size: 12)).foregroundStyle(.mutedInk).lineLimit(1)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if !narrow {
                        Text(ShowText.time(slot.plannedStart, from: start))
                            .foregroundStyle(.mutedInk).frame(width: 75, alignment: .trailing)
                    }
                    Text(ShowText.time(!live && !narrow ? slot.end : slot.start, from: start)).foregroundStyle(tint)
                        .frame(width: 79, alignment: .trailing)
                    Text(ShowText.duration(cue.minimum)).foregroundStyle(secondary)
                        .frame(width: 77, alignment: .trailing)
                    Text(ShowText.duration(length)).fontWeight(.medium)
                        .foregroundStyle(slot.beat.actual != nil ? Color.good : tint)
                        .frame(width: 79, alignment: .trailing)
                    Image(systemName: selected ? "chevron.up" : "chevron.down")
                        .font(.caption2).foregroundStyle(.mutedInk).frame(width: 15)
                }
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.82)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 9).padding(.vertical, 8).frame(minHeight: 41)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .onHover { hovered = $0 }
                .help(cue.title + (cue.speaker.isEmpty ? "" : "\n" + cue.speaker))
                .accessibilityLabel("Cue \(slot.index + 1), \(cue.title), \(cue.speaker)")
                .accessibilityValue("Starts \(ShowText.time(slot.start, from: start)), duration \(ShowText.duration(length)), minimum \(ShowText.duration(cue.minimum))")
                .accessibilityHint(selected ? "Collapse details" : "Expand details")
            if selected {
                VStack(alignment: .leading, spacing: 9) {
                    if !cue.direction.isEmpty {
                        Label(cue.direction, systemImage: "text.bubble")
                            .foregroundStyle(.ink).fixedSize(horizontal: false, vertical: true)
                    }
                    TagFlow {
                        InfoTag("Planned \(ShowText.duration(cue.seconds))", symbol: "timer", color: .mutedInk)
                        if let fixed = slot.beat.fixedAt {
                            InfoTag("Fixed \(ShowText.time(fixed, from: start))", symbol: "lock.fill", color: .iris)
                        }
                        if slot.beat.target < cue.seconds {
                            InfoTag("Cut \(ShowText.duration(cue.seconds - slot.beat.target))", symbol: "scissors", color: .showInk)
                        }
                        if slot.beat.held > 0 {
                            InfoTag("Held \(ShowText.duration(slot.beat.held))", symbol: "pause.fill", color: .amber)
                        }
                        if let actual = slot.beat.actual {
                            InfoTag(ShowText.delta(actual - cue.seconds), symbol: "checkmark", color: .good)
                        } else if cue.minimum < slot.beat.target {
                            InfoTag("\(ShowText.duration(slot.beat.target - cue.minimum)) flexible", color: .showInk)
                        } else { InfoTag("Protected", symbol: "shield", color: .mutedInk) }
                        if let edit {
                            Button("Edit cue…", systemImage: "pencil") { edit(cue.id) }
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 12).padding(.top, 4)
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 9)
                .fill(slot.live ? Color.showInk.opacity(0.09) : selected || hovered ? .wash : .clear)
        }
    }

    @ViewBuilder private var number: some View {
        Group {
            if slot.live { Image(systemName: "play.fill").foregroundStyle(.showInk) }
            else if slot.beat.ended != nil { Image(systemName: "checkmark.circle.fill").foregroundStyle(.good) }
            else { Text("\(slot.index + 1)").foregroundStyle(.mutedInk) }
        }
        .font(.system(size: 12, weight: .medium)).frame(width: 22)
    }
}
