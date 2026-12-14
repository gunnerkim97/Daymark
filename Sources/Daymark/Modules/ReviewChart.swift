import SwiftUI
import DaymarkCore

enum ReviewMetric: String, Identifiable {
    case completed = "Completed", focus = "Focus time", unfinished = "Still open", reflections = "Reflections"

    var id: Self { self }
    var symbol: String {
        switch self {
        case .completed: return "checkmark.circle.fill"
        case .focus: return "timer"
        case .unfinished: return "circle.dashed"
        case .reflections: return "pencil.line"
        }
    }
    var color: Color {
        switch self {
        case .completed: return .good
        case .focus: return .iris
        case .unfinished: return .amber
        case .reflections: return .brand
        }
    }
    var definition: String {
        switch self {
        case .completed: return "Tasks checked off in these seven days, regardless of their planned date."
        case .focus: return "Finished work sessions, grouped by end date. Each day counts whole minutes. Breaks and active timers are excluded."
        case .unfinished: return "Tasks still open and planned for these dates. Moving a task changes the count."
        case .reflections: return "Days with a saved reflection."
        }
    }
    func value(_ total: ReviewTotals) -> Int {
        switch self {
        case .completed: return total.completed
        case .focus: return total.minutes
        case .unfinished: return total.unfinished
        case .reflections: return total.reflections
        }
    }
    func value(_ day: ReviewDay) -> Int {
        switch self {
        case .completed: return day.completed.count
        case .focus: return day.minutes
        case .unfinished: return day.unfinished.count
        case .reflections: return day.reflection == nil ? 0 : 1
        }
    }
    func format(_ value: Int) -> String { self == .focus ? Display.minutes(value) : value.formatted() }
    func spoken(_ value: Int) -> String {
        switch self {
        case .completed: return value == 1 ? "1 task completed" : "\(value) tasks completed"
        case .focus: return value == 1 ? "1 focus minute" : "\(value) focus minutes"
        case .unfinished: return value == 1 ? "1 open task" : "\(value) open tasks"
        case .reflections: return value == 1 ? "1 reflection" : "\(value) reflections"
        }
    }
}

struct ReviewMark: Identifiable {
    let day: Date
    let value: Int
    var id: Date { day }
}

/// The entire column is the button. Even the zero-height bar on an empty
/// day can be reached from the keyboard, or with the pointer near its label.
struct ReviewChart: View {
    let data: [ReviewMark]
    let metric: ReviewMetric
    var selected: Date?
    var compact = false
    let choose: (Date) -> Void
    @State private var hovering: Date?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let peak = max(1, data.map(\.value).max() ?? 0)
        GeometryReader { geo in
            let height = max(12, geo.size.height - (compact ? 43 : 53))
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(data) { row in
                    let picked = selected == row.day
                    let highlight = picked || hovering == row.day || (selected == nil && Calendar.current.isDateInToday(row.day))
                    let label = row.day.formatted(.dateTime.weekday(.wide).month().day())
                    Button { choose(row.day) } label: {
                        VStack(spacing: compact ? 6 : 8) {
                            Text(compact && metric == .focus ? "\(row.value)m" : metric.format(row.value))
                                .font(.system(size: compact ? 11 : 12, weight: .semibold)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.65).foregroundStyle(highlight ? .ink : .mutedInk)
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 5).fill(.wash)
                                RoundedRectangle(cornerRadius: 5).fill(metric.color.opacity(highlight || contrast == .increased ? 1 : 0.64))
                                    .frame(height: height * CGFloat(row.value) / CGFloat(peak))
                            }.frame(maxWidth: compact ? 36 : 42).frame(height: height)
                            Text(row.day, format: compact ? .dateTime.weekday(.abbreviated) : .dateTime.weekday(.abbreviated).day())
                                .font(.system(size: compact ? 11 : 12, weight: highlight ? .semibold : .regular))
                                .foregroundStyle(highlight ? .ink : .mutedInk).lineLimit(1).minimumScaleFactor(0.7)
                        }.frame(maxWidth: .infinity).contentShape(Rectangle())
                            .overlay(alignment: .bottom) {
                                if picked { Capsule().fill(metric.color).frame(width: 22, height: 2).offset(y: 4) }
                            }
                    }.buttonStyle(.plain).accessibilityAddTraits(picked ? .isSelected : [])
                        .onHover { hovering = $0 ? row.day : nil }
                        .accessibilityLabel(label).accessibilityValue(metric.spoken(row.value))
                        .accessibilityHint("Open this day’s review")
                        .help(label + "\n" + metric.spoken(row.value))
                }
            }.frame(height: geo.size.height)
        }
    }
}

