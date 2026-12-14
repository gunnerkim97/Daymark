import DaymarkCore
import SwiftUI

/// Style keys are stable across saved layouts. Unrecognized values are left
/// alone so older clients can still display and rearrange the rest of a board.
enum DashboardStyle: String, Sendable, Identifiable {
    case figureQueue
    case returnQueue
    case briefChecks
    case paperReceipts
    case standard, progress, month, usage, decisions, reading, estimates
    case memoryHistory, watchTasks
    case workshopResults, claimOwners, dispatchTrips, updateReplies, planBList
    case beforeWeek, daysPins, trialResults, waitReports
    case sessionNotes, habitHistory, measures, openings, milestones, highlights

    var id: String { rawValue }

    func title(for module: ModuleID) -> String {
        switch self {
        case .figureQueue: return "Figure queue"
        case .briefChecks: return "Ready to check"
        case .paperReceipts: return "Paper receipts"
        case .standard: return module.widgetTitle
        case .progress: return "Task board"
        case .month: return "Month"
        case .usage: return "Model usage"
        case .decisions: return "Decisions"
        case .reading: return "Reading list"
        case .estimates: return "Estimates"
        case .sessionNotes: return "Session notes"
        case .habitHistory: return "Habit history"
        case .measures: return "Goal measures"
        case .openings: return "Longest openings"
        case .milestones: return "Milestones"
        case .highlights: return "Highlights"
        case .workshopResults: return "Workshop results"
        case .claimOwners: return "File owners"
        case .memoryHistory: return "Briefing history"
        case .updateReplies: return "Waiting for replies"
        case .beforeWeek: return "Upcoming checks"
        case .waitReports: return "Delivery reports"
        case .trialResults: return "Trial results"
        case .returnQueue: return "Saved windows"
        case .daysPins: return "Pinned breaks"
        case .planBList: return "Saved comparisons"
        case .dispatchTrips: return "Trips"
        case .watchTasks: return "Follow-up tasks"
        }
    }

    func choice(for module: ModuleID) -> String {
        guard self == .standard else { return title(for: module) }
        switch module {
        case .agents: return "Live runs"
        case .updates: return "To tell"
        case .routines: return "Schedules"
        case .focus: return "Timer"
        case .research: return "Questions"
        case .projects: return "Progress"
        case .habits: return "Daily goals"
        case .goals: return "Progress"
        case .forecast: return "Free time"
        case .memory: return "Recent claims"
        case .watchlist: return "Changes"
        case .claims: return "Overlaps"
        case .paperReturn: return "Checklists"
        case .planB: return "Shared starts"
        case .returnWindows: return "Next return"
        case .dispatch: return "Next stop"
        default: return title(for: module)
        }
    }

    func explanation(for module: ModuleID) -> String {
        switch self {
        case .figureQueue: return "Jump to an exact figure in the next saved review, including unpaired quantities."
        case .briefChecks: return "Open a linked passage and decide whether it meets the requirement."
        case .paperReceipts: return "See tasks confirmed from printed checklists and open the group that changed them."
        case .standard:
            switch module {
            case .tasks: return "See today’s plan, check off tasks and add to your day."
            case .planner: return "Scan today’s time blocks and see what comes next."
            case .agents: return "Follow active runs and see which agents need you."
            case .library: return "Continue a recent note and follow its links."
            case .routines: return "See scheduled checks and follow up on any failures."
            case .review: return "See your activity each day and open that day’s review."
            default: return module.explanation
            }
        case .progress: return "Pick a stage to see its open tasks and total estimated time."
        case .month: return "Choose a day to open its plan. Underlines mark scheduled work."
        case .usage: return "Compare reported tokens by model and inspect the runs behind each total."
        case .decisions: return "Follow the latest choice for each topic or focus on reviews that are due."
        case .reading: return "Catch up on unread headlines and starred repositories from saved digests."
        case .sessionNotes: return "Add a note to a finished session or check where you left off."
        case .habitHistory: return "Open a check-in from the last seven days, including days with no entry."
        case .measures: return "Compare each measure with its target for the first active goal."
        case .openings: return "Check the longest free interval and total open time each day for the next week."
        case .milestones: return "Open a project on the date of an unfinished milestone."
        case .updateReplies: return "See which decision updates have been shared and still need acknowledgment."
        case .beforeWeek: return "Choose a day to review open checks for tasks planned or due that day."
        case .waitReports: return "Review new delivery reports and identify receipts that need a fresh check."
        case .trialResults: return "Open the exact wins, losses and ties in the latest revealed trial."
        case .daysPins: return "Compare leave days per person and displaced work for two pinned breaks."
        case .planBList: return "Open a saved decision or revisit the tasks you reserved."
        case .returnQueue: return "Review upcoming pairs and open a saved return time."
        case .dispatchTrips: return "Open the trip list or inspect a saved departure and its stops."
        case .watchTasks: return "Open a task created during a review or trace it back to the exact change."
        case .workshopResults: return "Open a task from an approved batch or revisit the full batch."
        case .claimOwners: return "See how many files each worker holds and choose a run to inspect its exact paths."
        case .memoryHistory: return "Compare estimated tokens with all indexed excerpts, then inspect a recent retrieval."
        case .highlights: return "Revisit a recent quote in its research source."
        case .estimates: return "Compare estimates with logged time for tasks finished in the last 7 days."
        }
    }

