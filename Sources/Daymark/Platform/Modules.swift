import SwiftUI
import DaymarkCore

enum ModuleID: String, CaseIterable, Identifiable, Codable, Sendable {
    case dashboard, tasks, planner, focus, review, library, research, agents, routines, projects, briefing, workspaceMap, forecast, habits, goals, canvas, people, proposals, proofs, tables, rehearsal, desks, show, questions, drafts, listening, transforms, writing, packs, diary, memory, watchlist, workshop, claims, dispatch, updates, paperReturn, before, days, figures, briefReview, trials, planB, returnWindows, waits, settings
    var id: String { rawValue }
    static var features: [ModuleID] { allCases.filter(\.optional) }
    var optional: Bool { self != .dashboard && self != .settings }
    var workspaceSection: Bool {
        switch self {
        case .library, .research, .agents, .routines, .projects, .workspaceMap, .canvas, .people, .proposals, .proofs, .tables, .rehearsal, .desks, .show, .questions, .drafts, .listening, .transforms, .writing, .packs, .diary, .memory, .watchlist, .workshop, .claims, .dispatch, .updates, .paperReturn, .before, .days, .figures, .briefReview, .trials, .planB, .returnWindows, .waits: return true
        default: return false
        }
    }
    var spec: (String, String, Color, String) {
        switch self {
        case .dashboard: return ("Dashboard", "square.grid.2x2", .brand, "Your widgets at a glance.")
        case .figures: return ("Bilingual figures", "number.square", .tide, "Compare quantities in Korean and English passages, check unit conversions and correct each occurrence.")
        case .briefReview: return ("Check the brief", "checklist.checked", .writingInk, "Link requirements to exact draft passages and spot missing work or extra promises after revisions.")
        case .paperReturn: return ("Paper return", "doc.viewfinder", .tide, "Print a checklist and review the marks on a photo or scan before completing tasks.")
        case .tasks: return ("Tasks", "checklist", .brand, "Capture ideas, group tasks by project and turn a big job into a checklist.")
        case .planner: return ("Planner", "calendar", .coral, "Time-block work by hand or preview a schedule that fits your day.")
        case .focus: return ("Focus", "timer", .iris, "Start a quiet work session with a task and keep a log of your time.")
        case .review: return ("Review", "chart.bar.xaxis", .good, "See what you finished and decide what to carry into tomorrow.")
        case .library: return ("Library", "books.vertical", .tide, "Connect notes, sources and tasks. Follow links on a map or in a list.")
        case .research: return ("Research", "text.magnifyingglass", .brand, "Collect articles, papers and notes. Save quotes and write an answer with citations.")
        case .agents: return ("Agents", "bubble.left.and.bubble.right", .iris, "Delegate a task to a model and follow each run and its usage.")
        case .routines: return ("Routines", "arrow.triangle.2.circlepath", .amber, "Schedule digests, check feeds and collect new GitHub stars.")
        case .projects: return ("Projects", "chart.bar.doc.horizontal", .tide, "See work across projects, set milestones and spot tasks at risk of missing them.")
        case .briefing: return ("Briefing", "sunrise", .amber, "Choose three priorities and review deadlines, blocked tasks and requests from agents.")
        case .goals: return ("Goals", "target", .iris, "Measure an outcome with live work and personal check-ins. Compare progress with the pace needed by a target date.")
        case .rehearsal: return ("Rehearsal", "rectangle.on.rectangle.angled", .rehearsal, "Turn passages into flashcards, practice from memory and check sources as they change.")
        case .people: return ("People", "person.2", .coral, "Keep conversation notes, track promises and see who needs a check-in.")
        case .habits: return ("Habits", "leaf", .good, "Check in on recurring goals by hand or use finished tasks and Focus time. Review progress across 13 weeks.")
        case .forecast: return ("Forecast", "chart.line.uptrend.xyaxis", .tide, "See open time after upcoming work and test whether a new task fits before its deadline.")
        case .workspaceMap: return ("Map", "point.3.connected.trianglepath.dotted", .tide, "Trace a task back to its sources, decisions, projects and agent runs. Explore one connection at a time.")
        case .canvas: return ("Canvas", "square.on.square", .tide, "Arrange tasks, projects, notes and questions on a freeform board. Draw arrows to explain how they fit together.")
        case .proposals: return ("Proposals", "doc.text.magnifyingglass", .iris, "Review changes from agents, choose which to keep and undo approved groups together.")
        case .proofs: return ("Proofs", "viewfinder", .iris, "Mark issues on screenshots. Compare the same area after a change and decide what’s fixed.")
        case .tables: return ("Table Lab", "tablecells", .tide, "Explore a CSV with interactive charts. See the rows behind a number and compare saved versions.")
        case .desks: return ("Desks", "macwindow.on.rectangle", .brand, "Gather files, websites and a Daymark view for a project. Review what opens each time.")
        case .show: return ("Run of show", "play.rectangle.on.rectangle", .showInk, "Time a rehearsal or live event, protect fixed cues and review cuts before the next deadline.")
        case .claims: return ("File claims", "folder.badge.person.crop", .tide, "Coordinate files across agent runs and review overlapping edits before work starts.")
        case .questions: return ("Questions", "bubble.left.and.exclamationmark.bubble.right", .tide, "Answer selected local workers together and see which ones collected the reply.")
        case .drafts: return ("Private drafts", "lock.doc", .tide, "Protect details before a rewrite. Review the new wording and restore the details on this Mac.")
        case .packs: return ("Reading packs", "books.vertical.fill", .iris, "Choose exact excerpts for an agent, preview a fixed MCP reader and check the citations in its reply.")
        case .updates: return ("Decision updates", "megaphone", .noticeInk, "Check who heard an older version of a decision and prepare a correction. No messages are sent.")
        case .before: return ("Before I start", "checkmark.shield", .beforeInk, "Bring a personal check or a confirmed lesson to Focus and agent requests with exact project and tag matches.")
        case .waits: return ("Waiting on whom?", "arrow.triangle.2.circlepath", .tide, "Trace handoffs, spot closed loops and test which alternative lets work resume.")
        case .trials: return ("Blind trials", "rectangle.split.2x1", .iris, "Compare prompts or models across repeated cases, score answers blind and inspect regressions.")
        case .returnWindows: return ("Return windows", "clock.arrow.circlepath", .returnInk, "Reserve two hands-on visits around an unattended job and see whether you can get back in time.")
        case .days: return ("Days together", "sun.max", .daysInk, "Find a shared break, compare leave allowances and review the work that would move.")
        case .planB: return ("Plan B", "calendar.badge.clock", .planBInk, "Compare possible event times and find work you can start before you know which one.")
        case .dispatch: return ("Dispatch", "point.topleft.down.curvedto.point.bottomright.up", .dispatchInk, "Plan a trip with multiple stops, compare travel times and reserve the outing in Planner.")
        case .watchlist: return ("Watchlist", "doc.on.doc", .watchInk, "Compare versions of a brief or Library note, check citations and turn changes into tasks.")
        case .memory: return ("Memory", "brain.head.profile", .memoryInk, "Find decisions and their sources, resolve conflicting information and review what agents remember.")
        case .diary: return ("Diary", "book.closed", .diaryInk, "Write about a day with prompts from your work, plans and memories. Review optional model suggestions.")
        case .listening: return ("Listening", "waveform", .tide, "Mark moments in local audio, follow WebVTT captions and turn quotes into research sources.")
        case .transforms: return ("Transforms", "wand.and.rays", .iris, "Edit by example. Turn pasted columns into labels, resolve ambiguous matches and reuse a rule.")
        case .writing: return ("Writing room", "text.book.closed", .writingInk, "Draft sections beside your sources, compare versions and compile Markdown with a bibliography.")
        case .workshop: return ("Workshop", "arrow.triangle.branch", .tide, "Turn checklists and meeting actions into tasks with reusable recipes. Review every task before creating it.")
        case .settings: return ("Settings", "gearshape", .mutedInk, "Make Daymark your own.")
        }
    }
    var title: String { spec.0 }
    var symbol: String { spec.1 }
    var color: Color { spec.2 }
    var explanation: String { spec.3 }
    var widgetTitle: String {
        switch self {
        case .listening: return "Listening room"
        case .tasks: return "Today"
        case .planner: return "Schedule"
        case .review: return "Last 7 days"
        case .library: return "Recent notes"
        case .workshop: return "Workshop recipes"
        case .transforms: return "Edit by example"
        case .workspaceMap: return "Workspace map"
        default: return title
        }
    }
    @MainActor @ViewBuilder var page: some View {
        switch self {
        case .dashboard: DashboardPage()
        case .figures: FigurePage()
        case .briefReview: BriefReviewPage()
        case .paperReturn: PaperReturnPage()
        case .tasks: TaskModule()
        case .planner: PlannerPage()
        case .focus: FocusPage()
        case .review: ReviewPage()
        case .library: LibraryPage()
        case .research: ResearchPage()
        case .agents: AgentsPage()
        case .routines: RoutinesPage()
        case .projects: ProjectsPage()
        case .briefing: BriefingPage()
        case .forecast: ForecastPage()
        case .habits: HabitsPage()
        case .canvas: CanvasPage()
        case .goals: GoalsPage()
        case .people: PeoplePage()
        case .rehearsal: RehearsalPage()
        case .workspaceMap: WorkspaceMapPage()
        case .proposals: ProposalsPage()
        case .proofs: ProofsPage()
        case .tables: TablesPage()
        case .desks: DeskPage()
        case .show: ShowPage()
        case .claims: FileClaimsPage()
        case .questions: QuestionsPage()
        case .drafts: PrivateDraftPage()
        case .memory: MemoryPage()
        case .updates: DecisionUpdatesPage()
        case .before: BeforePage()
        case .waits: WaitPage()
        case .trials: TrialsPage()
        case .returnWindows: ReturnWindowsPage()
        case .days: DaysTogetherPage()
        case .planB: PlanBPage()
        case .dispatch: DispatchPlanPage()
        case .watchlist: WatchlistPage()
        case .diary: DiaryPage()
        case .listening: ListeningPage()
        case .transforms: TransformPage()
        case .writing: WritingPage()
        case .packs: PacksPage()
        case .workshop: WorkshopPage()
        case .settings: SettingsPage()
        }
    }
    @MainActor @ViewBuilder var widget: some View {
        switch self {
        case .figures: FigureWidget()
        case .briefReview: BriefReviewWidget()
        case .paperReturn: PaperReturnWidget()
        case .tasks: TasksWidget()
        case .planner: PlannerWidget()
        case .focus: FocusWidget()
        case .review: ReviewWidget()
        case .library: LibraryWidget()
        case .research: ResearchWidget()
        case .agents: AgentsWidget()
        case .routines: RoutinesWidget()
        case .briefing: BriefWidget()
        case .forecast: ForecastWidget()
        case .habits: HabitWidget()
        case .canvas: CanvasWidget()
        case .goals: GoalsWidget()
        case .show: ShowWidget()
        case .claims: FileClaimWidget()
        case .questions: QuestionsWidget()
        case .writing: WritingWidget()
        case .people: PeopleWidget()
        case .workshop: WorkshopWidget()
        case .memory: MemoryWidget()
        case .updates: DecisionUpdatesWidget()
        case .before: BeforeWidget()
        case .waits: WaitWidget()
        case .trials: TrialsWidget()
        case .returnWindows: ReturnWidget()
        case .days: DaysTogetherWidget()
        case .planB: PlanBWidget()
        case .dispatch: DispatchPlanWidget()
        case .watchlist: WatchlistWidget()
        case .diary: DiaryWidget()
        case .listening: ListeningWidget()
        case .packs: PacksWidget()
        case .proofs: ProofsWidget()
        case .transforms: TransformWidget()
        case .tables: TablesWidget()
        case .rehearsal: RehearsalWidget()
        case .desks: DeskWidget()
        case .drafts: PrivateDraftWidget()
        case .workspaceMap: WorkspaceMapWidget()
        case .proposals: ProposalsWidget()
        case .projects: ProjectsWidget()
        default: EmptyView()
        }
    }
}
