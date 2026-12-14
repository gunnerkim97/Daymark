import SwiftUI
import DaymarkCore

enum ForecastMode: String, CaseIterable { case overview = "Overview", day = "Day", review = "Needs review", trial = "Try a task" }

struct ForecastPage: View {
    @EnvironmentObject private var model: Workspace
    @AppStorage(PlannerPreference.start) private var start = 540
    @AppStorage(PlannerPreference.end) private var end = 1020
    @State private var count = 7
    @State private var mode = ForecastMode.overview
    @State private var selected: Date?
    @State private var method = false
    @State private var hours = false
    @State private var minutes = 90
    @State private var deadline: Date?

    var body: some View {
        // The destination can change while availability is loading. Read both
        // values here so a delayed chart always receives the latest selection.
        let selectedDay = selected
        let activeMode = mode
        VStack(alignment: .leading, spacing: 14) {
            ModuleToolbar {
                Picker("Forecast period", selection: $count) {
                    Text("7 days").tag(7)
                    Text("14 days").tag(14)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 161)
                Spacer(minLength: 8)
                if model.enabled(.planner) {
                    Button("Working hours", systemImage: "clock") { hours = true }
                }
                IconButton("What the forecast includes", "info.circle") { method.toggle() }
                    .popover(isPresented: $method, arrowEdge: .bottom) { assumptions }
            }
            ForecastData(count: count) { report in
                GeometryReader { area in
                    let wide = area.size.width >= 896
                    let day = report.days.first { $0.id == selectedDay } ?? report.days[0]
                    if wide {
                        PageScroll {
                            HStack(alignment: .top, spacing: 16) {
                                overview(report, selected: day.id, wide: true)
                                VStack(alignment: .leading, spacing: 15) {
                                    picker(wide: true)
                                    details(report, day: day)
                                }.frame(maxWidth: .infinity, alignment: .leading).panel()
                                    .frame(width: min(425, area.size.width * 0.41))
                            }.padding(.bottom, 20)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                            picker(wide: false)
                            PageScroll {
                                Group {
                                    if activeMode == .overview {
                                        overview(report, selected: day.id, wide: false)
                                    } else {
                                        VStack(alignment: .leading, spacing: 12) {
                                            if activeMode == .day { selectDay(report, day: day) }
                                            details(report, day: day)
                                        }.frame(maxWidth: .infinity, alignment: .leading).panel()
                                    }
                                }.padding(.bottom, 16)
                            }.id(activeMode)
                        }
                    }
                }
            }
        }
        .onChange(of: model.location, initial: true) {
            guard model.page == .forecast else { return }
            selected = model.selectedDate
            mode = model.location.section == .forecastTrial ? .trial :
                model.location.section == .forecastConcerns ? .review : (selected != nil ? .day : .overview)
        }
        .onChange(of: count) {
            let last = Planner().addingDays(count - 1, to: model.now)
            if let selected, selected > last { self.selected = last }
            if let deadline, deadline > last { self.deadline = last }
        }
        .sheet(isPresented: $hours) {
            WorkHoursSheet(original: model.workHours, date: selected ?? model.now,
                           fallback: PlannerPreference.hours(start: start, end: end))
        }
    }

    private func overview(_ report: WorkloadForecast, selected: Date, wide: Bool) -> some View {
        ForecastOverview(report: report, selected: selected, mode: $mode, wide: wide) { date in
            self.selected = date
            mode = .day
        }.frame(maxWidth: .infinity)
    }

