import SwiftUI
import DaymarkCore

extension ShapeStyle where Self == Color {
    static var showInk: Color { Color.adaptive(0x983664, 0xFA9DCA) }
}

enum ShowText {
    static func duration(_ seconds: Int) -> String {
        let value = abs(seconds)
        if value == 0 { return "0s" }
        if value % 60 == 0 { return Display.minutes(value / 60) }
        if value < 60 { return "\(value)s" }
        return Display.minutes(value / 60) + " \(value % 60)s"
    }

    static func spoken(_ seconds: Int) -> String {
        let value = abs(seconds)
        let parts = [(value / 3600, "hour"), (value / 60 % 60, "minute"), (value % 60, "second")]
        guard value > 0 else { return "0 seconds" }
        return parts.filter { $0.0 > 0 }.map { number, unit in
            "\(number) \(unit)" + (number == 1 ? "" : "s")
        }.joined(separator: ", ")
    }

    static func counter(_ seconds: Int) -> String {
        let n = abs(seconds)
        if n >= 3600 { return String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) }
        return String(format: "%02d:%02d", n / 60, n % 60)
    }

    static func length(_ seconds: Int) -> String {
        seconds % 60 == 0 ? "\(seconds / 60)" : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    static func time(_ instant: Date, from start: Date? = nil, precise: Bool = false) -> String {
        let calendar = Calendar.current
        let parts = calendar.dateComponents([.hour, .minute, .second], from: instant)
        var value = Display.time((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        if precise || (parts.second ?? 0) != 0 {
            value += String(format: ":%02d", parts.second ?? 0)
        }
        if let start, !calendar.isDate(instant, inSameDayAs: start) {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: start),
                                               to: calendar.startOfDay(for: instant)).day ?? 0
            value += days > 0 ? " +\(days)" : " −\(abs(days))"
        }
        return value
    }

    static func date(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    static func minute(_ value: Int) -> String {
        Display.time(value % 1440) + (value >= 1440 ? " +1" : "")
    }

    static func difference(_ seconds: Int) -> String {
        seconds > 0 ? duration(seconds) + " late" : seconds == 0 ? "On time" : duration(seconds) + " spare"
    }

    static func delta(_ seconds: Int) -> String {
        seconds == 0 ? "On plan" : (seconds > 0 ? "+" : "−") + duration(seconds)
    }
}

extension Workspace {
    var showNow: Date {
        #if DEBUG
        if isPreview, let showFixtureTime { return showFixtureTime }
        #endif
        return Date()
    }

    var liveShow: ShowLive? { enabled(.show) ? item(ShowLive.self, id: ShowLive.key) : nil }

    var featuredShow: ShowOrder? {
        guard enabled(.show) else { return nil }
        return ShowOrder.preferred(in: items(ShowOrder.self), live: liveShow, now: now)
    }

    private func showService() throws -> ShowService {
        guard enabled(.show) else { throw DaymarkError("Run of show is turned off.") }
        return ShowService(database: db)
    }

    func editShow(_ message: String, _ action: (ShowService) throws -> ShowService.Edit) throws {
        let edit = try action(showService())
        reload()
        toast(message) { [weak self] in
            guard let self, self.enabled(.show) else { return }
            do {
                try self.showService().undo(edit)
                self.reload()
                if self.page == .show { self.go(.show, id: edit.before?.id) }
            } catch { self.reload(); self.report(error) }
        }
    }

    func startShow(_ order: ShowOrder, rehearsal: Bool) throws {
        try showService().start(order, rehearsal: rehearsal, at: showNow)
        reload()
        notice = nil
        go(.show, id: order.id)
    }

    func holdShow(_ live: ShowLive) throws {
        try showService().toggleHold(live, at: showNow)
        reload()
        notice = nil
    }

    func advanceShow(_ live: ShowLive, stop: Bool = false) throws {
        let next = try showService().advance(live, endEarly: stop, at: showNow)
        reload()
        notice = nil
        if let next {
            toast("Next cue started") { [weak self] in
                guard let self, self.enabled(.show) else { return }
                do {
                    try self.showService().undoAdvance(live, advanced: next, at: self.showNow)
                    self.reload()
                } catch { self.reload(); self.report(error) }
            }
        } else {
            if page == .show && (selection == nil || selection == live.orderID) && modal == nil {
                go(.show, id: live.orderID, section: .showHistory(live.run.id))
            } else { toast("Run saved to \(live.run.schedule.title)") }
        }
    }

    func applyShowRecovery(_ preview: ShowRecovery) throws {
        let applied = try showService().apply(preview, at: showNow)
        reload()
        toast("Shortened this run by \(ShowText.duration(preview.saved))") { [weak self] in
            guard let self, self.enabled(.show) else { return }
            do {
                try self.showService().undoCuts(preview, applied: applied, at: self.showNow)
                self.reload()
            } catch { self.reload(); self.report(error) }
        }
    }
}

struct ShowCounter: View {
    let remaining: Int
    var compact = false
    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(remaining < 0 ? "Over by" : "Time left")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(remaining < 0 ? Color.coral : .mutedInk)
            Text(ShowText.counter(remaining))
                .font(.system(size: compact ? 27 : 43, weight: .semibold, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.62)
                .foregroundStyle(remaining < 0 ? Color.coral : .ink)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(remaining < 0 ? "Over by" : "Time left")
        .accessibilityValue(ShowText.spoken(remaining))
    }
}

struct ShowStatus: View {
    let live: ShowLive
    var body: some View {
        if live.heldAt != nil { InfoTag("On hold", symbol: "pause.fill", color: .amber, dense: true) }
        else if live.run.rehearsal { InfoTag("Rehearsal", symbol: "play.fill", color: .tide, dense: true) }
        else { InfoTag("Live", symbol: "circle.fill", color: .showInk, dense: true) }
    }
}

/// One visual unit per real second. No minimum bar width, including at
/// narrow sizes. Segment numbers are repeated as keyboard-accessible rows.
struct ShowStrip: View {
    let slots: [ShowTimeline.Slot]
    var selected: UUID?
    var compact = false
    let choose: (UUID) -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let total = slots.reduce(0) { $0 + $1.beat.target }
        GeometryReader { box in
            HStack(spacing: 0) {
                ForEach(slots) { slot in
                    let width = box.size.width * CGFloat(slot.beat.target) / CGFloat(max(1, total))
                    let protected = width * CGFloat(slot.beat.cue.minimum) / CGFloat(max(1, slot.beat.target))
                    let ink = slot.beat.fixedAt == nil ? Color.showInk : Color.iris
                    Button { choose(slot.id) } label: {
                        ZStack(alignment: .leading) {
                            Rectangle().fill(ink.opacity(contrast == .increased ? 0.4 : 0.18))
                            Rectangle().fill(ink.opacity(slot.id == selected ? 1 : 0.84)).frame(width: protected)
                            if !compact && protected > (slot.index < 9 ? 14 : slot.index < 99 ? 22 : 29) {
                                HStack(spacing: 5) {
                                    if slot.beat.fixedAt != nil && protected > 56 {
                                        Image(systemName: "lock.fill").imageScale(.small)
                                    }
                                    Text("\(slot.index + 1)").monospacedDigit()
                                }
                                .font(.system(size: 11, weight: .bold)).foregroundStyle(.paper)
                                .padding(.leading, min(10, max(4, (protected - 11) / 2)))
                            }
                        }
                        .frame(width: width, height: box.size.height)
                        .overlay(alignment: .trailing) {
                            if width > 3, slot.id != slots.last?.id {
                                Rectangle().fill(.paper).frame(width: 2)
                            }
                        }
                        .overlay {
                            if slot.id == selected {
                                Rectangle().strokeBorder(.ink, lineWidth: 1.6)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cue \(slot.index + 1), \(slot.beat.cue.title)")
                    .accessibilityValue(detail(slot.beat, spoken: true))
                    .help(slot.beat.cue.title + "\n" + detail(slot.beat))
                }
            }
        }
        .frame(height: compact ? 10 : 28)
        .clipShape(RoundedRectangle(cornerRadius: compact ? 4 : 7, style: .continuous))
    }

    private func detail(_ beat: ShowBeat, spoken: Bool = false) -> String {
        let format = spoken ? ShowText.spoken : ShowText.duration
        let protected = format(beat.cue.minimum) + " protected"
        let optional = beat.target - beat.cue.minimum
        return protected + (optional > 0 ? ", \(format(optional)) flexible" : "")
    }
}

struct ShowLegend: View {
    let slots: [ShowTimeline.Slot]
    var body: some View {
        HStack(spacing: 13) {
            key(.showInk.opacity(0.86), "Protected")
            if slots.contains(where: { $0.beat.cue.minimum < $0.beat.target }) {
                key(.showInk.opacity(0.18), "Flexible")
            }
            if slots.contains(where: { $0.beat.fixedAt != nil }) { key(.iris, "Fixed start") }
        }
        .font(.system(size: 12)).foregroundStyle(.mutedInk)
    }

    private func key(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(text)
        }.fixedSize()
    }
}
