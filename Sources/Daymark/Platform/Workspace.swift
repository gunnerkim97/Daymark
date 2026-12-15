import SwiftUI
import UserNotifications
import DaymarkCore

enum Appearance: String, CaseIterable, Codable {
    case system, light, dark
    var scheme: ColorScheme? {
        switch self { case .light: return .light; case .dark: return .dark; case .system: return nil }
    }
}
enum NavigationLayout: String, CaseIterable, Codable { case automatic, sidebar, horizontal }

struct Preferences: Record {
    static let kind = "preferences"
    var id = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    var appearance = Appearance.system
    var layout = NavigationLayout.automatic
    var disabled: Set<ModuleID> = []
    static let firstBoard: [ModuleID] = [.tasks, .planner, .focus, .review, .library, .research, .agents, .routines]
    var hiddenWidgets = Set(ModuleID.features).subtracting(Self.firstBoard)
    var wideWidgets: Set<ModuleID> = [.tasks]
    var pins: [WidgetPin]?
    var widgetStyles: [String: String]?
    var widgetSizes: [String: String]?
    var widgetPositions: [Int: [String: WidgetPosition]]?
    var order = ModuleID.features
    var focusMinutes = 25
    var dailyMinutes = 360
    var alerts = false
    var showDate = true
    var showTips = true
    var canvasBoardID: UUID?
    var showMenuBar: Bool?
    var showAgentMenuBar: Bool?
    var rehearsalLimit: Int?
    var rehearsalDeckLimits: [String: Int]?
    var favoriteModules: [ModuleID]?
    var foldedSidebarGroups: Set<SidebarGroup>?
    var widgets: [ModuleID] {
        let sorted = order + ModuleID.features.filter { !order.contains($0) }
        return sorted.filter { !hiddenWidgets.contains($0) && !disabled.contains($0) }
    }
}

