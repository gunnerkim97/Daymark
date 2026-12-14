import SwiftUI
import DaymarkCore

/// The widget and detail view share the same computation. Unrelated workspace
/// edits and view resizing don't rerun the planner. A stale result cannot
/// replace an updated calendar or a fresher set of tasks.
struct ForecastData<Content: View>: View {
    @Environment(\.widgetPreviewOnly) private var previewOnly
    @EnvironmentObject private var model: Workspace
    @AppStorage(PlannerPreference.start) private var start = 540
    @AppStorage(PlannerPreference.end) private var end = 1020
    @AppStorage(PlannerPreference.gap) private var gap = 0
    let count: Int
    var glance = false
    @ViewBuilder var content: (WorkloadForecast) -> Content
    private struct Input: Equatable {
        let tasks: UUID?
        let hours: UUID?
        let calendar: Date?
        let clock: Date
        let days: Int
        let gap: Int
        let fallback: Range<Int>
        let ready: Bool
    }
    @State private var cached: (Input, WorkloadForecast)?
    @State private var issue: String?

    var body: some View {
        let availability = model.calendarConnection
        let today = Calendar.current.startOfDay(for: model.now)
        let last = Planner().addingDays(count - 1, to: today)
        let ready = availability.ready(for: today) && availability.ready(for: last)
        let input = Input(tasks: model.stamp(WorkItem.self), hours: model.stamp(WorkHours.self),
                          calendar: availability.lastRead, clock: model.now, days: count,
                          gap: min(1440, max(0, gap)), fallback: PlannerPreference.hours(start: start, end: end),
                          ready: ready)
        Group {
            if !ready && glance {
                GlanceRecord("Calendar availability", detail: availability.status, symbol: "calendar", color: .amber) {
                    model.go(.settings, section: .calendars)
                }
            } else if !ready {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Calendar availability", systemImage: "calendar").font(.headline)
                    Text(availability.status).foregroundStyle(.mutedInk).lineLimit(3)
                    if !availability.loading {
                        Button("Calendar settings") { model.go(.settings, section: .calendars) }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else if let cached, cached.0 == input {
                content(cached.1)
            } else if let issue {
                Text(issue).foregroundStyle(.coral).lineLimit(glance ? 3 : nil).help(issue)
            } else {
                ProgressView("Checking openings").controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: last, initial: true) {
            guard !previewOnly else { return }
            availability.load(around: today)
            if !Calendar.current.isDate(today, equalTo: last, toGranularity: .month) {
                availability.load(around: last)
            }
        }
        .task(id: input) {
            guard input.ready, input != cached?.0 else { return }
            issue = nil
            let tasks = model.planningTasks
            let request = PlannerRequest(day: today, now: input.clock, days: count,
                                         start: input.fallback.lowerBound, end: input.fallback.upperBound,
                                         gap: input.gap, workHours: model.weeklyHours)
            let job = Task.detached(priority: .userInitiated) {
                try WorkloadForecast(tasks: tasks, request: request)
            }
            do {
                let value = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                guard !Task.isCancelled else { return }
                cached = (input, value)
            } catch is CancellationError { return }
            catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }
}

struct ForecastWidget: View {
    @EnvironmentObject private var model: Workspace

    var body: some View {
        ForecastData(count: 7) { report in
            VStack(alignment: .leading, spacing: 10) {
                Button { model.go(.forecast) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(Display.minutes(report.openMinutes)).font(.system(size: 22, weight: .semibold))
                            .monospacedDigit().tracking(-0.45)
                        Text("open").foregroundStyle(.mutedInk)
                        Spacer(minLength: 0)
                        InfoTag("7 days", color: .tide, dense: true)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                ForecastBars(days: report.days, small: true, selection: nil) { date in
                    model.go(.forecast, date: date)
                }
                if !report.concerns.isEmpty {
                    Button {
                        model.go(.forecast, section: .forecastConcerns)
                    } label: {
                        HStack(spacing: 7) {
                            InfoTag("\(report.concerns.count)", symbol: "exclamationmark.triangle", color: .amber)
                            Text("Needs review").foregroundStyle(.ink).lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                } else {
                    Button("Try a new task", systemImage: "clock.badge.questionmark") {
                        model.go(.forecast, section: .forecastTrial)
                    }.buttonStyle(.plain).foregroundStyle(.brand)
                }
            }.font(.system(size: 13))
        }
    }
}

struct ForecastBars: View {
    let days: [WorkloadForecast.Day]
    let small: Bool
    let selection: Date?
    let choose: (Date) -> Void

    var body: some View {
        let peak = max(days.map { $0.initial.totalMinutes }.max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: small ? 5 : 8) {
            ForEach(days) { day in
                let chosen = selection == day.id
                let description = explanation(day)
                Button { choose(day.id) } label: {
                    VStack(spacing: small ? 5 : 7) {
                        if !small {
                            Text(day.initial.off ? "Off" : Display.minutes(day.available))
                                .monospacedDigit().font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                .minimumScaleFactor(0.8).foregroundStyle(chosen ? .brand : .ink)
                        }
                        GeometryReader { box in
                            let scale = box.size.height / CGFloat(peak)
                            VStack(spacing: 0) {
                                Spacer(minLength: 0)
                                if day.initial.totalMinutes == 0 {
                                    Color.line.frame(height: 3)
                                } else {
                                    Color.wash.frame(height: scale * CGFloat(max(0, day.initial.totalMinutes - day.initial.remainingMinutes)))
                                    LinearGradient(colors: [.tide.opacity(0.38), .tide.opacity(0.23)], startPoint: .top, endPoint: .bottom)
                                        .frame(height: scale * CGFloat(day.available))
                                        .overlay(alignment: .top) {
                                            Color.tide.frame(height: min(3, scale * CGFloat(day.available)))
                                        }
                                    Color.iris.frame(height: scale * CGFloat(day.suggested))
                                    Color.mutedInk.opacity(0.75).frame(height: scale * CGFloat(day.committed))
                                }
                            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                                .clipShape(RoundedRectangle(cornerRadius: small ? 4 : 6, style: .continuous))
                        }.frame(maxWidth: small ? 47 : 90)
                        Group {
                            if small { Text(day.id, format: .dateTime.weekday(.abbreviated)) }
                            else { Text(day.id, format: .dateTime.weekday(.abbreviated).day()) }
                        }.font(.system(size: small ? 11 : 12, weight: chosen ? .bold : .regular))
                            .foregroundStyle(chosen ? .brand : .mutedInk).lineLimit(1).minimumScaleFactor(0.8)
                    }.padding(small ? 0 : 7).frame(maxWidth: .infinity)
                        .background(chosen ? Color.brand.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(chosen ? Color.brand.opacity(0.55) : .clear))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help(description)
                    .accessibilityLabel(description).accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }

    private func explanation(_ day: WorkloadForecast.Day) -> String {
        let label = day.id.formatted(date: .complete, time: .omitted)
        if day.initial.off { return "\(label)\nDay off" }
        return "\(label)\n\(Display.minutes(day.available)) open\n\(Display.minutes(day.suggested)) projected\n\(Display.minutes(day.committed)) reserved"
    }
}
