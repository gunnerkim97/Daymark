import SwiftUI
import DaymarkCore

struct BriefSchedule: View {
    @EnvironmentObject private var model: Workspace
    @AppStorage(PlannerPreference.start) private var start = 540
    @AppStorage(PlannerPreference.gap) private var gap = 0
    @AppStorage(PlannerPreference.end) private var end = 1020
    let value: BriefSnapshot
    @State private var expanded = false

    var body: some View {
        let ids = Set(value.plan.taskIDs)
        let others = value.scheduled.filter { !ids.contains($0.id) }
        let other = others.reduce(0) { $0 + $1.duration }
        let total = value.scheduled.reduce(0) { $0 + $1.duration }
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Time planned").font(.system(size: 16, weight: .semibold))
                Spacer(minLength: 5)
                if model.enabled(.planner) {
                    Button("Planner", systemImage: "arrow.up.right") { model.go(.planner, date: value.date) }
                        .buttonStyle(.plain).foregroundStyle(.brand)
                }
            }
            if total == 0 {
                Text("No open tasks are planned for this day.").foregroundStyle(.mutedInk)
                if model.openTaskCount() > 0 || !value.plan.taskIDs.isEmpty {
                    Button("Add task", systemImage: "plus") { model.newTask(day: value.date) }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Display.minutes(total)).font(.system(size: 22, weight: .semibold)).monospacedDigit()
                    Text("of open work").font(.callout).foregroundStyle(.mutedInk)
                }
                GeometryReader { geo in
                    let width = geo.size.width
                    let first = width * CGFloat(total - other) / CGFloat(max(1, total))
                    HStack(spacing: 0) {
                        Color.tide.frame(width: first)
                        Color.iris.opacity(0.74)
                    }.clipShape(Capsule())
                }.frame(height: 9).accessibilityHidden(true)
                TagFlow(gap: 12) {
                    key("Priorities", minutes: total - other, color: .tide)
                    key("Other tasks", minutes: other, color: .iris)
                }
                if !others.isEmpty {
                    Divider()
                    Text("Other tasks").font(.system(size: 13, weight: .semibold))
                    VStack(spacing: 0) {
                        ForEach(others.prefix(expanded ? others.count : 4)) { task in TaskLine(task: task, compact: true) }
                    }
                    if others.count > 4 {
                        Button(expanded ? "Show fewer" : "View all \(others.count)") { expanded.toggle() }
                            .buttonStyle(.plain).foregroundStyle(.brand)
                    }
                }
            }
            if model.enabled(.planner) && value.date >= Calendar.current.startOfDay(for: model.now) {
                capacity
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    @ViewBuilder private var capacity: some View {
        let hours = PlannerPreference.hours(start: start, end: end)
        if !model.calendarConnection.ready(for: value.date) {
            Label("Calendar availability pending", systemImage: "calendar.badge.exclamationmark")
                .font(.callout).foregroundStyle(.amber)
        } else if let available = model.openTime(starting: value.date, days: 1, fallback: hours, gap: gap).first {
            HStack(spacing: 7) {
                if available.off || available.ended {
                    Label(available.off ? "Day off" : "Working hours have ended", systemImage: "moon")
                        .foregroundStyle(.mutedInk)
                } else {
                    Label(Display.minutes(available.openMinutes) + " free in working hours", systemImage: "clock")
                        .foregroundStyle(.tide)
                    Spacer(minLength: 3)
                    if available.openMinutes > 0 {
                        Button("What fits?") { model.modal = .fit(value.date, nil) }
                            .buttonStyle(.plain).fontWeight(.medium).foregroundStyle(.brand).fixedSize()
                    }
                }
            }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 9).padding(.horizontal, 11)
                .background(.wash, in: RoundedRectangle(cornerRadius: 9))
                .help("Time still available before placing flexible tasks")
        }
    }

    private func key(_ label: String, minutes: Int, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).foregroundStyle(.mutedInk)
            Text(Display.minutes(minutes)).fontWeight(.medium).monospacedDigit()
        }.font(.system(size: 12)).accessibilityElement(children: .combine)
    }
}