enum Modal: Identifiable {
    case task(WorkItem, isNew: Bool, projectName: String? = nil), capture, search, project(Project), examples, shortcuts, guide, board
    case moduleBrowser
    case paper(Date)
    case mcpTools
    case handoff(UUID?)
    case playbooks(UUID?)
    case decision(DecisionDraft)
    case projectPlan(AgentRun?)
    case recall(String, note: UUID? = nil, task: UUID? = nil, project: UUID? = nil)
    case divide(WorkItem), fit(Date, UUID?, endingAt: Int? = nil), meeting(MeetingDraft), views, selection(String), selectedNote(Note)
    case todayCapture(String)
    case copyReminders(UUID?)
    case batch(UUID?, String), triage(UUID?), templates([WorkItem], UUID?), team(UUID?)
    var id: String {
        switch self {
        case .task(let item, _, _): return "task-\(item.id)"
        case .capture: return "capture"
        case .todayCapture: return "todayCapture"
        case .moduleBrowser: return "moduleBrowser"
        case .paper: return "paper"
        case .mcpTools: return "mcpTools"
        case .handoff: return "handoff"
        case .search: return "search"
        case .project(let project): return "project-\(project.id)"
        case .examples: return "examples"
        case .guide: return "guide"
        case .shortcuts: return "shortcuts"
        case .board: return "board"
        case .selection: return "selection"
        case .decision(let draft): return "decision-" + draft.id.uuidString
        case .projectPlan: return "projectPlan"
        case .recall: return "recall"
        case .divide(let task): return "divide-" + task.id.uuidString
        case .fit: return "fit"
        case .meeting(let draft): return "meeting-\(draft.id)"
        case .views: return "views"
        case .selectedNote: return "selectedNote"
        case .copyReminders: return "copyReminders"
        case .batch: return "batch"
        case .triage: return "triage"
        case .team: return "team"
        case .playbooks: return "playbooks"
        case .templates: return "templates"
        }
    }
}
enum PageSection: Equatable {
    case figureNew, figureRows(FigureFilter), figureAt(FigureAddress, UUID, FigureFilter)
    case briefRows(BriefFilter, UUID?), briefSelection(UUID), briefOutside, briefNew
    case workshopStep(WorkshopStage), workshopHistory, workshopNew
    case paperPending, paperConfirmed, paperBatch(UUID), newPaper
    case citation(UUID)
    case transformPaste, transformSample, transformTable(UUID, UUID)
    case tableFinding(UUID, String?)
    case proofIssue(UUID)
    case listeningClip(UUID, visit: UUID? = nil), listeningOpen(UUID)
    case canvasCard(UUID), canvasItems, canvasArrows
    case agentUsageModel(String?)
    case readingEntry(UUID)
    case mapItem(WorkReference)
    case forecastTrial, forecastConcerns
    case showCue(UUID), newShow, showHistory(UUID)
    case peopleDue, peoplePromised, peopleWaiting
    case claims(FileClaimDestination)
    case questions(QuestionShelf), questionGuide, questionFromWorker
    case writingSection(UUID), writingReview, writingCheck, writingRead, writingNew, writingVersions, writingSources
    case packNew, packChanges, packAnswer
    case diaryFind, diarySuggestions
    case updatesNeeded, updatesWaiting, updatesMember(UUID)
    case beforeWeek, beforeReviewed, beforeRules, beforeNew
    case waitNew, waitState(WaitState), waitReports, waitFilter(WaitReportScope), waitDelivery(UUID)
    case trialNew, trialImport, trialCases(TrialFilter), trialCase(UUID)
    case returnNew, returnExample, returnEdit
    case daysNew, daysTrial, daysPlans, daysCompare, daysImpact
    case planBList, planBNew, planBOption(PlanBOption.Key)
    case dispatchNew, dispatchTrips, dispatchVisit(UUID)
    case watchNew, watchPending, watchTasks, watchAllTasks, watchChange(UUID, Int)
    case researchHighlight(UUID)
    case memoryHome, memoryReview, memoryConflicts, memorySources, memoryAtlas, memoryLog, memoryFact(String), memoryReceipt(UUID), memorySettings
    case deskNew
    case rehearsalScope(RehearsalIndex.Scope), rehearsalStart, rehearsalNew, rehearsalLog(Date?)
    case progressBoard, readingQueue, decisionLog, taskMap, reviewTime, reviewFocus, workerStatus, agentTeam, agentUsage
    case main, inbox, activeAgents, waitingAgents, connections, latestFailures, enabledSchedules, pausedSchedules, thisMac, modules, dataTools, appearance, calendars
}
struct Location: Equatable {
    var page: ModuleID
    var id: UUID?
    var date: Date?
    var section = PageSection.main
}
struct PageVisit: Equatable {
    var location: Location
    var repeatID: UUID?
}
struct Notice: Identifiable {
    let id = UUID()
    let message: String
    var undo: (() -> Void)?
}