struct ReviewWidget: View {
    @EnvironmentObject private var model: Workspace
    var body: some View {
        let tasks = model.enabled(.tasks)
        let focus = model.enabled(.focus)
        let metric: ReviewMetric = tasks ? .completed : focus ? .focus : .reflections
        let days = DailyActivity.series(through: model.now, tasks: tasks ? model.tasks : [],
                                        sessions: focus ? model.items(FocusSession.self) : [])
        let reflections = Set(!tasks && !focus ? model.items(DailyRecord.self).map(\.day) : [])
        let marks = days.map { day in
            ReviewMark(day: day.day, value: tasks ? day.completed.count : focus ? day.minutes : reflections.contains(day.day) ? 1 : 0)
        }
        let total = marks.reduce(0) { $0 + $1.value }
        let minutes = days.reduce(0) { $0 + $1.minutes }
        let section: PageSection = metric == .focus ? .reviewFocus : .main
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Button { model.go(.review, section: section) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(metric.format(total)).font(.system(size: 27, weight: .semibold, design: .rounded)).monospacedDigit()
                        Text(metric.rawValue.lowercased()).foregroundStyle(.mutedInk)
                    }
                }.buttonStyle(.plain).accessibilityLabel(metric.spoken(total)).help("Review all seven days")
                Spacer(minLength: 0)
                if tasks && focus {
                    Button { model.go(.review, section: .reviewFocus) } label: {
                        Label(Display.minutes(minutes), systemImage: "timer").foregroundStyle(.mutedInk).font(.system(size: 12))
                    }.buttonStyle(.plain).accessibilityLabel(ReviewMetric.focus.spoken(minutes)).help("Review finished sessions")
                }
            }.lineLimit(1).minimumScaleFactor(0.76)
            ReviewChart(data: marks, metric: metric, compact: true) { model.go(.review, date: $0, section: section) }
        }
    }
}

struct ReviewComparison: View {
    let report: ReviewWeek
    let metrics: [ReviewMetric]
    let metric: ReviewMetric
    let selected: Date?
    let compact: Bool
    let pick: (ReviewMetric, Bool) -> Void
    let choose: (Date) -> Void

    var body: some View {
        let layout = compact ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: 24))
        layout {
            if compact {
                HStack(spacing: 5) {
                    ForEach(metrics) { option in measure(option) }
                }
            } else {
                VStack(spacing: 5) {
                    HStack {
                        Text("Activity")
                        Spacer()
                        Text("7 days").frame(width: 80, alignment: .trailing)
                        Text("Prior 7 days").frame(width: 72, alignment: .trailing)
                    }.font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk).padding(.horizontal, 10)
                    ForEach(metrics) { option in measure(option) }
                }.frame(width: 300)
                Divider()
            }
            ReviewChart(data: report.days.map { ReviewMark(day: $0.day, value: metric.value($0)) },
                        metric: metric, selected: selected, choose: choose)
                .frame(height: compact ? 123 : 155)
        }.panel()
    }

    private func measure(_ option: ReviewMetric) -> some View {
        let active = option == metric
        let current = option.value(report.totals)
        let previous = option.value(report.previous)
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                             : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Button { pick(option, false) } label: {
                let main = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                                   : AnyLayout(HStackLayout(spacing: 4))
                main {
                    Label(option.rawValue, systemImage: option.symbol).font(.system(size: 13, weight: .medium))
                        .foregroundStyle(active ? option.color : .mutedInk)
                    if !compact { Spacer(minLength: 0) }
                    Text(option.format(current)).font(.system(size: 17, weight: .semibold, design: .rounded))
                }.frame(maxWidth: .infinity, minHeight: 25, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityLabel(option.spoken(current)).accessibilityHint("Show this week’s matching days and records")
                .help(option.definition)
            Button { pick(option, true) } label: {
                HStack(spacing: 6) {
                    if compact { Text("Prior 7 days") }
                    Text(option.format(previous))
                }.frame(width: compact ? nil : 72, height: compact ? 15 : 25, alignment: .trailing)
                    .font(.system(size: compact ? 11.5 : 13)).foregroundStyle(.mutedInk).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Review the prior seven days")
                .accessibilityLabel("Prior seven days, " + option.spoken(previous))
                .accessibilityHint("Show the previous week’s matching days and records")
        }.lineLimit(1).minimumScaleFactor(0.78).monospacedDigit()
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(active ? option.color.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 9))
    }
}