    private func picker(wide: Bool) -> some View {
        let active = Binding<ForecastMode>(get: { wide && mode == .overview ? .day : mode }, set: { mode = $0 })
        return Picker("Explore", selection: active) {
            ForEach(ForecastMode.allCases.filter { !wide || $0 != .overview }, id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: .infinity)
    }

    @ViewBuilder private func details(_ report: WorkloadForecast, day: WorkloadForecast.Day) -> some View {
        switch mode {
        case .overview, .day: ForecastDay(day: day, report: report, choose: tryOpening).id(day.id)
        case .review: ForecastConcerns(values: report.concerns)
        case .trial: ForecastTrial(report: report, minutes: $minutes, deadline: $deadline) { mode = .review }
        }
    }

    private func selectDay(_ report: WorkloadForecast, day: WorkloadForecast.Day) -> some View {
        let index = report.days.firstIndex { $0.id == day.id } ?? 0
        return HStack(spacing: 10) {
            IconButton("Previous day", "chevron.left") { if index > 0 { selected = report.days[index-1].id } }
                .disabled(index == 0)
            Text("Day \(index + 1) of \(report.days.count)").foregroundStyle(.mutedInk).monospacedDigit()
            IconButton("Next day", "chevron.right") { if index + 1 < report.days.count { selected = report.days[index+1].id } }
                .disabled(index + 1 == report.days.count)
            Spacer()
            Button("See overview") { mode = .overview }
        }
    }

    private func tryOpening(_ date: Date, _ duration: Int) {
        minutes = duration
        deadline = date
        mode = .trial
    }

    private var assumptions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("How the forecast works").font(.headline)
            Label("Booked time includes existing blocks and the gaps around them. Each minute counts once.", systemImage: "calendar")
            Label("Planner tries to place dated tasks, upcoming deadlines and their prerequisites. Work on hold stays out of suggestions.", systemImage: "square.stack.3d.up")
            Label("Open time is what remains. Trying another task keeps the suggested blocks in place. Your actual schedule stays unchanged.", systemImage: "clock")
            if model.weeklyHours == nil {
                let hours = PlannerPreference.hours(start: start, end: end)
                Text("Every day from \(Display.time(hours.lowerBound)) to \(Display.time(hours.upperBound)). Customize working hours to set breaks or days off.")
                    .foregroundStyle(.mutedInk)
            }
        }.font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).padding(18).frame(width: 340)
    }
}

private struct ForecastOverview: View {
    @EnvironmentObject private var model: Workspace
    let report: WorkloadForecast
    let selected: Date
    @Binding var mode: ForecastMode
    let wide: Bool
    let choose: (Date) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Display.minutes(report.openMinutes)).font(.system(size: 27, weight: .bold)).tracking(-0.7)
                    .monospacedDigit()
                Text("open").font(.system(size: 15, weight: .medium)).foregroundStyle(.mutedInk)
                Spacer(minLength: 4)
                let first = report.days[0].id
                let last = report.days[report.days.count - 1].id
                Text(first..<last, format: .interval.month(.abbreviated).day())
                    .foregroundStyle(.mutedInk).lineLimit(1)
            }
            TagFlow(gap: 10) {
                key("Open", .tide.opacity(0.5))
                key("Projected", .iris)
                key("Booked", .mutedInk)
                key("Elapsed", .wash)
            }
            ForEach(0..<(report.days.count / 7), id: \.self) { week in
                ForecastBars(days: Array(report.days.dropFirst(week * 7).prefix(7)), small: false,
                             selection: wide && (mode == .day || mode == .overview) ? selected : nil, choose: choose)
                    .frame(height: report.days.count == 7 ? 175 : 141)
            }
            Divider()
            HStack(spacing: 14) {
                metric("Still booked", value: Display.minutes(report.committedMinutes), color: .mutedInk)
                metric("Projected", value: Display.minutes(report.suggestedMinutes), color: .iris)
                metric("Longest slot", value: Display.minutes(report.days.map(\.longest).max() ?? 0), color: .tide)
            }
            disclosure
        }.panel()
    }

    private func key(_ label: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 11, height: 11)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.mutedInk.opacity(0.22)))
            Text(label).font(.system(size: 12)).foregroundStyle(.mutedInk)
        }.fixedSize()
    }

    private func metric(_ title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 12)).foregroundStyle(.mutedInk)
            Text(value).font(.system(size: 18, weight: .semibold)).monospacedDigit().foregroundStyle(color)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var disclosure: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !report.concerns.isEmpty {
                Button { mode = .review } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.amber)
                        Text(report.concerns.count == 1 ? "1 task needs review" : "\(report.concerns.count) tasks need review")
                            .fontWeight(.medium)
                        Spacer()
                        Image(systemName: "chevron.right").font(.callout).foregroundStyle(.mutedInk)
                    }.padding(10).background(.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain)
            }
            TagFlow(gap: 7) {
                InfoTag(report.proposalCount == 1 ? "1 task projected" : "\(report.proposalCount) tasks projected", symbol: "calendar", color: .iris, dense: true)
                    .help("Includes only suggestions for open tasks without a time.")
                if report.unscheduledCount > 0 {
                    InfoTag(report.unscheduledCount == 1 ? "1 inbox task excluded" : "\(report.unscheduledCount) inbox tasks excluded", symbol: "tray", color: .mutedInk, dense: true)
                }
                if model.calendarConnection.enabled && !model.calendarConnection.chosen.isEmpty {
                    InfoTag("Calendar included", symbol: "checkmark", color: .good, dense: true)
                }
                if report.request.gap > 0 {
                    InfoTag("\(report.request.gap) min gaps", color: .mutedInk, dense: true)
                }
            }
        }
    }
}