@MainActor
final class Workspace: ObservableObject {
    let db: Database
    lazy var diaryNotebook = DiaryNotebook()
    let figureDesk = FigureDesk()
    let memoryShelf = MemoryShelf()
    let calendarConnection = CalendarIntegration()
    var presentShowPanel: (() -> Void)?
    #if DEBUG
    var showFixtureTime: Date?
    #endif
    var showMiniFocus: ((UUID?) -> Void)?
    @Published var location = Location(page: .dashboard)
    @Published var modal: Modal?
    @Published var notice: Notice?
    @Published var errorText: String?
    @Published var now = Date()
    @Published var prefs = Preferences() {
        didSet {
            if !enabled(.figures), oldValue.disabled != prefs.disabled { figureDesk.clear() }
            if !enabled(.drafts), privateDraft.active { privateDraft.clear() }
            if !enabled(.agents), oldValue.disabled != prefs.disabled { privateDraft.agentsOff() }
            if prefs.disabled.contains(.transforms) && !oldValue.disabled.contains(.transforms) { transformSession.clear() }
            if prefs.disabled.contains(.tables) && !oldValue.disabled.contains(.tables) { transformSession.hideTables() }
            guard !reading, oldValue != prefs else { return }
            do {
                try db.save(prefs)
                cache.removeValue(forKey: Preferences.kind)
                validated.remove(Preferences.kind)
                if prefs.disabled != oldValue.disabled { refreshMemory() }
                if !enabled(page) { go(.dashboard) }
                if prefs.alerts != oldValue.alerts || prefs.disabled != oldValue.disabled {
                    reconcileReminders()
                    scheduleFocusAlert()
                }
            } catch { report(error) }
        }
    }
    @Published private var repeatID: UUID?
    var pageVisit: PageVisit { PageVisit(location: location, repeatID: repeatID) }
    @Published private(set) var revision = 0
    @Published private(set) var history: [Location] = []
    @Published var editingDashboard = false
    @Published var sidebarCollapsed = false
    private var reading = false
    private var version: Int64 = -1
    private var cache: [String: Any] = [:]
    private var validated = Set<String>()
    private var sourceTimeZone = TimeZone.current
    private var lastReminderState: [Reminder]?
    private var notificationTask: Task<Void, Never>?
    private var lastFocusAlert: FocusAlert?
    private var focusAlertTask: Task<Void, Never>?
    private var dismissNotice: Task<Void, Never>?
    private var lastMinute = -1
    var page: ModuleID { location.page }
    var selection: UUID? { location.id }
    var selectedDate: Date? { location.date }
    var tasks: [WorkItem] { items(WorkItem.self) }
    private var sortedProjects: (version: UUID, values: [Project])?
    var packCache: (revision: Int, disabled: Set<ModuleID>, shelf: PackShelf)?
    var questionCache: (posts: UUID, runs: UUID, value: QuestionIndex)?
    var menuAgentCache: (runs: UUID, summaries: UUID, value: AgentMenuReport)?
    let transformSession = TransformSession()
    let mapCache = WorkspaceMapCache()
    let rehearsalCache = RehearsalCache()
    let privateDraft = PrivateDraftSession()
    lazy var writingRoom = WritingSession(self)
    let taskList = TaskListCache()
    private var dependencyCache: (version: UUID, graph: TaskDependencies)?
    private var openCounts: (version: UUID, values: [UUID?: Int])?
    var projects: [Project] {
        let raw = items(Project.self)
        guard let stamp = stamp(Project.self) else { return raw }
        if let saved = sortedProjects, saved.version == stamp { return saved.values }
        let values = raw.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        sortedProjects = (stamp, values)
        return values
    }

    // A widget, the reader and context pickers share one immutable graph.
    // Another record kind or a minute tick cannot change written links.
    private var libraryCache: (version: UUID, index: LibraryIndex)?
    var libraryIndex: LibraryIndex {
        guard let version = stamp(Note.self) else { return LibraryIndex(notes: []) }
        if let saved = libraryCache, saved.version == version { return saved.index }
        let index = LibraryIndex(notes: items(Note.self))
        libraryCache = (version, index)
        return index
    }

    private var decisionCache: (version: UUID, log: DecisionIndex)?
    var decisions: DecisionIndex {
        guard let version = stamp(Note.self) else { return DecisionIndex(notes: []) }
        if let saved = decisionCache, saved.version == version { return saved.log }
        let log = DecisionIndex(notes: items(Note.self))
        decisionCache = (version, log)
        return log
    }
    func openDecisions(_ id: UUID? = nil) { go(.library, id: id, section: .decisionLog) }

    var dependencies: TaskDependencies {
        guard let version = stamp(WorkItem.self) else { return TaskDependencies([]) }
        if let saved = dependencyCache, version == saved.version { return saved.graph }
        let graph = TaskDependencies(tasks)
        dependencyCache = (version, graph)
        return graph
    }

    private var cycleCache: (version: UUID, loop: [WorkItem])?
    var prerequisiteLoop: [WorkItem] {
        guard let version = stamp(WorkItem.self) else { return [] }
        if let saved = cycleCache, version == saved.version { return saved.loop }
        let loop = dependencies.firstCycle()
        cycleCache = (version, loop)
        return loop
    }

