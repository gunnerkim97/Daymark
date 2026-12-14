import SwiftUI
import DaymarkCore

struct PlannerWidget: View {
    @EnvironmentObject private var model: Workspace
    @AppStorage(PlannerPreference.start) private var start = 540
    @AppStorage(PlannerPreference.gap) private var gap = 0
    @AppStorage(PlannerPreference.end) private var end = 1020
    private let planner = Planner()

    var body: some View {
        let day = planner.day(model.now, tasks: model.planningTasks)
        let fallback = PlannerPreference.hours(start: start, end: end)
        let rule = model.weeklyHours?.hours(on: day.date)
        let hours = rule.map { $0.working && $0.issue == nil ? $0.start..<$0.end : fallback } ?? fallback
        let ready = model.calendarConnection.ready(for: day.date)
        let capacity = ready ? model.openTime(starting: day.date, days: 1, fallback: fallback, gap: gap).first : nil
        let minute = planner.minute(of: model.now)
        let colors = Dictionary(uniqueKeysWithValues: model.projects.map { ($0.id, Color.project($0.tint)) })
        let upcoming = day.blocks.filter { $0.end > minute && !$0.item.isDone }
        let visible = upcoming.isEmpty ? Array(day.blocks.suffix(3)) : Array(upcoming.prefix(3))
        VStack(alignment: .leading, spacing: 10) {
            Button { model.go(.planner, date: day.date) } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(Display.minutes(day.bookedMinutes))
                            .font(.system(size: 22, weight: .semibold).monospacedDigit()).tracking(-0.5)
                        Text("booked").foregroundStyle(.mutedInk).font(.system(size: 12, weight: .medium))
                        Spacer(minLength: 0)
                        if !model.calendarConnection.ready(for: day.date) {
                            Image(systemName: "exclamationmark.circle").foregroundStyle(.amber)
                                .help(model.calendarConnection.status)
                        } else if day.conflictMinutes > 0 {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.amber)
                                .help("\(Display.minutes(day.conflictMinutes)) double booked")
                        } else if let capacity, model.weeklyHours != nil {
                            Text(summary(capacity)).font(.system(size: 12, weight: .medium)).foregroundStyle(.tide)
                        } else if !upcoming.isEmpty {
                            Text(upcoming.count == 1 ? "1 block left" : "\(upcoming.count) blocks left").font(.system(size: 12)).foregroundStyle(.mutedInk)
                        }
                    }.lineLimit(1)
                    PlannerRail(day: day, minute: minute, hours: hours, colors: colors, rule: rule)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open today’s schedule")
            .accessibilityValue("\(Display.minutes(day.bookedMinutes)) booked, \(Display.minutes(day.conflictMinutes)) overlapping")
            if visible.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(day.flexible.isEmpty ? "No time blocks today." : "\(day.flexible.count) without a start time")
                        .font(.system(size: 13, weight: .medium))
                    openAction(day: day, capacity: capacity)
                }.frame(maxHeight: .infinity, alignment: .center)
            } else {
                VStack(spacing: 0) {
                    ForEach(visible) { block in
                        let calendar = CalendarBusySpan.isBlock(block.id)
                        let tint = calendar ? Color.tide : block.item.projectID.flatMap { colors[$0] } ?? .brand
                        Button {
                            if calendar { model.go(.planner, id: block.id, date: day.date) }
                            else { model.editTask(block.item) }
                        } label: {
                            HStack(spacing: 9) {
                                Text(Display.time(block.start))
                                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                                    .foregroundStyle(.mutedInk)
                                Capsule().fill(block.hasConflict || block.isLate ? Color.amber : tint)
                                    .frame(width: 3, height: 18)
                                if calendar { Image(systemName: "calendar").foregroundStyle(.tide).font(.caption) }
                                Text(block.item.title).font(.system(size: 13, weight: .medium))
                                    .lineLimit(1).strikethrough(block.item.isDone)
                                Spacer(minLength: 0)
                                if block.hasConflict || block.isLate {
                                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.amber)
                                } else if block.start <= minute && block.end > minute && !block.item.isDone {
                                    Text("Now").font(.system(size: 11, weight: .semibold)).foregroundStyle(.brand)
                                }
                            }
                            .frame(height: 34).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("\(Display.time(block.start))–\(Display.time(block.end))\n\(block.item.title)")
                        .accessibilityHint(calendar ? "Show calendar details" : "Edit task")
                    }
                }
            }
            Spacer(minLength: 0)
            if !visible.isEmpty && visible.count < 3 {
                openAction(day: day, capacity: capacity)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: Calendar.current.startOfDay(for: model.now), initial: true) {
            model.calendarConnection.load(around: model.now)
        }
    }

    private func summary(_ capacity: WorkHoursCapacity) -> String {
        if capacity.off { return "Day off" }
        if capacity.ended { return "Workday ended" }
        return Display.minutes(capacity.openMinutes) + " open"
    }

    @ViewBuilder private func openAction(day: PlannerDay, capacity: WorkHoursCapacity?) -> some View {
        if let item = day.flexible.first {
            let count = day.flexible.count
            Button {
                model.go(.planner, id: item.id, date: day.date)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "calendar.badge.clock")
                    Text("Schedule \(item.title)").lineLimit(1)
                    Spacer(minLength: 0)
                    if count > 1 { InfoTag("+\(count - 1)", color: .mutedInk, dense: true).fixedSize() }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(.brand).font(.system(size: 12, weight: .medium))
                .help("Schedule \(item.title)\n\(count) " + (count == 1 ? "task needs a time" : "tasks need a time"))
        } else if let minute = capacity?.firstOpening(duration: 30) {
            Button("Add at " + Display.time(minute), systemImage: "plus") {
                model.tick()
                let hours = PlannerPreference.hours(start: start, end: end)
                guard model.calendarConnection.ready(for: day.date),
                      model.openTime(starting: day.date, days: 1, fallback: hours, gap: gap)
                        .first?.firstOpening(duration: 30) == minute else {
                    model.toast("That opening changed. Choose a new time.")
                    return
                }
                model.newTask(day: day.date, minute: minute)
            }.buttonStyle(.plain).foregroundStyle(.brand).font(.system(size: 12, weight: .medium))
                .help("Add a 30-minute task in the next available opening")
        } else {
            Button("Open Planner", systemImage: "calendar") { model.go(.planner, date: day.date) }
                .buttonStyle(.plain).foregroundStyle(.brand).font(.system(size: 12, weight: .medium))
        }
    }

}

