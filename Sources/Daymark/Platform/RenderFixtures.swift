#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

/// Preview-only examples live in the renderer's disposable database. They never
/// cause a provider request, retrieve an account key, or start a scheduled job.
@MainActor
enum RenderFixtures {
    static func decisionHistory(_ model: Workspace) throws -> UUID {
        let service = DecisionService(database: model.db)
        var first = DecisionDraft()
        @discardableResult func save(_ draft: DecisionDraft, _ days: Int) throws -> Note {
            try service.apply(service.preview(draft), now: Planner().addingDays(-days, to: model.now)).note
        }
        first.title = "Print the first edition on a coated stock"
        first.topic = "Paper selection"
        first.rationale = "Keep as much detail as possible in the shadow areas."
        let original = try save(first, 21)
        first = DecisionDraft()
        first.title = "Include one full spread per location"
        first.topic = "Opening sequence"
        first.rationale = "Let readers find their bearings before they meet each contributor."
        try save(first, 12)
        first = DecisionDraft()
        first.title = "Send a digital proof to each interviewee"
        first.topic = "Contributor review"
        first.rationale = "Check names and captions before we go to print."
        first.reviewOn = Planner().addingDays(-1, to: model.now)
        try save(first, 7)
        first = DecisionDraft()
        first.topic = "Distribution"
        first.title = "Start with the two independent bookshops"
        first.rationale = "Both shops offered window space for launch week."
        try save(first, 5)
        var chosen = DecisionDraft(replacing: original, evidence: Array(model.items(Note.self).prefix(2)))
        chosen.title = "Use warm uncoated paper for the first edition"
        chosen.rationale = "We compared three proofs in daylight. The warm sheet kept the sky detail, softened the grain, and had less glare across a full spread."
        chosen.taskID = model.tasks.first(where: { !$0.isDone })?.id
        chosen.reviewOn = Planner().addingDays(6, to: model.now)
        let latest = try save(chosen, 2)
        model.reload()
        return latest.id
    }
    static func taskNetwork(_ model: Workspace) throws -> UUID {
        let project = model.projects.first?.id
        let extended = ProcessInfo.processInfo.environment["DAYMARK_LONG"] == "1"
        func add(_ name: String, _ duration: Int, _ previous: [UUID] = [], done: Bool = false) throws -> UUID {
            var task = WorkItem(title: name)
            task.duration = duration
            task.waitsFor = previous
            task.projectID = project
            task.deadline = Planner().addingDays(2, to: model.now)
            if done { task.completedAt = Date() }
            try model.db.storeTask(task)
            return task.id
        }
        let files = try add("Collect contact sheets", 15)
        let images = try add("Choose five photographs", 45, [files])
        let interview = try add("Check the interview transcript", 25, [files])
        let approval = try add("Request photo permissions", 20, done: true)
        let target = try add(extended ? "다음 주 녹음 인터뷰 최종 원고를 확인하고 인쇄용 샘플을 발송하기" : "Prepare the first proof", 60, [images, interview, approval])
        _ = try add("Confirm captions with Mina", 20, [target])
        _ = try add("Review the paper sample", 25, [target])
        model.reload()
        return target
    }

    static func longText(in db: Database) throws {
        guard var task = try db.all(WorkItem.self).first(where: { !$0.steps.isEmpty }) else { return }
        task.title = "다음 주 녹음 인터뷰 확인 및 스튜디오 사진 인쇄용 최종 표지 점검과 인터뷰 승인"
        task.tags = ["긴 프로젝트 이름과 인터뷰", "Reading list", "Paper", "사진", "Review"]
        task.deadline = Planner().addingDays(-1, to: Date())
        task.repetition = .weekdays
        try db.storeTask(task)
    }