    func openTaskCount(in project: UUID? = nil) -> Int {
        let all = tasks
        guard let stamp = stamp(WorkItem.self) else { return 0 }
        if openCounts?.version != stamp {
            var counts = [UUID?: Int]()
            for task in all where !task.isDone {
                counts[nil, default: 0] += 1
                if let id = task.projectID { counts[id, default: 0] += 1 }
            }
            openCounts = (stamp, counts)
        }
        return openCounts?.values[project] ?? 0
    }

    /// The underlying snapshot identity also changes on deletion and travel.
    func stamp<T: Record>(_ type: T.Type) -> UUID? {
        if !validated.contains(T.kind) { _ = items(type) }
        return (cache[T.kind] as? RecordSnapshot<T>)?.identity
    }

    init(database: Database) {
        self.db = database
        reload()
    }

    func tick() {
        let instant = Date()
        if version != db.version || sourceTimeZone != TimeZone.current { reload() }
        let minute = Int(instant.timeIntervalSince1970 / 60)
        if minute != lastMinute {
            if lastMinute >= 0 { refreshMemory(scheduled: true) }
            lastMinute = minute
            now = instant
            if prefs.alerts { reconcileReminders() }
        }
    }
    func reload() {
        reading = true
        version = db.version
        validated.removeAll(keepingCapacity: true)
        sourceTimeZone = TimeZone.current
        if var stored = items(Preferences.self).first {
            stored.includeNewWidgets()
            if stored != prefs { prefs = stored }
        }
        revision &+= 1
        reading = false
        refreshMemory()
        // A reload can restore different grants or a timer started by
        // another client. Reconcile empty plans too, to cancel old alerts.
        reconcileReminders()
        scheduleFocusAlert()
    }
    /// The first lookup may reach records that have never been displayed.
    /// Keep SQLite decoding out of the key-event path. A concurrent read,
    /// reload or cancellation wins over a late background snapshot.
    func prepareSearchRecords<T: Record>(_ type: T.Type, for expectedRevision: Int) async throws {
        try Task.checkCancellation()
        guard expectedRevision == revision else { throw CancellationError() }
        if validated.contains(T.kind) { return }
        let previous = cache[T.kind] as? RecordSnapshot<T>
        let zone = TimeZone.current
        let snapshot = try await Task.detached(priority: .userInitiated) { [db] in
            try db.snapshot(type, updating: previous)
        }.value
        try Task.checkCancellation()
        guard expectedRevision == revision, TimeZone.current == zone else { throw CancellationError() }
        if !validated.contains(T.kind) {
            cache[T.kind] = snapshot
            validated.insert(T.kind)
        }
    }

    func items<T: Record>(_ type: T.Type) -> [T] {
        let previous = cache[T.kind] as? RecordSnapshot<T>
        if validated.contains(T.kind) { return previous?.items ?? [] }
        validated.insert(T.kind)
        do {
            let snapshot = try db.snapshot(type, updating: previous)
            cache[T.kind] = snapshot
            return snapshot.items
        } catch {
            cache.removeValue(forKey: T.kind)
            Task { @MainActor in self.report(error) }
            return []
        }
    }
    func item<T: Record>(_ type: T.Type, id: UUID) -> T? {
        items(type).first { $0.id == id }
    }
    @discardableResult func write(_ operation: (Database) throws -> Void) -> Bool {
        do {
            try db.transaction { try operation(db) }
            reload()
            return true
        } catch {
            report(error)
            return false
        }
    }
    @discardableResult func save<T: Record>(_ item: T) -> Bool { write { try $0.save(item) } }
    @discardableResult func remove<T: Record>(_ item: T) -> Bool { write { try $0.delete(T.self, id: item.id) } }

