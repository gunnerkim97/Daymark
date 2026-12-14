import DaymarkCore
import SwiftUI

struct GlanceLabel: View {
    private let title: String
    private let value: String
    private let symbol: String
    private let color: Color
    private let action: () -> Void

    init(_ title: String, value: String, symbol: String, color: Color, action: @escaping () -> Void) {
        self.title = title
        self.value = value
        self.symbol = symbol
        self.color = color
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                GlanceIcon(symbol: symbol, color: color)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Text(title).font(.system(size: 13, weight: .medium)).fixedSize()
                        Spacer(minLength: 0)
                        amount.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 12)).foregroundStyle(.mutedInk).lineLimit(1)
                        amount.minimumScaleFactor(0.65)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.frame(maxHeight: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(value).help(title + "\n" + value)
    }

    private var amount: some View {
        Text(value).font(.system(size: 22, weight: .semibold)).monospacedDigit().lineLimit(1).foregroundStyle(color)
    }
}

struct GlanceRecord: View {
    private let title: String
    private let detail: String
    private let symbol: String
    private let color: Color
    private let action: () -> Void

    init(_ title: String, detail: String, symbol: String, color: Color, action: @escaping () -> Void) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.color = color
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                GlanceIcon(symbol: symbol, color: color)
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: title).font(.system(size: 14, weight: .semibold))
                        .lineLimit(2).multilineTextAlignment(.leading)
                    Text(verbatim: detail).font(.system(size: 12)).monospacedDigit().foregroundStyle(.mutedInk)
                }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).help(title + "\n" + detail)
    }
}

private struct GlanceIcon: View {
    let symbol: String
    let color: Color
    var body: some View {
        Image(systemName: symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(color)
            .frame(width: 36, height: 36)
            .background(color.opacity(0.085), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityHidden(true)
    }
}

struct GlanceCount: View {
    private let title: String
    private let value: Int
    private let color: Color
    private let action: () -> Void
    init(_ title: String, _ value: Int, color: Color, action: @escaping () -> Void) {
        self.title = title
        self.value = value
        self.color = color
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer(minLength: 0)
                Text(value.formatted()).font(.system(size: 17, weight: .semibold)).monospacedDigit()
            }.lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(color).padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 42)
                .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(value.formatted())
    }
}

struct TodayGlance: View {
    @EnvironmentObject private var model: Workspace
    @State private var cache = TaskListCache()

    var body: some View {
        let result = cache.read(in: model, scope: .today)
        let open = result.items.filter { !$0.isDone }
        VStack(alignment: .leading, spacing: 3) {
            if !result.items.isEmpty {
                Button { model.go(.tasks, date: model.now) } label: {
                    HStack {
                        Text("\(result.items.count - open.count) of \(result.items.count) done")
                        Spacer(minLength: 0)
                        Text(Display.minutes(result.remaining) + " left")
                    }.font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                        .lineLimit(1).monospacedDigit().contentShape(Rectangle())
                }.buttonStyle(.plain).help("Open today’s tasks")
            }
            if let next = open.first {
                TaskLine(task: next, compact: true)
            } else {
                Button { model.newTask(day: model.now) } label: {
                    Label("Add for today", systemImage: "plus")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(.brand)
                        .frame(maxWidth: .infinity).frame(height: 35)
                        .background(.brand.opacity(0.075), in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain)
            }
        }.frame(maxHeight: .infinity)
    }
}

struct FocusGlance: View {
    @EnvironmentObject private var model: Workspace

    var body: some View {
        let active = model.currentSession
        let minutes = model.prefs.focusMinutes
        HStack(spacing: 10) {
            Button { model.go(.focus) } label: {
                TimelineView(.periodic(from: .now, by: active?.resumedAt == nil ? 60 : 1)) { context in
                    let seconds = active?.remaining(at: context.date) ?? minutes * 60
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: active?.title ?? "Open focus")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk).lineLimit(1)
                        Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                            .accessibilityLabel("\(seconds / 60) minutes and \(seconds % 60) seconds left")
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
            }.buttonStyle(.plain)
            if let active {
                Button(active.paused ? "Resume" : "Pause", systemImage: active.paused ? "play.fill" : "pause.fill") {
                    model.changeFocus(active) { if $0.paused { $0.resume() } else { $0.pause() } }
                }.fixedSize()
            } else {
                Button("Start", systemImage: "play.fill") { model.startFocus(task: nil, minutes: minutes) }
                    .fixedSize()
            }
        }
    }
}

struct ReviewGlance: View {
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
        let section: PageSection = metric == .focus ? .reviewFocus : .main
        let total = marks.reduce(0) { $0 + $1.value }
        HStack(spacing: 10) {
            Button { model.go(.review, section: section) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(metric.format(total)).font(.system(size: 21, weight: .semibold))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    Text(metric.rawValue).font(.system(size: 11)).foregroundStyle(.mutedInk)
                }
            }.buttonStyle(.plain).accessibilityLabel(metric.spoken(total))
            GeometryReader { area in
                let peak = max(1, marks.map(\.value).max() ?? 1)
                let height = max(1, area.size.height - 22)
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(marks) { mark in
                        let name = mark.day.formatted(.dateTime.weekday(.wide).month().day())
                        Button { model.go(.review, date: mark.day, section: section) } label: {
                            VStack(spacing: 4) {
                                ZStack(alignment: .bottom) {
                                    RoundedRectangle(cornerRadius: 3).fill(.wash)
                                    RoundedRectangle(cornerRadius: 3).fill(metric.color)
                                        .frame(height: height * Double(mark.value) / Double(peak))
                                }.frame(height: height)
                                Text(mark.day, format: .dateTime.weekday(.narrow))
                                    .font(.system(size: 11)).foregroundStyle(.mutedInk)
                            }.frame(maxWidth: .infinity).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(name).accessibilityValue(metric.spoken(mark.value))
                            .help(name + "\n" + metric.spoken(mark.value))
                    }
                }.frame(height: area.size.height)
            }.frame(minWidth: 129)
        }
    }
}
