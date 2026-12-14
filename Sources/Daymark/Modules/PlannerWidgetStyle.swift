import DaymarkCore
import SwiftUI

/// The month and timeline share Planner's civil-day projection. Keep counts
/// for the widget, leaving event titles and the task bodies out of the cache.
struct PlannerMonthSnapshot: Sendable {
    struct Day: Identifiable, Sendable {
        var id: Date { date }
        let date: Date
        let booked: Int
        let conflict: Int
        let flexible: Int
        let due: Int
        let inMonth: Bool
        var active: Bool { booked > 0 || flexible + due > 0 }
    }
    let days: [Day]

    init(month: Date, tasks: [WorkItem], calendar: Calendar) {
        let planner = Planner(calendar: calendar)
        let dates = planner.monthGrid(containing: month)
        let rows = planner.days(starting: dates.first ?? month, count: dates.count, tasks: tasks)
        days = rows.map {
            Day(date: $0.date, booked: $0.bookedMinutes, conflict: $0.conflictMinutes,
                flexible: $0.flexible.count, due: $0.due.count,
                inMonth: calendar.isDate($0.date, equalTo: month, toGranularity: .month))
        }
    }

    /// Highlight useful days in the selected month, without counting the
    /// neighboring weekdays at the edges of the calendar a second time.
    var highlights: [Day] {
        days.filter { $0.inMonth && $0.active }.sorted { a, b in
            if (a.conflict > 0) != (b.conflict > 0) { return a.conflict > 0 }
            if (a.due > 0) != (b.due > 0) { return a.due > 0 }
            return a.date < b.date
        }
    }
}

struct PlannerMonthWidget: View {
    @EnvironmentObject private var model: Workspace
    @State private var browsing: Date?
    @State private var hover: Date?

    private struct Key: Equatable {
        let tasks: UUID?
        let month: Date
        let calendar: Calendar
        let events: Date?
        let ready: Bool
    }

    var body: some View {
        let calendar = Calendar.current
        let month = calendar.dateInterval(of: .month, for: browsing ?? model.now)?.start ?? model.now
        let integration = model.calendarConnection
        let ready = integration.ready(for: month, days: calendar.range(of: .day, in: .month, for: month)?.count ?? 31)
        let key = Key(tasks: model.stamp(WorkItem.self), month: month, calendar: calendar,
                      events: integration.lastRead, ready: ready)
        let tasks = model.tasks
        let overlay = ready ? integration.blocks : []
        WidgetProjection(key: key, compute: {
            PlannerMonthSnapshot(month: month, tasks: overlay.isEmpty ? tasks : tasks + overlay, calendar: calendar)
        }) { snapshot in
            GeometryReader { area in
                let wide = area.size.width >= 470
                HStack(spacing: 18) {
                    calendarGrid(month: month, days: snapshot.days, ready: ready)
                        .frame(width: wide ? min(375, floor(area.size.width * 0.51)) : area.size.width)
                    if wide {
                        Divider()
                        highlights(snapshot.highlights)
                    }
                }
            }
        }
        .onChange(of: month, initial: true) { integration.load(around: month) }
    }