    static func agentActivity(in db: Database) throws {
        let pack = try db.all(ExamplePack.self).first
        let tools = [AgentProfile(provider: .geminiCLI, model: "gemini-4-neon"),
                     AgentProfile(name: "Writing desk", provider: .omlx, model: "local-editor"),
                     AgentProfile(provider: .codex)]
        for profile in tools { try db.save(profile) }
        let rows: [(Int, String, AgentRole, AgentStatus, String)] = [
            (1, "Find the strongest opening", .researcher, .running, "Comparing the ferry interview with the field notes."),
            (1, "Check the interview transcript", .reviewer, .blocked, "Please confirm the spelling of the ferry operator’s name."),
            (2, "Plan the first spread", .planner, .completed, "Start with the wide shot and let the interview carry the second page."),
            (5, "Review the print estimate", .reviewer, .completed, "The proof includes two paper stocks. Only one is priced."),
            (6, "Write the pickup note", .writer, .completed, "The draft is ready for pickup confirmation.")
        ]
        for (index, row) in rows.enumerated() {
            let profile = tools[index % tools.count]
            let draft = AgentRequest(prompt: row.2.example, profileID: profile.id, role: row.2,
                                     taskID: pack?.tasks[row.0], noteIDs: Array(pack?.notes.prefix(2) ?? []))
            var run = AgentRun(title: row.1, agent: profile.name, provider: profile.provider, model: profile.model, request: draft)
            run.status = row.3
            run.summary = row.4
            run.createdAt = Date().addingTimeInterval(-Double([75, 480, 1900, 100000, 279000][index]))
            run.updatedAt = run.createdAt.addingTimeInterval(45)
            run.startedAt = run.createdAt
            run.destination = profile.destination
            if row.3 == .completed {
                run.finishedAt = run.updatedAt
                run.usage = AgentUsage(inputTokens: 1210 + index * 325, outputTokens: index * 131, cachedInputTokens: 144)
                run.output = row.4
                if row.2 == .planner {
                    run.output += """


                    ## Before lunch
                    1. Print the **river at dawn** at full size.
                    2. Set the ferry photograph next to the interview.
                    3. Check the gutter on the folded proof.

                    > Leave space for the caption under the wide shot.

                    ## Print check
                    | Stock | Weight | Proof |
                    |---|---|---|
                    | Natural | 100 gsm | Ready |
                    | Bright white | 120 gsm | Requested |
                    """
                }
            }
            try db.save(run)
        }
    }

