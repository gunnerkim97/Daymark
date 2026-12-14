import DaymarkCore
import SwiftUI

/// Half-height widgets choose one destination or control. Keep the same
/// readings and routes as the full cards, including disabled dependencies.
struct WidgetGlance: View {
    @EnvironmentObject var model: Workspace
    let item: BoardItem
    let style: DashboardStyle

    var body: some View {
        Group {
            if let target = item.target { pinned(target) }
            else if style != .standard { alternative }
            else { moduleBody }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var moduleBody: some View {
        switch item.module {
        case .tasks: TodayGlance()
        case .workshop: WorkshopWidget(glance: true)
        case .claims: FileClaimWidget(glance: true)
        case .memory: MemoryWidget(glance: true)
        case .updates: DecisionUpdatesWidget(glance: true)
        case .before: BeforeWidget(glance: true)
        case .waits: WaitWidget(glance: true)
        case .trials: TrialsWidget(glance: true)
        case .days: DaysTogetherWidget(glance: true)
        case .planB: PlanBWidget(glance: true)
        case .returnWindows: ReturnWidget(glance: true)
        case .dispatch: DispatchPlanWidget(glance: true)
        case .watchlist: WatchlistWidget(glance: true)
        case .figures: FigureWidget(glance: true)
        case .briefReview: BriefReviewWidget(glance: true)
        case .paperReturn: PaperReturnWidget(glance: true)
        case .diary:
            let day = model.now
            let key = DiaryDay.key(day)
            let saved = model.items(DiaryEntry.self).contains { $0.dayKey == key }
            let draft = model.items(DiaryDraft.self).contains { $0.entry.dayKey == key }
            let label = draft ? "Continue draft" : saved ? "Read today" : "Write today"
            HStack(spacing: 12) {
                GlanceRecord(label, detail: day.formatted(.dateTime.weekday(.wide).month().day()),
                             symbol: draft || !saved ? "square.and.pencil" : "book", color: item.color) {
                    model.go(.diary, date: day)
                }
                IconButton("Writing suggestions for today", "text.bubble") {
                    model.go(.diary, date: day, section: .diarySuggestions)
                }
            }
        case .packs:
            let shelf = model.packShelf
            if shelf.rows.isEmpty { prompt("New reading pack", section: .packNew) }
            else {
                GlanceLabel("Packs to check", value: shelf.changed.count.formatted(),
                            symbol: shelf.changed.isEmpty ? "checkmark.circle" : "arrow.triangle.2.circlepath",
                            color: shelf.changed.isEmpty ? .good : .amber) {
                    model.go(.packs, section: .packChanges)
                }
            }
        case .planner: schedule
        case .focus: FocusGlance()
        case .review: ReviewGlance()
        case .library:
            if let note = model.libraryIndex.notes.first {
                GlanceRecord(note.title, detail: "Continue reading", symbol: "doc.text", color: item.color) {
                    model.go(.library, id: note.id)
                }
            } else { prompt("Start a note") }
        case .research:
            if let question = model.items(ResearchQuestion.self).first { research(question) }
            else { prompt("Start a question") }
        case .agents: agents
        case .routines: routines
        case .projects:
            let rows = RoadmapSummary.make(projects: model.projects, tasks: model.tasks, now: model.now)
            if let row = rows.min(by: { ($0.next?.date ?? .distantFuture) < ($1.next?.date ?? .distantFuture) }) {
                project(row)
            } else { prompt("Create a project") }
        case .briefing: briefing
        case .workspaceMap:
            WorkspaceMapSnapshot { graph in
                if let root = graph.suggestedRoot, graph.degree(of: root.id) > 0 {
                    GlanceRecord(root.title, detail: "Explore connections", symbol: "point.3.connected.trianglepath.dotted",
                                 color: item.color) { model.openMap(root.id) }
                } else { prompt("Explore the map") }
            }
        case .forecast:
            ForecastData(count: 7, glance: true) { report in
                if report.concerns.isEmpty {
                    GlanceLabel("Open time, 7 days", value: Display.minutes(report.openMinutes), symbol: "clock", color: item.color) {
                        model.go(.forecast)
                    }
                } else {
                    GlanceLabel("Needs review", value: report.concerns.count.formatted(), symbol: "flag", color: .amber) {
                        model.go(.forecast, section: .forecastConcerns)
                    }
                }
            }
        case .habits: habits
        case .goals:
            GoalData { values in
                if let progress = values.first(where: { !$0.goal.archived }) {
                    GlanceRecord(progress.goal.title, detail: progress.dayLabel, symbol: "target", color: item.color) {
                        model.go(.goals, id: progress.id)
                    }
                } else { prompt("Set a goal") }
            }
        case .people:
            PeopleData { report in
                if report.rows.isEmpty { prompt("Add a person") }
                else {
                    GlanceLabel("People due", value: (report.days.first?.count ?? 0).formatted(),
                                symbol: "calendar", color: item.color) { model.go(.people, section: .peopleDue) }
                }
            }
        default: studio
        }
    }

    @ViewBuilder private var schedule: some View {
        let planner = Planner()
        let day = planner.day(model.now, tasks: model.planningTasks)
        let minute = planner.minute(of: model.now)
        if let block = day.blocks.first(where: { $0.end > minute && !$0.item.isDone }) {
            Button {
                if CalendarBusySpan.isBlock(block.id) { model.go(.planner, id: block.id, date: day.date) }
                else { model.editTask(block.item) }
            } label: {
                HStack(spacing: 11) {
                    Capsule().fill(block.hasConflict ? Color.amber : item.color).frame(width: 4, height: 40)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(block.start <= minute ? "Now" : "Next block").font(.callout).foregroundStyle(.mutedInk)
                        Text(block.item.title).lineLimit(1).fontWeight(.semibold)
                    }
                    Spacer(minLength: 0)
                    Text(Display.time(block.start)).font(.system(size: 19, weight: .semibold)).monospacedDigit()
                        .fixedSize().foregroundStyle(item.color)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(block.item.title)
        } else if !model.calendarConnection.ready(for: day.date) {
            GlanceRecord("Check calendar", detail: model.calendarConnection.status, symbol: "exclamationmark.circle",
                         color: .amber) { model.go(.planner, date: day.date) }
        } else if day.blocks.isEmpty {
            prompt("Plan today")
        } else {
            GlanceLabel("Booked today", value: Display.minutes(day.bookedMinutes), symbol: "clock", color: item.color) {
                model.go(.planner, date: day.date)
            }
        }
    }

    @ViewBuilder private var agents: some View {
        let runs = model.items(AgentRun.self)
        if runs.isEmpty {
            prompt(model.items(AgentProfile.self).isEmpty ? "Choose a model" : "Start a run",
                   section: model.items(AgentProfile.self).isEmpty ? .connections : .main)
        } else {
            let active = runs.filter { !$0.status.isTerminal }
            let waiting = active.filter { $0.status == .blocked }
            HStack(spacing: 9) {
                GlanceCount("Active", active.count - waiting.count, color: item.color) { model.go(.agents, section: .activeAgents) }
                GlanceCount("Waiting", waiting.count, color: waiting.isEmpty ? .mutedInk : .amber) {
                    model.go(.agents, section: .waitingAgents)
                }
            }
        }
    }

    @ViewBuilder private var routines: some View {
        let jobs = model.items(Routine.self)
        let failed = jobs.filter { $0.status.needsAttention }
        if !failed.isEmpty {
            GlanceLabel("Needs attention", value: failed.count.formatted(), symbol: "exclamationmark.circle", color: .amber) {
                model.go(.routines, section: .latestFailures)
            }
        } else if let job = jobs.filter(\.enabled).min(by: Routine.scheduledOrder) {
            GlanceRecord(job.title, detail: job.nextLabel(model.now), symbol: "clock", color: item.color) {
                model.go(.routines, id: job.id)
            }
        } else { prompt(jobs.isEmpty ? "Set a routine" : "Review paused schedules") }
    }

    @ViewBuilder private var briefing: some View {
        let brief = model.briefing(model.now)
        if model.enabled(.tasks), let priority = brief.priorities.first(where: { !$0.isDone }) {
            GlanceRecord(priority.title, detail: "Next priority", symbol: "flag", color: item.color) {
                model.editTask(priority)
            }
        } else if !brief.plan.intention.isEmpty {
            GlanceRecord(brief.plan.intention, detail: "Today’s intention", symbol: "sunrise", color: item.color) {
                model.go(.briefing)
            }
        } else if let alert = brief.pending.first {
            GlanceRecord(alert.reason.title, detail: "Review alert", symbol: alert.reason.presentation.0,
                         color: alert.reason.presentation.1) { model.openBriefAlert(alert) }
        } else { prompt("Set today’s intention") }
    }

    private var habits: some View {
        HabitData(days: 7) { report in
            if report.rows.isEmpty { prompt("Start a habit") }
            else if report.due.isEmpty { prompt("See all habits") }
            else {
                HStack(spacing: 9) {
                    Button { model.go(.habits, date: report.today) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text("Met today").fontWeight(.medium)
                                Spacer(minLength: 0)
                                Text("\(report.completed) of \(report.due.count)").fontWeight(.semibold).monospacedDigit()
                            }.lineLimit(1)
                            WidgetMeter(fraction: Double(report.completed) / Double(report.due.count), color: .good)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if let row = report.due.first(where: { $0.current.state != .met }) {
                        Button { model.go(.habits, id: row.id, date: report.today) } label: {
                            HabitRing(item: row.item, day: row.current, size: 35)
                        }.buttonStyle(.plain).help(row.item.title)
                            .accessibilityLabel("Open " + row.item.title)
                    }
                }
            }
        }
    }

    func prompt(_ text: String, section: PageSection? = nil) -> some View {
        Button {
            if let section { model.go(item.module, section: section) }
            else { item.open(in: model) }
        } label: {
            HStack(spacing: 8) {
                Text(text).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold))
            }.foregroundStyle(item.color).padding(.horizontal, 12).frame(height: 40)
                .background(item.color.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private func pinned(_ target: UUID) -> some View {
        if item.title(in: model) == nil {
            Button("Remove unavailable pin", systemImage: "pin.slash") { model.adjustPin(item, add: false) }
        } else {
            switch item.module {
            case .tasks:
                if item.singleTask, let task = model.dependencies.items[target] {
                    HStack(spacing: 7) {
                        TaskCheck(task: task)
                        TaskMapState(item: task)
                        Spacer(minLength: 2)
                        Text(Display.minutes(task.duration)).font(.callout.monospacedDigit()).foregroundStyle(.mutedInk)
                        IconButton("Edit task", "pencil") { model.editTask(task) }
                    }
                } else if let view = model.taskView(id: target) {
                    let matches = view.filter(model.tasks, projects: model.projects, now: model.now)
                    GlanceLabel("Matching tasks", value: matches.count.formatted(), symbol: "checklist", color: view.taskViewTint) {
                        model.go(.tasks, id: target)
                    }
                }
            case .projects:
                let rows = RoadmapSummary.make(projects: model.projects, tasks: model.tasks, now: model.now)
                if let row = rows.first(where: { $0.id == target }) { project(row) }
            case .library:
                if let note = model.item(Note.self, id: target) {
                    let preview = note.libraryPreview()
                    Button { model.go(.library, id: target) } label: {
                        Text(preview.isEmpty ? "Open note" : preview).multilineTextAlignment(.leading)
                            .lineLimit(3).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            case .research:
                if let question = model.item(ResearchQuestion.self, id: target) { research(question) }
            default: EmptyView()
            }
        }
    }

    private func project(_ row: RoadmapSummary) -> some View {
        GlanceRecord(item.isPin ? row.next?.title ?? "Project plan" : row.project.name,
                     detail: row.next?.date.map { RoadmapDate.brief($0, relativeTo: row.today) }
                        ?? (row.count == 0 ? "Plan milestones" : "\(row.completed) of \(row.count) complete"),
                     symbol: row.next == nil ? "folder" : "calendar", color: .project(row.project.tint)) {
            model.go(.projects, id: row.id, date: row.next?.date)
        }
    }

    private func research(_ question: ResearchQuestion) -> some View {
        let notes = Dictionary(uniqueKeysWithValues: model.items(Note.self).map { ($0.id, $0) })
        let count = question.sourceIDs.count
        let read = question.reviewedCount(in: notes)
        return GlanceRecord(item.isPin ? "Sources" : question.title,
                            detail: count == 0 ? "Collect sources" : "\(read) of \(count) read",
                            symbol: "text.quote", color: item.color) { model.go(.research, id: question.id) }
    }
}