    var canSuggestTasks: Bool { enabled(.tasks) && enabled(.planner) }
    func showFit() {
        guard canSuggestTasks else { return }
        tick()
        let selected = page == .planner ? location.date : nil
        modal = .fit(max(selected ?? now, now), activeProjectID)
    }
    func enabled(_ module: ModuleID) -> Bool { !module.optional || !prefs.disabled.contains(module) }
    func go(_ module: ModuleID, id: UUID? = nil, date: Date? = nil, section: PageSection = .main) {
        guard enabled(module) else { toast("Enable \(module.title) in Settings first."); return }
        modal = nil
        let next = Location(page: module, id: id, date: date, section: section)
        // Local marker or chart selection can move without a history entry.
        // Following the same saved reference must restore its exact target.
        if location == next, (module == .proofs || module == .tables || module == .claims), id != nil {
            repeatID = UUID()
            editingDashboard = false
            return
        }
        // Following the same clip after scrubbing should seek again
        // without adding another copy of the page to Back history.
        if module == .listening, location.page == module, location.id == id,
           case .listeningClip(let clip, _) = section,
           case .listeningClip(let current, _) = location.section, current == clip {
            location.section = .listeningClip(clip, visit: UUID())
        } else if next != location {
            history = Array((history + [location]).suffix(32))
            location = next
        }
        editingDashboard = false
    }
    func back() {
        while let dest = history.popLast() {
            if enabled(dest.page) { location = dest; editingDashboard = false; return }
        }
    }
    var activeProjectID: UUID? {
        guard page == .tasks || page == .projects, let selection else { return nil }
        if location.section == .taskMap {
            guard let project = dependencies.items[selection]?.projectID,
                  item(Project.self, id: project)?.archived == false else { return nil }
            return project
        }
        let id = page == .tasks ? taskView(id: selection)?.projectID ?? selection : selection
        return item(Project.self, id: id)?.archived == false ? id : nil
    }
    func newTask(_ title: String = "", day: Date? = nil, minute: Int? = nil, duration: Int = 30) {
        var item = WorkItem(title: title)
        item.projectID = activeProjectID
        item.day = day.map(Calendar.current.startOfDay(for:))
        item.minute = minute
        item.duration = duration
        modal = .task(item, isNew: true)
    }
    func editTask(_ task: WorkItem) { modal = .task(task, isNew: false) }
    func toggle(_ task: WorkItem) {
        do {
            let receipt = try Triage(database: db).toggle(task)
            reload()
            let message = task.isDone ? "Reopened task" : receipt.spawned == nil ? "Task complete" : "Completed and scheduled the next occurrence"
            toast(message) { [weak self] in
                self?.write { try Triage(database: $0).undo(receipt) }
            }
        } catch {
            reload()
            report(error)
        }
    }
    func deleteTask(_ task: WorkItem) {
        let bookmark = item(TaskHandoff.self, id: TaskHandoff.key(for: task.id))
        var notes = [Note]()
        if write({ db in
            guard let actual = try db.get(WorkItem.self, id: task.id),
                  try Database.encoder().encode(task) == Database.encoder().encode(actual) else {
                throw DaymarkError("The task changed. Reopen it before deleting.")
            }
            notes = try db.all(Note.self).filter { $0.taskID == task.id }
            let handoffs = HandoffService(database: db)
            guard try handoffs.bookmark(for: task.id) == bookmark else {
                throw DaymarkError("The task bookmark changed. Review it before deleting.")
            }
            if let bookmark { try handoffs.clear(bookmark) }
            for var note in notes { note.taskID = nil; try db.save(note) }
            try db.delete(WorkItem.self, id: task.id)
        }) {
            modal = nil
            toast("Task deleted") { [weak self] in
                self?.write { db in
                    guard try db.get(WorkItem.self, id: task.id) == nil else { throw DaymarkError("This task has already been restored.") }
                    try db.save(task)
                    if let bookmark {
                        guard try db.get(TaskHandoff.self, id: bookmark.id) == nil else {
                            throw DaymarkError("This bookmark was restored elsewhere. Your newer work is safe.")
                        }
                        try db.save(bookmark)
                    }
                    for old in notes {
                        if var note = try db.get(Note.self, id: old.id), note.taskID == nil { note.taskID = task.id; try db.save(note) }
                    }
                }
            }
        }
    }
    func report(_ error: Error) { errorText = error.localizedDescription }
    func toast(_ message: String, undo: (() -> Void)? = nil) {
        dismissNotice?.cancel()
        notice = Notice(message: message, undo: undo)
        dismissNotice = Task { [weak self] in
            try? await Task.sleep(for: .seconds(undo == nil ? 3 : 8))
            if !Task.isCancelled { self?.notice = nil }
        }
    }
    func undoNotice() {
        let action = notice?.undo
        notice = nil
        action?()
    }