    private func calendarGrid(month: Date, days: [PlannerMonthSnapshot.Day], ready: Bool) -> some View {
        let calendar = Calendar.current
        return VStack(spacing: 1) {
            HStack(spacing: 3) {
                Text(month, format: .dateTime.month(.wide).year())
                    .font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                if !ready {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.amber)
                        .help(model.calendarConnection.status)
                        .accessibilityLabel(model.calendarConnection.status)
                }
                Spacer(minLength: 0)
                if browsing != nil {
                    Button("Today") { browsing = nil }.buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.brand)
                        .help("Return to this month")
                }
                IconButton("Previous month", "chevron.left") { step(-1, from: month) }
                IconButton("Next month", "chevron.right") { step(1, from: month) }
            }.frame(height: 28)
            HStack(spacing: 0) {
                ForEach(days.prefix(7)) { day in
                    Text(day.date, format: .dateTime.weekday(.abbreviated))
                        .font(.system(size: 11.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.82)
                        .foregroundStyle(.mutedInk).frame(maxWidth: .infinity)
                }
            }.frame(height: 18).accessibilityHidden(true)
            ForEach(0..<(days.count / 7), id: \.self) { week in
                HStack(spacing: 0) {
                    ForEach(days[week * 7 ..< week * 7 + 7]) { day in
                        if day.inMonth {
                            dayButton(day, today: calendar.isDate(day.date, inSameDayAs: model.now))
                        } else {
                            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
            }
        }
    }

    private func dayButton(_ day: PlannerMonthSnapshot.Day, today: Bool) -> some View {
        let color = day.conflict > 0 ? Color.amber : Color.brand
        let details = description(day)
        return Button { model.go(.planner, date: day.date) } label: {
            ZStack {
                if today || hover == day.date {
                    RoundedRectangle(cornerRadius: 8).fill(Color.brand.opacity(hover == day.date ? 0.17 : 0.11))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(today ? Color.brand : .clear, lineWidth: 1.3))
                        .frame(maxWidth: 32, maxHeight: 29)
                }
                Text(day.date, format: .dateTime.day())
                    .font(.system(size: 12.5, weight: today || day.active ? .semibold : .regular))
                    .foregroundStyle(today ? Color.brand : .ink)
                    .overlay(alignment: .bottom) {
                        if day.active {
                            Capsule().fill(color).frame(width: 10, height: 2).offset(y: 2)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if day.conflict > 0 {
                            Image(systemName: "exclamationmark.circle.fill").font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.amber).background(.paper, in: Circle()).offset(x: 8.5, y: -4)
                        }
                    }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { active in
            if active { hover = day.date }
            else if hover == day.date { hover = nil }
        }
        .accessibilityLabel((today ? "Today, " : "") + day.date.formatted(date: .complete, time: .omitted))
        .accessibilityValue(details).accessibilityHint("Open this day in Planner")
        .help(day.date.formatted(date: .complete, time: .omitted) + "\n" + details)
    }

    private func highlights(_ days: [PlannerMonthSnapshot.Day]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Days to review").font(.system(size: 13, weight: .semibold)).frame(height: 28)
            if days.isEmpty {
                Text("No plans this month. Choose a date to start planning.")
                    .foregroundStyle(.mutedInk).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(days.prefix(3)) { day in
                    Button { model.go(.planner, date: day.date) } label: {
                        HStack(spacing: 9) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(day.date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                                    .fontWeight(.medium)
                                if day.conflict > 0 {
                                    InfoTag(Display.minutes(day.conflict) + " overlap", symbol: "exclamationmark.triangle", color: .amber, dense: true)
                                } else if day.due > 0 {
                                    InfoTag("\(day.due) due", symbol: "flag", color: .coral, dense: true)
                                } else if day.booked > 0 {
                                    InfoTag(Display.minutes(day.booked) + " booked", symbol: "clock", color: .tide, dense: true)
                                } else {
                                    InfoTag("\(day.flexible) flexible", symbol: "calendar", color: .mutedInk, dense: true)
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.mutedInk)
                        }.lineLimit(1).frame(height: 47).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(description(day))
                }
            }
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func step(_ step: Int, from month: Date) {
        let calendar = Calendar.current
        guard let next = calendar.date(byAdding: .month, value: step, to: month) else { return }
        browsing = calendar.isDate(next, equalTo: model.now, toGranularity: .month) ? nil : next
    }

    private func description(_ day: PlannerMonthSnapshot.Day) -> String {
        var facts = [String]()
        if day.conflict > 0 { facts.append("\(Display.minutes(day.conflict)) overlapping") }
        if day.booked > 0 { facts.append("\(Display.minutes(day.booked)) booked") }
        if day.flexible > 0 { facts.append("\(day.flexible) flexible") }
        if day.due > 0 { facts.append("\(day.due) due") }
        return facts.isEmpty ? "No plans" : facts.joined(separator: "\n")
    }
}
