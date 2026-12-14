import DaymarkCore
import SwiftUI

extension WidgetGlance {
    @ViewBuilder var alternative: some View {
        switch style {
        case .progress: StageGlance()
        case .workshopResults: WorkshopResultsWidget(glance: true)
        case .claimOwners: FileClaimWidget(owners: true, glance: true)
        case .memoryHistory: MemoryActivityWidget(glance: true)
        case .updateReplies: DecisionUpdatesWidget(glance: true, replies: true)
        case .beforeWeek: BeforeWidget(glance: true, week: true)
        case .waitReports: WaitWidget(glance: true, reports: true)
        case .trialResults: TrialsWidget(glance: true, results: true)
        case .daysPins: DaysTogetherWidget(glance: true, pins: true)
        case .planBList: PlanBWidget(glance: true, list: true)
        case .returnQueue: ReturnWidget(glance: true, queue: true)
        case .dispatchTrips: DispatchPlanWidget(glance: true, list: true)
        case .figureQueue: FigureWidget(glance: true, queue: true)
        case .briefChecks: BriefReviewWidget(glance: true, awaiting: true)
        case .paperReceipts: PaperReturnWidget(glance: true, history: true)
        case .watchTasks: WatchlistWidget(glance: true, followUps: true)
        case .month: month
        case .usage:
            let start = Planner().addingDays(-6, to: model.now)
            let runs = model.items(AgentRun.self)
            let key = DatedKey(source: model.stamp(AgentRun.self), date: start)
            WidgetProjection(key: key, compute: { ModelUsageSnapshot(runs: runs, start: start, calendar: key.calendar) }) { value in
                if value.totals.metered > 0 {
                    GlanceLabel("Tokens in 7 days", value: value.totals.totalTokens.formatted(), symbol: "chart.bar",
                                color: item.color) { model.go(.agents, section: .agentUsageModel(nil)) }
                } else { prompt("Check token reporting") }
            }
        case .decisions:
            let notes = model.items(Note.self)
            let key = DatedKey(source: model.stamp(Note.self), date: Calendar.current.startOfDay(for: model.now))
            WidgetProjection(key: key, compute: {
                DecisionWidgetSnapshot(notes: notes, now: key.date, calendar: key.calendar)
            }) { value in
                if let row = value.due.first ?? value.latest.first {
                    GlanceRecord(row.title, detail: row.due ? "Review due" : row.topic,
                                 symbol: "checkmark.seal", color: row.due ? .amber : item.color) {
                        model.openDecisions(row.id)
                    }
                } else { prompt("Record a decision") }
            }
        case .reading:
            let notes = model.items(Note.self)
            let receipts = model.items(ReadingReceipt.self)
            WidgetProjection(key: [model.stamp(Note.self), model.stamp(ReadingReceipt.self)], compute: {
                ReadingWidgetSnapshot(queue: ReadingQueue(notes: notes), receipts: receipts)
            }) { snapshot in
                if let entry = snapshot.all.rows.first {
                    GlanceRecord(entry.item.title, detail: "Next unread item", symbol: "book", color: item.color) {
                        if model.enabled(.library) { model.go(.routines, section: .readingEntry(entry.id)) }
                    }
                } else { prompt("Open reading list") }
            }
        case .estimates:
            let tasks = model.tasks, sessions = model.items(FocusSession.self)
            let key = DatedKey(source: model.stamp(WorkItem.self), date: Calendar.current.startOfDay(for: model.now),
                               related: model.stamp(FocusSession.self))
            WidgetProjection(key: key, compute: {
                TimeEstimateReport(through: key.date, tasks: tasks, sessions: sessions, calendar: key.calendar).totals
            }) { totals in
                if totals.compared > 0 {
                    let delta = totals.recordedSeconds - totals.estimatedSeconds
                    GlanceLabel("7 days vs plan", value: TimeEstimateDisplay.difference(delta), symbol: "clock",
                                color: delta > 0 ? .amber : item.color) {
                        model.go(.review, date: key.date, section: .reviewTime)
                    }
                } else { prompt("Open time log") }
            }
        case .sessionNotes, .habitHistory, .measures, .openings, .milestones, .highlights:
            WidgetDetail(item: item, glance: true)
        case .standard: EmptyView()
        }
    }