    static func pane(_ name: String, model: Workspace, width: CGFloat, height: CGFloat) -> (AnyView, NSSize)? {
        if name.hasPrefix("updates"), let pane = UpdateFixture.pane(name, model: model) { return pane }
        if name.hasPrefix("before"), let pane = BeforeFixture.pane(name, model: model) { return pane }
        if name.hasPrefix("trial"), let pane = TrialFixture.pane(name, model: model) { return pane }
        if name.hasPrefix("return"), let pane = ReturnFixture.pane(name, model: model, width: width, height: height) { return pane }
        if name.hasPrefix("days"), let pane = DaysFixture.pane(name, model: model) { return pane }
        if name.hasPrefix("dispatch"), let pane = ErrandFixture.pane(name, model: model) { return pane }
        if name.hasPrefix("figures"), let pane = FigureFixture.pane(name, model: model, width: width) { return pane }
        if name.hasPrefix("briefReview"), let pane = BriefReviewFixture.pane(name, model: model, width: width) { return pane }
        if name.hasPrefix("paperReturn"), let pane = PaperReturnFixture.pane(name, model: model) { return pane }
        if name.hasPrefix("watch"), let pane = WatchFixture.pane(name, model: model) { return pane }
        if name.hasPrefix("claim"), let pane = FileClaimFixture.pane(name, model: model) { return pane }
        if name.hasPrefix("memory"), let pane = MemoryFixture.pane(name, model: model, width: width, height: height) { return pane }
        let pageSize = NSSize(width: width, height: height)
        let seed = model.tasks.first { !$0.steps.isEmpty } ?? WorkItem(title: "Review the proof")
        let notes = model.items(Note.self)
        let runs = model.items(AgentRun.self)
        let composed = AgentRequest(prompt: AgentRole.planner.example, profileID: model.items(AgentProfile.self).first?.id, role: .planner,
                                    taskID: seed.id, noteIDs: Array(notes.prefix(2).map(\.id)))
        switch name {
        case "comparison", "comparisonPassage", "comparisonReview", "comparisonOptions", "comparisonResult", "comparisonStatus", "comparisonTeam":
            return AnswerComparisonFixture.pane(name, model: model, size: pageSize)
        case "miniFocus", "miniSmall", "miniReady", "miniRest":
            guard model.isPreview else { return nil }
            if let current = model.currentSession { model.changeFocus(current) { $0.finish() } }
            let item = model.tasks.first { !$0.isDone && $0.steps.contains(where: { !$0.isDone }) }
            if name != "miniReady" {
                let target = name == "miniRest" ? FocusService.Target.rest : .work(item?.id)
                _ = try? FocusService(database: model.db).start(target, minutes: name == "miniRest" ? 10 : 25,
                    now: Date().addingTimeInterval(-338))
                model.reload()
            }
            return (AnyView(MiniFocus(taskID: item?.id, compact: name == "miniSmall", resize: {}, open: { _ in })), .zero)
        case "meeting-prep": return (AnyView(MeetingPrepFixture()), .zero)
        case "logTime": return (AnyView(TimeEstimateEditor(taskID: seed.id, end: model.now)), .zero)
        case "saveReading":
            guard let item = try? ReadingQueue(database: model.db).items.first else { return nil }
            return (AnyView(ReadingQueueSave(item: item)), .zero)
        case "reviewReading":
            guard let review = try? ReadingQueueService.Review(ReadingQueue(database: model.db).filtered(.unread)) else { return nil }
            return (AnyView(ReadingQueueReview(review)), .zero)
        case "decisionForm", "decisionReview":
            var value = DecisionDraft(evidence: Array(notes.prefix(2)))
            value.title = "Review the color proofs in daylight"
            value.rationale = "The studio lights add a blue cast to the midtones."
            value.topic = "Proofing"
            value.reviewOn = Planner().addingDays(7, to: model.now)
            let preview = name == "decisionReview" ? try? DecisionService(database: model.db).preview(value) : nil
            return (AnyView(DecisionEditor(value, preview: preview)), .zero)
        case "prerequisites":
            var linked = seed
            linked.waitsFor = Array(model.tasks.filter { $0.id != seed.id }.sorted(by: WorkItem.plannedOrder).prefix(3).map(\.id))
            return (AnyView(TaskLinkEditor(item: .constant(linked)) { _ in }.padding(20).frame(width: 555)), .zero)
        case "linkPicker": return (AnyView(TaskLinkPicker(item: seed) { _ in }), .zero)
        case "profiles": return (AnyView(AgentConnections(profiles: model.items(AgentProfile.self), edit: { _ in }).padding(22).background(.canvas)), pageSize)
        case "connections": return (AnyView(AgentConnections(profiles: [], edit: { _ in }).padding(22).background(.canvas)), pageSize)
        case "hooks": return (AnyView(AgentHookSetup(previewExecutable: "/Applications/Daymark.app/Contents/MacOS/daymarkctl")), .zero)
        case "split":
            var draft = seed
            draft.repetition = .never
            draft.duration = 135
            return (AnyView(TaskDivisionSheet(draft)), .zero)
        case "fit": return (AnyView(TaskFitSheet(day: Planner().addingDays(1, to: model.now))), .zero)
        case "fitToday": return (AnyView(TaskFitSheet(day: model.now)), .zero)
        case "shortcuts": return (AnyView(ShortcutSheet()), .zero)
        case "recall": return (AnyView(RecallSheet(initial: "ferry", includeLinks: true)), .zero)
        case "moduleBrowser": return (AnyView(ModuleBrowser()), .zero)
        case "paper": return (AnyView(PaperPlanSheet(day: model.now)), .zero)
        case "guideBriefing": return (AnyView(FieldGuide(initial: .briefing)), .zero)
        case "guideForecast": return (AnyView(FieldGuide(initial: .forecast)), .zero)
        case "guideHabits": return (AnyView(FieldGuide(initial: .habits)), .zero)
        case "guideReview": return (AnyView(FieldGuide(initial: .review)), .zero)
        case "guideMap": return (AnyView(FieldGuide(initial: .map)), .zero)
        case "guideBoard": return (AnyView(FieldGuide(initial: .board)), .zero)
        case "guideMeetings": return (AnyView(FieldGuide(initial: .meetings)), .zero)
        case "guideCompare": return (AnyView(FieldGuide(initial: .compare)), .zero)
        case "guideBooks": return (AnyView(FieldGuide(initial: .playbooks)), .zero)
        case "guideRead": return (AnyView(FieldGuide(initial: .reading)), .zero)
        case "guideRecovery": return (AnyView(FieldGuide(initial: .recovery)), .zero)
        case "guideFocus": return (AnyView(FieldGuide(initial: .focus)), .zero)
        case "guide": return (AnyView(FieldGuide()), .zero)
        case "workerEditor":
            if let worker = WorkerStatus.list(runs, summaries: []).first(where: { $0.source.status == .blocked }) {
                return (AnyView(WorkerSummaryEditor(worker: worker)), .zero)
            }
            return nil
        case "repeat":
            var example = seed
            example.completedAt = nil
            example.nextID = nil
            example.day = TaskCapture.date("2027-01-04")
            example.deadline = TaskCapture.date("2027-01-06")
            try? example.setRecurrence(.weekly, options: Recurrence(every: 2, weekdays: [.mon, .wed, .fri], remaining: 5))
            return (AnyView(RecurrenceEditor(item: example, now: model.now) { _ in }), .zero)
        case "briefSummary": return (AnyView(BriefSummary(value: model.briefing(model.now))), .zero)
        case "briefEditor": return (AnyView(BriefEditor(plan: model.briefing(model.now).plan)), .zero)
        case "planOutline": return (AnyView(ProjectPlanSheet()), .zero)
        case "planTasks": return (AnyView(ProjectPlanSheet.fixture(model, review: false)), .zero)
        case "planReview": return (AnyView(ProjectPlanSheet.fixture(model)), .zero)
        case "guideAgents": return (AnyView(FieldGuide(initial: .agents)), .zero)
        case "guidePlanning": return (AnyView(FieldGuide(initial: .planning)), .zero)
        case "meeting": return (AnyView(MeetingEditor(draft: MeetingDraft())), .zero)
        case "styleTasks", "stylePlanner", "styleAgents", "styleLibrary", "styleRoutines", "styleReview", "styleUsage":
            return stylePane(name, model: model, size: pageSize)
        case "handoff", "handoffEdit", "handoffPick", "handoffMissing", "handoffEmpty", "handoffShelf", "handoffFocus":
            return HandoffFixture.pane(name, model: model)
        case "tableImport", "tableNew", "tableRow", "tableShare", "tablePin", "tableWidget", "tableMini":
            return TableFixture.pane(name, model: model)
        case "packWidget", "packAdd", "packPreview", "packCheck": return PackFixtures.pane(name, model: model)
        case "diaryRequest", "diaryModel", "diaryEdit", "diaryPrompts",
             "diaryWidget", "diaryWide", "diaryMini", "diaryFind", "diaryChoose", "diaryPreview", "diaryReply":
            return DiaryFixture.pane(name, model: model)
        case "listeningKeys", "listeningWidget", "listeningShare", "listeningRequest", "listeningWide", "listeningEditor", "listeningQuote", "listeningTask", "listeningAdd":
            return ListeningFixture.pane(name, model: model, width: width)
        case "proofNew", "proofImport", "proofMark", "proofTask", "proofBrief", "proofWidget":
            return ProofFixture.pane(name, model: model)
        case let name where name.hasPrefix("canvas") && name != "canvas":
            return CanvasFixture.pane(name, model: model, size: pageSize)
        case "goalsWidget", "goalNew", "goalEdit", "goalCheck", "goalMeasure", "goalRecords":
            return goalPane(name, model: model)
        case "showCard", "showWide", "showMini", "showCuts", "showDelay", "showEditor", "showPaste", "showNew", "showStart":
            return ShowFixture.pane(name, model: model)
        case "peopleCard", "peopleWide", "peopleMini", "peoplePrep", "peopleLog", "peopleNew",
             "peopleEdit", "peopleFollowUp", "peopleLinks", "peopleHistory", "peoplePicker", "peopleActions":
            return PeopleFixture.pane(name, model: model)
        case "proposals", "proposalCard", "proposalGuide", "proposalPaste", "proposalInspector",
             "proposalBlocked", "proposalReceipt", "proposalConfirm", "proposalUndo", "proposalImpact", "proposalRequest":
            return ProposalFixture.pane(name, model: model, size: pageSize)
        case "rehearsalCard", "rehearsalWide", "rehearsalMini", "rehearsalNew", "rehearsalEditor",
             "rehearsalRepair", "rehearsalProposal", "rehearsalSource":
            return RehearsalFixture.pane(name, model: model)
        case "writingWidget", "writingMini", "writingWide", "writingPin", "writingNew":
            return WritingFixture.pane(name, model: model)
        case "questionWidget", "questionMini", "questionWide", "questionReply", "questionDirect", "questionEdit", "questionLesson":
            return QuestionFixture.pane(name, model: model)
        case "deskWidget", "deskWide", "deskMini", "deskReview", "deskEditor":
            return DeskFixture.pane(name, model: model)
        case "draftMini", "draftCard", "draftWide": return PrivateDraftFixture.pane(name)
        case "transformTasks", "transformCard", "transformWide", "transformMini", "transformBuilder", "transformCorrection",
             "transformJSON", "transformUse", "transformReview", "transformMap", "transformPaste", "transformName", "transformShare":
            return TransformFixture.pane(name, model: model)
        case "habitCard": return (AnyView(WidgetCard(module: BoardItem(.habits))), NSSize(width: 292, height: 270))
        case "habitNew": return (AnyView(HabitEditor()), .zero)
        case "habitEdit": return (AnyView(HabitEditor(original: model.items(Habit.self).first(where: { $0.symbol == .book }))), .zero)
        case "backup", "backupReport", "backupChecklist", "backupScope", "backupChanges":
            return BackupFixture.pane(name, model: model, size: pageSize)
        case "citeReview", "citeDraft", "citeEvidence": return citationPane(name, model: model)
        case "searchActions", "noteActions", "workerActions":
            let data = WorkspaceSearch(tasks: model.tasks, notes: notes, runs: runs)
            let kind: WorkspaceSearch.Kind = name == "noteActions" ? .note : name == "workerActions" ? .run : .task
            let title = kind == .note ? notes.first?.title : kind == .run ? runs.first?.title : seed.title
            guard let target = data.matches(title ?? "", only: kind).first else { return nil }
            return (AnyView(SearchActionPanel(hit: target, back: {})), .zero)
        case "finder": return (AnyView(CommandPalette(initial: "interview")), .zero)
        case "findTags": return (AnyView(CommandPalette(initial: "#journal")), .zero)
        case "firstPlan", "firstShort", "firstList", "firstSimple", "firstProblem", "firstBlank":
            let text: String
            switch name {
            case "firstPlan": text = "Proof tomorrow at 3pm 45m +Studio #print"
            case "firstShort": text = "교정본 검토 내일 오후 3시 45m #인쇄"
            case "firstList": text = "Prepare board\n  - Review the label\nSend to Mina"
            case "firstSimple": text = "Bring proof"
            case "firstProblem": text = "Read 2027-02-31"
            default: text = ""
            }
            let card = FirstTask(initial: text).padding(18)
            return (AnyView(card), NSSize(width: name == "firstPlan" ? 620 : 270, height: 236))
        case "captureKorean": return (AnyView(QuickCapture(initial: "표지 검토 매주 월요일 오후 3시 45m 금요일까지 #원고 +\"Field journal\" !!")), .zero)
        case "capture": return (AnyView(QuickCapture(initial: "검토 Review the proof tomorrow 09:45 45m #print #writing +Studio !!")), .zero)
        case "blank": return (AnyView(QuickCapture()), .zero)
        case "connectionHistory", "connectionDetails":
            return ConnectionReportFixture.pane(name, model: model, size: pageSize)
        case "linkReview", "linkChoice", "linkPreview":
            return ReferenceFixture.pane(name, model: model)
        case "timeOptions", "timeBlocked":
            guard model.isPreview else { return nil }
            let tomorrow = Planner().addingDays(1, to: model.now)
            var draft = WorkItem(title: "Choose the final photos for the opening spread")
            draft.day = tomorrow
            draft.minute = 595
            draft.duration = name == "timeBlocked" ? 540 : 45
            draft.deadline = Planner().addingDays(4, to: tomorrow)
            for (minute, length) in [(575, 30), (720, 60), (860, 70)] {
                var item = WorkItem(title: "Studio visit")
                item.day = tomorrow
                item.minute = minute
                item.duration = length
                try? model.db.storeTask(item)
            }
            model.reload()
            return (AnyView(TimeOptionsSheet(task: draft, now: model.now) { _, _ in }), .zero)
        case "timeConflict":
            return (AnyView(QuickCapture(initial: "Choose the final photos today 10:15 45m #press +Studio !")), .zero)
        case "editor": return (AnyView(TaskEditor(initial: seed, isNew: false)), .zero)
        case "manyTags":
            var task = seed
            task.tags = ["Editorial desk", "Interview tape", "Long descriptive project subject", "Print", "사진"]
            return (AnyView(TaskEditor(initial: task, isNew: false)), .zero)
        case "noteEditor":
            guard let note = notes.first else { return nil }
            return (AnyView(LibraryEditor(LibraryDraft(note)) { _ in }), .zero)
        case "insights": return (AnyView(MeterInsights(runs: runs).padding(22).background(.canvas)), pageSize)
        case "menuAgents": return (AnyView(TodayPopover(agentsFirst: true) { _ in }), .zero)
        case "menu": return (AnyView(TodayPopover { _ in }), .zero)
        case "menuTimer":
            if model.currentSession == nil { model.startFocus(task: seed, minutes: 25) }
            return (AnyView(TodayPopover { _ in }), .zero)
        case "views": return (AnyView(TaskViewManager()), .zero)
        case "viewEdit": return (AnyView(TaskViewManager(selected: TaskViewRule.starters[0], editing: true)), .zero)
        case "pinChooser": return (AnyView(PinChooser { _ in }), .zero)
        case "widgets": return (AnyView(WidgetEditor()), .zero)
        case "reminderAccess", "reminderDenied", "reminderLists", "reminderMatch", "reminders", "reminderPlanned", "reminderReceipt":
            return ReminderFixture.pane(name, model: model, size: pageSize)
        case "batch", "batchReview":
            let text = "- [ ] Photos for the cover tomorrow 10:00 #journal\n  - [ ] Check exposure\n- [x] Contact the printer\n- [ ] 표지 검토 15m +Studio"
            let plan = name == "batchReview" ? try? BatchCapture(database: model.db).preview(text) : nil
            return (AnyView(BatchCaptureSheet(projectID: nil, text: text, review: plan)), .zero)
        case "triage": return (AnyView(TriageSheet()), .zero)
        case "templates": return (AnyView(TriageTemplates(seed: [seed])), .zero)
        case "playbooks", "playbookEmpty":
            let values = name == "playbooks" ? ["Goal": "select the cover image", "Minutes": "45"] : [:]
            return (AnyView(PlaybookShelf(draft: AgentRequest(prompt: ""), example: Playbook.examples[0], inputs: values) { _ in }), .zero)
        case "playbookEdit":
            return (AnyView(PlaybookEditor(edit: .init(draft: Playbook(title: "Prepare a weekly handoff", role: .writer,
                    body: Playbook.examples[2].body))) { _ in }), .zero)
        case "composer": return (AnyView(AgentComposer(draft: composed)), .zero)
        case "mcpPlanner", "mcpResearch", "mcpMonitor", "mcpJSON", "mcpPropose", "mcpSettings":
            return MCPFixture.pane(name, model: model)
        case "gemini": return (AnyView(AgentConnectionEditor(profile: AgentProfile(provider: .geminiCLI, model: "gemini-4-neon")) { _ in }), .zero)
        case "sessionFiles": return (AnyView(UsageImportPage().padding(22).background(.canvas)), pageSize)
        case "usage": return (AnyView(AgentUsagePage(runs: runs).padding(22).background(.canvas)), pageSize)
        case "routineEditor": return (AnyView(RoutineEditor(RoutineAction.dayPlan.template) { _ in }), .zero)
        case "portability": return (AnyView(ArchiveSettings().padding(22).background(.canvas)), pageSize)
        case "paths", "cluster":
            let start = notes.first(where: { $0.title == "North bank walk" })?.id
            let end = notes.first(where: { $0.title == "Paper and binding" })?.id
            return (AnyView(MemoryPaths(startID: start, destinationID: name == "paths" ? end : nil)), .zero)
        case "graph":
            if let root = notes.first(where: { !$0.links.isEmpty }) {
                let index = LibraryIndex(notes: notes)
                return (AnyView(LibraryReader(note: root, index: index, map: .constant(true), draft: .constant(nil), pendingTask: .constant(nil),
                                              deleting: .constant(nil), select: { _ in }, searchTag: { _ in }, export: {})
                    .padding(22).background(.canvas)), pageSize)
            }
            return nil
        default: return nil
        }
    }

    static func capture(_ view: AnyView, model: Workspace, size: NSSize) async throws -> Data {
        let host = NSHostingView(rootView: view.environmentObject(model).foregroundStyle(.ink).tint(.brand).background(.canvas))
        let resolved = size == .zero ? host.fittingSize : size
        let window = SnapshotWindow(contentRect: NSRect(origin: .zero, size: resolved), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.backgroundColor = .windowBackgroundColor
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -12000, y: -12000))
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(410))
        if size == .zero, host.fittingSize != resolved {
            window.setContentSize(host.fittingSize)
            try await Task.sleep(for: .milliseconds(140))
        }
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw DaymarkError("Unable to capture pane") }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw DaymarkError("Unable to encode pane") }
        return data
    }
}
#endif
