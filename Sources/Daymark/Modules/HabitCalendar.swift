import SwiftUI
import DaymarkCore

struct HabitCalendar: View {
    let row: HabitHistory.Row
    let selected: Date
    let choose: (Date) -> Void
    private let calendar = Calendar.current
    private var color: Color { row.item.tint.color }

    var body: some View {
        let dates = row.days
        let offset = (calendar.component(.weekday, from: dates[0].id) + 5) % 7
        let columns = (dates.count + offset + 6) / 7
        let first = Planner().addingDays(-offset, to: dates[0].id)
        return VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("Last 13 weeks").font(.headline)
                Spacer()
                if row.available {
                    InfoTag("\(row.met) of \(row.opportunities) met", symbol: "checkmark", color: color)
                }
            }
            if row.available {
                VStack(spacing: 5) {
                    HStack(spacing: 5) {
                        Color.clear.frame(width: 33, height: 1)
                        ForEach(0..<columns, id: \.self) { column in
                            let day = Planner().addingDays(7 * column, to: first)
                            Group {
                                if calendar.component(.day, from: day) <= 7 ||
                                    (column == 0 && calendar.component(.day, from: day) <= 14) {
                                    Text(day, format: .dateTime.month(.abbreviated))
                                        .font(.caption).foregroundStyle(.mutedInk).lineLimit(1).minimumScaleFactor(0.8)
                                } else { Color.clear }
                            }.frame(maxWidth: .infinity).frame(height: 15)
                        }
                    }
                    ForEach(0..<7, id: \.self) { weekday in
                        HStack(spacing: 5) {
                            Text(Planner().addingDays(weekday, to: first), format: .dateTime.weekday(.abbreviated))
                                .foregroundStyle(.mutedInk).font(.caption).lineLimit(1).minimumScaleFactor(0.75)
                                .frame(width: 33, alignment: .leading)
                            ForEach(0..<columns, id: \.self) { column in
                                let index = 7 * column + weekday - offset
                                if dates.indices.contains(index) {
                                    HabitCalendarCell(day: dates[index], item: row.item, selected: dates[index].id == selected,
                                                      choose: { choose(dates[index].id) })
                                } else { Color.clear.frame(maxWidth: .infinity).frame(height: 23) }
                            }
                        }
                    }
                }.accessibilityElement(children: .contain)
                HStack(spacing: 16) {
                    legend("Met", fill: color)
                    legend("Partial", fill: color.opacity(0.42))
                    legend("Open", fill: Color.mutedInk.opacity(0.13))
                    Label("Skipped", systemImage: "minus").foregroundStyle(.mutedInk)
                    Spacer(minLength: 0)
                }.font(.caption)
                Divider()
                HStack(spacing: 12) {
                    Fact(label: "Streak in view", value: days(row.streak), symbol: "arrow.right", color: color)
                    Divider().frame(height: 31)
                    Fact(label: "Best in view", value: days(row.best), symbol: "star", color: .amber)
                    Spacer(minLength: 0)
                    if let day = row.days.first(where: { $0.id == selected }) {
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(day.id, format: .dateTime.month(.abbreviated).day()).font(.caption)
                            Text(day.total(row.item)).fontWeight(.medium).lineLimit(1).help(day.total(row.item))
                        }
                    }
                }
            } else {
                Text("Turn on \(row.item.measure == .tasks ? "Tasks" : "Focus") to see this history.")
                    .font(.callout).foregroundStyle(.mutedInk)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }
    private func legend(_ title: String, fill: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3).fill(fill).frame(width: 12, height: 12)
            Text(title).foregroundStyle(.mutedInk)
        }
    }
    private func days(_ count: Int) -> String { count == 1 ? "1 day" : "\(count) days" }
}

private struct HabitCalendarCell: View {
    let day: HabitHistory.Day
    let item: Habit
    let selected: Bool
    let choose: () -> Void
    @State private var hovered = false
    private var fill: Color {
        switch day.state {
        case .met: return item.tint.color
        case .partial: return item.tint.color.opacity(0.23 + day.fraction * 0.48)
        case .skipped, .open, .missed: return .mutedInk.opacity(0.13)
        default: return .mutedInk.opacity(0.035)
        }
    }

    var body: some View {
        let label = day.id.formatted(.dateTime.weekday(.wide).month(.wide).day()) + ", " + day.total(item) + (day.counted ? ", " + day.description : "")
        Button(action: choose) {
            RoundedRectangle(cornerRadius: 5).fill(fill)
                .overlay {
                    if day.state == .skipped { Image(systemName: "minus").font(.caption).foregroundStyle(.mutedInk) }
                    else if day.state == .rest || day.state == .paused {
                        Circle().fill(Color.mutedInk.opacity(0.35)).frame(width: 4, height: 4)
                    } else if day.state == .met {
                        Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.paper)
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 6).inset(by: -1.5)
                    .stroke(selected ? Color.ink : hovered ? Color.mutedInk : .clear, lineWidth: selected ? 1.5 : 1))
                .frame(maxWidth: .infinity).frame(height: 23).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }
            .help(label).accessibilityLabel(label).accessibilityAddTraits(selected ? .isSelected : [])
    }
}