    @MainActor @ViewBuilder
    func content(for module: ModuleID) -> some View {
        switch self {
        case .figureQueue: FigureWidget(queue: true)
        case .briefChecks: BriefReviewWidget(awaiting: true)
        case .paperReceipts: PaperReturnWidget(history: true)
        case .standard: module.widget
        case .workshopResults: WorkshopResultsWidget()
        case .claimOwners: FileClaimWidget(owners: true)
        case .memoryHistory: MemoryActivityWidget()
        case .updateReplies: DecisionUpdatesWidget(replies: true)
        case .beforeWeek: BeforeWidget(week: true)
        case .waitReports: WaitWidget(reports: true)
        case .trialResults: TrialsWidget(results: true)
        case .daysPins: DaysTogetherWidget(pins: true)
        case .planBList: PlanBWidget(list: true)
        case .returnQueue: ReturnWidget(queue: true)
        case .dispatchTrips: DispatchPlanWidget(list: true)
        case .watchTasks: WatchlistWidget(followUps: true)
        case .progress: TaskProgressWidget()
        case .month: PlannerMonthWidget()
        case .usage: AgentUsageWidget()
        case .decisions: DecisionWidget()
        case .reading: ReadingWidget()
        case .estimates: EstimateWidget()
        case .sessionNotes, .habitHistory, .measures, .openings, .milestones, .highlights:
            WidgetDetail(item: BoardItem(module))
        }
    }

    @MainActor
    func open(_ module: ModuleID, in model: Workspace) {
        switch self {
        case .progress: model.go(.tasks, section: .progressBoard)
        case .updateReplies: model.go(.updates, section: .updatesWaiting)
        case .beforeWeek: model.go(.before, section: .beforeWeek)
        case .standard where module == .days: model.openNextDays()
        case .standard where module == .waits: model.openWaitBoard(reports: false)
        case .waitReports: model.openWaitBoard(reports: true)
        case .standard where module == .trials: model.openTrial(results: false)
        case .trialResults: model.openTrial(results: true)
        case .daysPins: model.go(.days, section: .daysCompare)
        case .planBList: model.go(.planB, section: .planBList)
        case .standard where module == .returnWindows: model.openNextReturn()
        case .returnQueue: model.go(.returnWindows)
        case .dispatchTrips: model.go(.dispatch, section: .dispatchTrips)
        case .figureQueue: model.go(.figures, section: .figureRows(.pending))
        case .briefChecks: model.go(.briefReview, section: .briefRows(.awaiting, nil))
        case .paperReceipts: model.go(.paperReturn, section: .paperConfirmed)
        case .watchTasks: model.go(.watchlist, section: .watchTasks)
        case .workshopResults: model.go(.workshop, section: .workshopHistory)
        case .claimOwners: model.go(.claims, section: .claims(.owners))
        case .memoryHistory: model.go(.memory, section: model.memoryPolicy?.enabled == true ? .memoryLog : .memorySettings)
        case .usage: model.go(.agents, section: .agentUsageModel(nil))
        case .decisions: model.openDecisions()
        case .reading: model.go(.routines, section: .readingQueue)
        case .estimates: model.go(.review, section: .reviewTime)
        case .sessionNotes, .habitHistory, .measures, .openings, .milestones, .highlights: model.go(module)
        case .standard, .month: model.go(module, date: [.tasks, .planner].contains(module) ? model.now : nil)
        }
    }
}

extension BoardItem {
    var styles: [DashboardStyle] {
        guard !isPin else { return [.standard] }
        switch module {
        case .figures: return [.standard, .figureQueue]
        case .briefReview: return [.standard, .briefChecks]
        case .paperReturn: return [.standard, .paperReceipts]
        case .tasks: return [.standard, .progress]
        case .planner: return [.standard, .month]
        case .agents: return [.standard, .usage]
        case .library: return [.standard, .decisions]
        case .routines: return [.standard, .reading]
        case .review: return [.standard, .estimates]
        case .focus: return [.standard, .sessionNotes]
        case .habits: return [.standard, .habitHistory]
        case .goals: return [.standard, .measures]
        case .forecast: return [.standard, .openings]
        case .projects: return [.standard, .milestones]
        case .research: return [.standard, .highlights]
        case .workshop: return [.standard, .workshopResults]
        case .claims: return [.standard, .claimOwners]
        case .memory: return [.standard, .memoryHistory]
        case .updates: return [.standard, .updateReplies]
        case .before: return [.standard, .beforeWeek]
        case .waits: return [.standard, .waitReports]
        case .trials: return [.standard, .trialResults]
        case .days: return [.standard, .daysPins]
        case .planB: return [.standard, .planBList]
        case .returnWindows: return [.standard, .returnQueue]
        case .dispatch: return [.standard, .dispatchTrips]
        case .watchlist: return [.standard, .watchTasks]
        default: return [.standard]
        }
    }
}