    private struct DatedKey: Equatable {
        let source: UUID?
        let date: Date
        var related: UUID?
        let calendar = Calendar.current
    }

    /// One week from the same month view, including the local first weekday.
    private var month: some View {
        let planner = Planner()
        let today = planner.calendar.startOfDay(for: model.now)
        let week = planner.calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let days = planner.days(starting: week, count: 7, tasks: model.planningTasks)
        return HStack(spacing: 3) {
            ForEach(days, id: \.date) { day in
                let selected = today == day.date
                let marked = day.bookedMinutes > 0 || !day.flexible.isEmpty || !day.due.isEmpty
                Button { model.go(.planner, date: day.date) } label: {
                    VStack(spacing: 4) {
                        Text(day.date, format: .dateTime.weekday(.narrow)).font(.system(size: 11)).foregroundStyle(.mutedInk)
                        Text(day.date, format: .dateTime.day()).font(.system(size: 13, weight: .semibold))
                            .monospacedDigit().foregroundStyle(selected ? item.color : .ink)
                        Capsule().fill(marked ? item.color : .clear).frame(width: 11, height: 3)
                    }.frame(maxWidth: .infinity).frame(height: 53)
                        .background(selected ? item.color.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain)
                    .accessibilityLabel(day.date.formatted(date: .complete, time: .omitted))
                    .accessibilityValue(Display.minutes(day.bookedMinutes) + " booked")
                    .help(day.date.formatted(date: .complete, time: .omitted))
            }
        }
    }
}

/// A stage count drills into exactly that group, even when it is empty.
/// Only sort a lane after someone selects it.
private struct StageGlance: View {
    @EnvironmentObject private var model: Workspace
    @State private var selected: TaskProgress?
    @State private var position = 0

    private struct Key: Equatable {
        let stamp: UUID?
        let stage: TaskProgress?
    }

    var body: some View {
        let tasks = model.tasks
        let key = Key(stamp: model.stamp(WorkItem.self), stage: selected)
        if let stage = selected {
            WidgetProjection(key: key, compute: {
                tasks.filter { !$0.isDone && $0.progress == stage }.sorted(by: WorkItem.plannedOrder)
            }) { matches in
                let index = min(position, max(0, matches.count - 1))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        IconButton("All stages", "chevron.left") { selected = nil }
                        Text(stage.label).fontWeight(.medium).lineLimit(1)
                        Spacer(minLength: 0)
                        if matches.count > 1 {
                            Text("\(index + 1) of \(matches.count)").font(.caption).monospacedDigit()
                                .foregroundStyle(.mutedInk)
                            IconButton("Next in \(stage.label)", "arrow.right") {
                                position = (index + 1) % matches.count
                            }
                        }
                    }.frame(height: 25)
                    if matches.isEmpty {
                        Button("Add to \(stage.label)", systemImage: "plus") {
                            var task = WorkItem(title: "")
                            task.progress = stage
                            model.modal = .task(task, isNew: true)
                        }.buttonStyle(.plain).foregroundStyle(.brand).frame(height: 25)
                    } else {
                        let task = matches[index]
                        Button { model.editTask(task) } label: {
                            HStack(spacing: 6) {
                                Text(task.title).lineLimit(1)
                                Spacer(minLength: 0)
                                Text(Display.minutes(task.duration)).font(.callout).monospacedDigit()
                                    .foregroundStyle(.mutedInk).fixedSize()
                            }.frame(height: 25).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(task.title)
                    }
                }
            }
        } else {
            WidgetProjection(key: key, compute: { TaskProgressSnapshot(tasks) }) { snapshot in
                HStack(spacing: 6) {
                    ForEach(TaskProgress.allCases, id: \.self) { stage in
                        let count = snapshot.lanes[stage]?.indices.count ?? 0
                        Button {
                            selected = stage
                            position = 0
                        } label: {
                            VStack(spacing: 2) {
                                Text(count.formatted()).font(.system(size: 16, weight: .semibold)).monospacedDigit()
                                Text(stage.label).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                            }.frame(maxWidth: .infinity).frame(height: 48)
                                .background(.wash, in: RoundedRectangle(cornerRadius: 9))
                        }.buttonStyle(.plain).accessibilityLabel(stage.label).accessibilityValue(count.formatted())
                            .help("Show \(stage.label) tasks")
                    }
                }
            }
        }
    }
}