/// A single-day clock, scaled to include actual work outside preferred hours.
/// The small marker is the current minute. Rows below give equivalent text.
private struct PlannerRail: View {
    let day: PlannerDay
    let minute: Int
    let hours: Range<Int>
    let colors: [UUID: Color]
    let rule: WorkHoursDay?

    var body: some View {
        let earliest = day.blocks.first?.start ?? hours.lowerBound
        let latest = day.blocks.map(\.end).max() ?? hours.upperBound
        let lower = max(0, min(earliest, minute, hours.lowerBound) / 60 * 60 - 60)
        let upper = min(1440, (max(latest, minute, hours.upperBound) + 59) / 60 * 60 + 60)
        VStack(spacing: 5) {
            Canvas { context, size in
                let scale = size.width / CGFloat(upper - lower)
                let base = CGRect(x: 0, y: 4, width: size.width, height: 12)
                context.fill(Path(roundedRect: base, cornerRadius: 4), with: .color(.wash))
                if let rule, rule.working && rule.issue == nil {
                    for pause in rule.breaks {
                        let frame = CGRect(x: CGFloat(pause.start - lower) * scale, y: 4,
                                           width: max(1, CGFloat(pause.end - pause.start) * scale), height: 12)
                        context.fill(Path(roundedRect: frame, cornerRadius: 3), with: .color(.amber.opacity(0.2)))
                    }
                }
                for tick in stride(from: lower + 60, to: upper, by: 60) {
                    let x = CGFloat(tick - lower) * scale
                    context.fill(Path(CGRect(x: x, y: 7, width: 1, height: 6)), with: .color(.mutedInk.opacity(0.25)))
                }
                for block in day.blocks {
                    let tint = CalendarBusySpan.isBlock(block.id) ? Color.tide : block.item.projectID.flatMap { colors[$0] } ?? .brand
                    let color: Color = block.hasConflict || block.isLate ? .amber : (block.item.isDone ? .mutedInk : tint)
                    let frame = CGRect(x: CGFloat(block.start - lower) * scale, y: 4,
                                       width: max(2, CGFloat(block.end - block.start) * scale - 1), height: 12)
                    context.fill(Path(roundedRect: frame, cornerRadius: 3), with: .color(color))
                }
                let x = CGFloat(minute - lower) * scale
                context.fill(Path(CGRect(x: x - 2.5, y: 2, width: 5, height: 16)), with: .color(.paper))
                context.fill(Path(roundedRect: CGRect(x: x - 1, y: 0, width: 2, height: 20), cornerRadius: 1), with: .color(.coral))
                context.fill(Path(ellipseIn: CGRect(x: x - 3, y: 0, width: 6, height: 6)), with: .color(.coral))
            }.frame(height: 20)
            HStack {
                Text(Display.time(lower))
                Spacer()
                Text(Display.time((lower + upper) / 2))
                Spacer()
                Text(Display.time(upper))
            }.font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(.mutedInk)
        }
    }
}