extension Preferences {
    /// Both the layout and its editor need to agree on which missing
    /// modules block a second view.
    func missingWidgetDependencies(_ module: ModuleID) -> [ModuleID] {
        let required: [ModuleID]
        switch module {
        case .routines, .updates: required = [.library]
        case .watchlist, .paperReturn, .before: required = [.tasks]
        case .workshop: required = [.library, .tasks]
        case .returnWindows: required = [.tasks, .planner]
        case .review: required = [.tasks, .focus]
        default: return []
        }
        return required.filter(disabled.contains)
    }

    func styles(_ item: BoardItem) -> [DashboardStyle] {
        if disabled.contains(item.module) || !missingWidgetDependencies(item.module).isEmpty { return [.standard] }
        return item.styles
    }

    func style(_ item: BoardItem) -> DashboardStyle {
        guard !item.isPin else { return .standard }
        let options = styles(item)
        let saved = widgetStyles?[item.module.rawValue].flatMap(DashboardStyle.init)
        let primary = saved.flatMap { options.contains($0) ? $0 : nil } ?? .standard
        if item.isCompanion { return options.first { $0 != primary } ?? .standard }
        return primary
    }

    mutating func setStyle(_ style: DashboardStyle, for item: BoardItem) {
        guard item.isMain, item.styles.count > 1, item.styles.contains(style) else { return }
        var values = widgetStyles ?? [:]
        values[item.module.rawValue] = style == .standard ? nil : style.rawValue
        widgetStyles = values.isEmpty ? nil : values
    }
}

/// A preview owns a draft. Applying the draft changes just this widget and
/// fails if the live widget changed while the editor was open.
struct WidgetAppearance: Equatable {
    let item: BoardItem
    var style: DashboardStyle
    var size: WidgetSize
    var visible: Bool
    let hasCompanion: Bool
    var wide: Bool {
        get { size.columns == 2 }
        set { if newValue != wide { size = size.togglingWidth } }
    }

    init(_ item: BoardItem, in prefs: Preferences) {
        self.item = item
        style = prefs.style(item)
        size = prefs.size(item)
        hasCompanion = prefs.hasCompanion(item)
        visible = prefs.shown(item)
    }

    func applying(to prefs: Preferences) -> Preferences {
        var updated = prefs
        if prefs.style(item) != style { updated.setStyle(style, for: item) }
        if updated.size(item) != size { updated.setSize(size, for: item) }
        updated.show(item, visible: visible)
        return updated
    }
}

extension Workspace {
    func changeWidget(_ original: WidgetAppearance, to draft: WidgetAppearance) throws {
        guard original != draft else { return }
        try saveAppearance(draft, replacing: original)
        toast("Updated the \(draft.item.module.title) widget") { [weak self] in
            guard let self else { return }
            do { try self.saveAppearance(original, replacing: draft) }
            catch { self.toast(error.localizedDescription) }
        }
    }

    /// The editor and Undo operate on one widget. Read the current settings
    /// in the transaction so unrelated changes survive a second writer.
    private func saveAppearance(_ next: WidgetAppearance, replacing previous: WidgetAppearance) throws {
        defer { reload() }
        try db.transaction {
            let item = next.item
            let current = try db.get(Preferences.self, id: prefs.id) ?? prefs
            guard item == previous.item, current.board.contains(item), current.available(item),
                  current.styleChoices(item).contains(next.style), current.sizes(item).contains(next.size),
                  WidgetAppearance(item, in: current) == previous else {
                throw DaymarkError("This widget has changed. Reopen the editor to see the latest version.")
            }
            try db.save(next.applying(to: current))
        }
    }
}

/// Inputs are immutable snapshots. Recompute when the relevant records, clock
/// boundary or Calendar overlay changes, avoiding a sort on each resize.
struct WidgetProjection<Key: Equatable, Value: Sendable, Content: View>: View {
    let key: Key
    let compute: @Sendable () -> Value
    @ViewBuilder var content: (Value) -> Content
    @State private var cached: (Key, Value)?

    var body: some View {
        Group {
            if let cached, cached.0 == key { content(cached.1) }
            else { ProgressView().controlSize(.small).accessibilityLabel("Updating widget").frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: key) {
            if let cached, cached.0 == key { return }
            let job = Task.detached(priority: .userInitiated, operation: compute)
            let value = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            if !Task.isCancelled { cached = (key, value) }
        }
    }
}