    func requestAlerts() {
        guard Bundle.main.bundleIdentifier != nil else {
            toast("Open the packaged Daymark app to use notifications.")
            return
        }
        Task {
            do {
                let ok = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                prefs.alerts = ok
                if !ok { toast("Allow Daymark notifications in System Settings.") }
            } catch { report(error) }
        }
    }
    var pendingTaskReminders: [Reminder] {
        prefs.alerts && enabled(.tasks) ? Reminder.queue(tasks) : []
    }

    /// Notification Center can retain a delivered alert after permissions
    /// or the destination have changed. Check again before showing or routing.
    enum AlertDestination {
        case task(WorkItem), focus
    }

    func alertDestination(taskID: String?) -> AlertDestination? {
        guard prefs.alerts else { return nil }
        guard let taskID else { return enabled(.focus) ? .focus : nil }
        guard enabled(.tasks), let id = UUID(uuidString: taskID),
              let task = item(WorkItem.self, id: id) else { return nil }
        return .task(task)
    }

    func openAlert(taskID: String?, prepare: () -> Bool = { true }) {
        guard let target = alertDestination(taskID: taskID), prepare() else { return }
        switch target {
        case .task(let task): editTask(task)
        case .focus: go(.focus)
        }
    }

    func scheduleFocusAlert() {
        guard !isPreview, Bundle.main.bundleIdentifier != nil else { return }
        let pending = pendingFocusAlert
        guard pending != lastFocusAlert || focusAlertTask == nil else { return }
        lastFocusAlert = pending
        let previous = focusAlertTask
        previous?.cancel()
        focusAlertTask = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            let center = UNUserNotificationCenter.current()
            let identifier = "daymark.focus"
            center.removePendingNotificationRequests(withIdentifiers: [identifier])
            guard let pending, pending.end > Date() else { return }
            let content = UNMutableNotificationContent()
            content.title = pending.title
            content.body = pending.body
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, pending.end.timeIntervalSinceNow), repeats: false)
            do { try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)) }
            catch { if !Task.isCancelled { report(error) } }
        }
    }

    func reconcileReminders() {
        guard Bundle.main.bundleIdentifier != nil, !isPreview else { return }
        let pending = pendingTaskReminders
        guard pending != lastReminderState else { return }
        lastReminderState = pending
        let center = UNUserNotificationCenter.current()
        let previous = notificationTask
        previous?.cancel()
        notificationTask = Task {
            await previous?.value
            let existing = await center.pendingNotificationRequests()
            guard !Task.isCancelled, lastReminderState == pending else { return }
            center.removePendingNotificationRequests(withIdentifiers: existing.map(\.identifier).filter { $0.hasPrefix("task.") })
            for item in pending {
                guard !Task.isCancelled else { return }
                let date = item.fireAt
                if date <= Date() { continue }
                let content = UNMutableNotificationContent()
                content.title = item.title
                content.body = "Planned for " + item.start.formatted(date: .omitted, time: .shortened)
                content.sound = .default
                content.userInfo = ["taskID": item.id.uuidString]
                let trigger = UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year,.month,.day,.hour,.minute], from: date), repeats: false)
                do { try await center.add(UNNotificationRequest(identifier: "task.\(item.id)", content: content, trigger: trigger)) }
                catch { report(error); break }
            }
        }
    }
    var isPreview: Bool { ProcessInfo.processInfo.environment["DAYMARK_PREVIEW"] != nil }
}
