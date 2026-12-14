import SwiftUI
import DaymarkCore

struct QuickCapture: View {
    @EnvironmentObject var model: Workspace
    var onClose: (() -> Void)?
    var onDetails: ((WorkItem, String?) -> Void)?
    @State private var text = ""
    @State private var literal = false
    private let fromToday: Bool
    @State private var todayOverride: Bool?
    @State private var saveError: String?
    @FocusState private var focused: Bool
    init(onClose: (() -> Void)? = nil, onDetails: ((WorkItem, String?) -> Void)? = nil, initial: String = "",
         fromToday: Bool = false) {
        self.fromToday = fromToday
        self.onClose = onClose
        self.onDetails = onDetails
        _text = State(initialValue: initial)
    }
    private var draft: TaskCapture {
        var result = TaskCapture(literal ? "" : text, now: model.now)
        if literal { result.task.title = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        result.assignProject(from: model.projects, fallback: model.activeProjectID)
        return result
    }

    // An explicit day or a deadline takes precedence over the Today
    // card's default. Honour a manual toggle until the draft is closed.
    private func plansToday(_ capture: TaskCapture) -> Bool {
        todayOverride ?? (fromToday && capture.task.day == nil && capture.task.deadline == nil)
    }

    private func prepared(_ capture: TaskCapture) -> TaskCapture {
        var result = capture
        if plansToday(result) { result.task.day = Calendar.current.startOfDay(for: model.now) }
        return result
    }
    private var parsed: TaskCapture { prepared(draft) }

    var body: some View {
        let base = draft
        let today = plansToday(base)
        let result = prepared(base)
        let item = result.task
        let problem = result.problem()
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label("New task", systemImage: "plus.circle").font(.headline)
                Spacer()
                if result.parsed || literal || problem != nil {
                    Button(literal ? "Use shortcuts" : "Keep original text") { literal.toggle() }.buttonStyle(.plain).foregroundStyle(.brand)
                }
                CaptureExamplesButton()
            }
            TextField("What needs doing?", text: $text, axis: .vertical)
                .lineLimit(1...3).fixedSize(horizontal: false, vertical: true)
                .textFieldStyle(.plain).font(.system(size: 21, weight: .medium)).focused($focused)
                .onSubmit { commit(parsed) }
            if let warning = saveError ?? problem {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if result.parsed || literal || today || item.projectID != nil {
                captureCard(result)
            } else if problem == nil {
                HStack(spacing: 6) {
                    Text("Try").font(.system(size: 12)).foregroundStyle(.mutedInk)
                    Text("Read proposal").font(.system(size: 12, weight: .medium))
                    InfoTag("tomorrow", symbol: "calendar", dense: true)
                    InfoTag("10:00", symbol: "clock", dense: true)
                    InfoTag("45m", color: .mutedInk, dense: true)
                    InfoTag("#work", color: .tide, dense: true)
                    InfoTag("+Studio", color: .iris, dense: true)
                    InfoTag("!!", color: .amber, dense: true)
                }
            }
            Divider()
            HStack {
                Toggle("Today", isOn: Binding(get: { today }, set: { todayOverride = $0 })).toggleStyle(.button)
                if onClose == nil {
                    Button("Add a list…") { model.modal = .batch(model.activeProjectID, text) }
                        .help("Paste multiple tasks or a checklist")
                }
                Button("Details…") { commit(parsed, edit: true) }.keyboardShortcut(.return, modifiers: .command).disabled(problem != nil)
                Spacer()
                Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
                Button("Add task") { commit(parsed) }.keyboardShortcut(.defaultAction).disabled(item.title.isEmpty || problem != nil)
            }
        }.padding(24).frame(width: 530).onAppear { focused = true }
            .onChange(of: text) { saveError = nil }
            .onChange(of: literal) { saveError = nil }
            .onChange(of: today) { saveError = nil }
    }
    func close() {
        if let onClose { onClose() } else { model.modal = nil }
    }
    @ViewBuilder private func captureCard(_ result: TaskCapture) -> some View {
        let task = result.task
        let project = model.projects.first { $0.id == task.projectID }
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "circle").foregroundStyle(.mutedInk).font(.system(size: 15))
                Text(task.title.isEmpty ? "Untitled task" : task.title)
                    .font(.system(size: 15, weight: .semibold)).lineLimit(2)
                Spacer(minLength: 4)
                if task.repetition != .never {
                    InfoTag(task.repetition.rawValue.capitalized, symbol: "repeat", color: .iris).fixedSize()
                }
                if task.priority > 0 { InfoTag(task.priorityName, symbol: "flag.fill", color: task.priorityTint) }
            }
            HStack(spacing: task.deadline == nil ? 14 : 8) {
                Fact(label: "Plan for", value: task.day.map(dateLabel) ?? "Inbox", symbol: "calendar", color: .brand)
                Divider().frame(height: 29)
                Fact(label: "Start", value: task.minute.map(Display.time) ?? "Flexible", symbol: "clock")
                Divider().frame(height: 29)
                Fact(label: "Duration", value: Display.minutes(task.duration), symbol: "timer")
                if let deadline = task.deadline {
                    Divider().frame(height: 29)
                    Fact(label: "Deadline", value: dateLabel(deadline), symbol: "flag", color: .coral)
                }
            }
            if let deadline = task.deadline, let planned = task.day, planned > deadline {
                Label("Planned after the deadline", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.amber)
            }
            if model.enabled(.planner), model.enabled(.tasks), task.minute != nil, task.day != nil {
                CaptureScheduleNotice(task: task) { commit(parsed, edit: true) }
            }
            if !task.tags.isEmpty || project != nil || result.projectName != nil {
                TagFlow {
                    if let project { InfoTag(project.name, symbol: "folder.fill", color: .project(project.tint)) }
                    else if let name = result.projectName {
                        if result.issue != nil {
                            InfoTag(name, symbol: "folder", color: .amber)
                        } else {
                            InfoTag("Create " + name, symbol: "folder.badge.plus", color: .iris).help("Create project " + name)
                        }
                    }
                    ForEach(Array(task.tags.prefix(4).enumerated()), id: \.offset) { _, value in
                        InfoTag(value, symbol: "number", color: .tide)
                    }
                    if task.tags.count > 4 { InfoTag("+\(task.tags.count - 4)", color: .mutedInk) }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 15)
    }
    private func dateLabel(_ date: Date) -> String {
        if Calendar.current.isDate(date, equalTo: model.now, toGranularity: .year) {
            return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    func commit(_ result: TaskCapture, edit: Bool = false) {
        let item = result.task
        guard (!item.title.isEmpty || edit), result.problem() == nil else { return }
        if result.parsed, !Calendar.current.isDateInToday(model.now) {
            model.now = Date()
            saveError = "The day changed. Review the dates again."
            return
        }
        if edit {
            let projectName = item.projectID == nil ? result.projectName : nil
            if let onDetails { onDetails(item, projectName) }
            else { model.modal = .task(item, isNew: true, projectName: projectName) }
            return
        }
        do {
            let receipt = try result.save(in: model.db)
            model.reload()
            close()
            let message = receipt.newProject.map { "Added to \($0.name)" } ?? (item.day == nil ? "Added to Inbox" : "Task scheduled")
            model.toast(message) { [weak model] in
                model?.write { try Triage(database: $0).undo(receipt) }
            }
        } catch {
            model.reload()
            saveError = error.localizedDescription
        }
    }
}

struct TaskEditor: View {
    @EnvironmentObject var model: Workspace
    let initial: WorkItem
    let isNew: Bool
    @State private var item: WorkItem
    @State private var pendingTag = ""
    @State private var nextStep = ""
    @State private var editingRepeat = false
    @State private var findingTime = false
    @State private var chosenTime: SuggestedTime?
    @AppStorage(PlannerPreference.start) private var workStart = 540
    @AppStorage(PlannerPreference.end) private var workEnd = 1020
    @AppStorage(PlannerPreference.gap) private var workGap = 0
    @State private var confirmDelete = false
    @State private var conflict = false
    @State private var localError: String?
    @State private var newProject = ""
    @State private var addingProject = false
    @FocusState private var titleFocus: Bool
    init(initial: WorkItem, isNew: Bool, projectName: String? = nil) {
        _newProject = State(initialValue: projectName ?? "")
        _addingProject = State(initialValue: projectName != nil)
        self.initial = initial; self.isNew = isNew
        _item = State(initialValue: initial)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text(item.part?.label ?? (isNew ? "New task" : "Task details")).font(.headline)
                Spacer()
                if !isNew {
                    if model.enabled(.briefing) && model.enabled(.tasks) && !item.isDone {
                        BriefTaskMenu(task: item).menuStyle(.borderlessButton).labelStyle(.iconOnly)
                            .fixedSize().help("Daily priorities").accessibilityLabel("Daily priorities")
                    }
                    if model.enabled(.agents) { Button("Ask an agent", systemImage: "bubble.left") { save(then: .agents) } }
                    if model.enabled(.focus) && !item.isDone { Button("Focus", systemImage: "timer") { save(then: .focus) } }
                }
            }
            TextField("Task title", text: $item.title, axis: .vertical).lineLimit(1...3)
                .textFieldStyle(.plain).font(.system(size: 21, weight: .semibold)).focused($titleFocus)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TextField("Notes, links or context", text: $item.notes, axis: .vertical)
                        .lineLimit(2...8).textFieldStyle(.plain)
                    scheduling
                    Divider()
                    organization
                    Divider()
                    checklist
                    Divider()
                    TaskLinkEditor(item: $item) { linked in
                        save(open: linked)
                    }
                    links
                }.padding(3)
            }.frame(minHeight: 325, idealHeight: 418, maxHeight: 455)
            if let localError { Text(localError).foregroundStyle(.coral).lineLimit(3) }
            HStack {
                if !isNew {
                    Button("Delete", role: .destructive) { confirmDelete = true }
                    Button(item.isDone ? "Reopen" : "Complete") { save(toggle: true) }
                }
                Spacer()
                Button("Cancel") { model.modal = nil }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Add task" : "Save") { save() }.keyboardShortcut(.defaultAction)
                    .disabled(item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 565)
            .onAppear { titleFocus = isNew }
            .sheet(isPresented: $findingTime) {
                TimeOptionsSheet(task: item, now: model.now) { day, minute in
                    item.day = day
                    item.minute = minute
                    chosenTime = SuggestedTime(item: item)
                    localError = nil
                }
            }
            .onChange(of: SuggestedTime(item: item)) { _, value in
                if let chosenTime, chosenTime != value { self.chosenTime = nil; localError = nil }
            }
            .sheet(isPresented: $editingRepeat) {
                RecurrenceEditor(item: item, now: model.now) { item = $0 }
                    .foregroundStyle(.ink).tint(.brand)
            }
            .confirmationDialog("Delete this task?", isPresented: $confirmDelete) {
                Button("Delete task", role: .destructive) { model.deleteTask(initial) }
                Button("Cancel", role: .cancel) {}
            } message: {
                let count = model.dependencies.unlocks(item.id).filter { !$0.isDone }.count
                if count > 0 { Text("This is a prerequisite for \(count) open \(count == 1 ? "task" : "tasks"). They will show a missing link until you remove or replace it.") }
            }
            .alert("This task changed while you were editing", isPresented: $conflict) {
                Button("Keep editing", role: .cancel) {}
                Button("Save my version", role: .destructive) { save(force: true) }
            } message: { Text("Saving your version replaces changes made in another window or tool.") }
    }
    var scheduling: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                optionalDate("Plan for", date: $item.day)
                Spacer(minLength: 0)
                if !item.isDone && model.enabled(.tasks) && model.enabled(.planner) {
                    Button("Find a time…", systemImage: "clock.badge.checkmark") { findingTime = true }
                        .help("See available times in your work week")
                }
                Button("Today") { item.day = Calendar.current.startOfDay(for: model.now) }
                Button("Tomorrow") { item.day = Planner().addingDays(1, to: model.now) }
            }
            HStack(spacing: 10) {
                if item.day != nil {
                    Toggle("Time", isOn: Binding(get: { item.minute != nil }, set: { item.minute = $0 ? 540 : nil }))
                    if item.minute != nil {
                        DatePicker("Time", selection: Binding(get: { item.start ?? Date() }, set: { item.minute = Planner().minute(of: $0) }),
                                   displayedComponents: .hourAndMinute).labelsHidden()
                    }
                } else {
                    Label("Estimate", systemImage: "timer").foregroundStyle(.mutedInk)
                }
                Spacer()
                TextField("Minutes", value: $item.duration, format: .number)
                    .frame(width: 62).multilineTextAlignment(.trailing).accessibilityLabel("Duration in minutes")
                Stepper("min", value: $item.duration, in: 1...1440, step: 5)
                Menu("Duration") {
                    ForEach([10,15,25,30,45,60,90,120], id: \.self) { m in Button(Display.minutes(m)) { item.duration = m } }
                }.fixedSize()
            }.onChange(of: item.day, initial: true) {
                if let date = item.day { model.calendarConnection.load(around: date) }
                else { item.minute = nil }
            }
            HStack {
                optionalDate("Deadline", date: $item.deadline)
                Spacer()
                RecurrencePicker(item: $item, editing: $editingRepeat)
            }
            if item.repetition != .never || item.nextID != nil {
                RecurrenceSummary(item: item, edit: { editingRepeat = true }, open: { save(open: $0) })
            }
            if item.minute != nil {
                HStack {
                    Picker("Remind", selection: $item.reminder) {
                        Text("Never").tag(Int?.none)
                        ForEach(Set([0,5,10,15,30,60,item.reminder ?? 0]).sorted(), id: \.self) { m in Text(m == 0 ? "At start" : "\(m) min before").tag(Optional(m)) }
                    }.frame(width: 222)
                    Spacer()
                }
            }
            if item.reminder != nil && !model.prefs.alerts && item.minute != nil {
                Button("Enable notifications to receive reminders") { model.requestAlerts() }.buttonStyle(.plain).foregroundStyle(.brand)
            }
            let warnings = Planner().warnings(for: item, tasks: model.planningTasks, workHours: model.weeklyHours)
            if !warnings.isEmpty {
                ScheduleWarnings(warnings: warnings)
            } else if chosenTime != nil {
                InfoTag("Opening selected", symbol: "checkmark.circle", color: .tide)
            }
        }
    }
    func optionalDate(_ label: String, date: Binding<Date?>) -> some View {
        HStack(spacing: 6) {
            Toggle(label, isOn: Binding(get: { date.wrappedValue != nil }, set: { date.wrappedValue = $0 ? Calendar.current.startOfDay(for: Date()) : nil }))
                .fixedSize()
            if date.wrappedValue != nil {
                DatePicker(label, selection: Binding(get: { date.wrappedValue ?? Date() }, set: { date.wrappedValue = Calendar.current.startOfDay(for: $0) }),
                           displayedComponents: .date).labelsHidden()
            }
        }
    }
    var organization: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if addingProject {
                    TextField("Project name", text: $newProject)
                } else {
                    Picker("Project", selection: $item.projectID) {
                        Text("None").tag(UUID?.none)
                        ForEach(model.projects) { p in Text(p.name).tag(Optional(p.id)) }
                    }
                }
                IconButton(addingProject ? "Cancel new project" : "New project", addingProject ? "xmark" : "plus") { addingProject.toggle() }
                Spacer()
                Picker("Priority", selection: $item.priority) {
                    ForEach(0..<4, id: \.self) { n in Text(["None","Low","Medium","High"][n]).tag(n) }
                }.frame(width: 168)
            }
            if !item.isDone {
                HStack(spacing: 10) {
                    Picker("Progress", selection: $item.progress) {
                        ForEach(TaskProgress.allCases, id: \.self) { stage in
                            Text(stage.label).tag(stage)
                        }
                    }.pickerStyle(.segmented).frame(maxWidth: 356)
                    if item.progress == .hold {
                        InfoTag("Skip auto-planning", symbol: "pause.circle", color: .amber, dense: true)
                            .help("Existing dates and times stay in place.")
                    }
                }
            }
            HStack(spacing: 12) {
                Text("Tags").foregroundStyle(.mutedInk).frame(width: 40, alignment: .leading)
                TagInput(tags: $item.tags, pending: $pendingTag, candidates: model.tasks.flatMap(\.tags))
            }
        }
    }
    var checklist: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Steps").fontWeight(.semibold)
                if !item.steps.isEmpty { Text("\(item.steps.filter(\.isDone).count) of \(item.steps.count)").foregroundStyle(.secondary) }
                Spacer()
                if !isNew && item.canDivide {
                    Button(item == initial && pendingTag.isEmpty && nextStep.isEmpty ? "Split into parts…" : "Save and split…",
                           systemImage: "rectangle.split.3x1") {
                        if item == initial && pendingTag.isEmpty && nextStep.isEmpty {
                            model.modal = .divide(item)
                        } else { save(divide: true) }
                    }.buttonStyle(.link)
                }
            }
            ForEach($item.steps) { $step in
                HStack {
                    Toggle("Complete step", isOn: $step.isDone).labelsHidden()
                    TextField("Step", text: $step.title).textFieldStyle(.plain).strikethrough(step.isDone)
                    IconButton("Delete step", "xmark") { let id = step.id; item.steps.removeAll { $0.id == id } }
                }
            }
            HStack {
                TextField("Add a step", text: $nextStep).onSubmit(addStep)
                Button("Add", action: addStep).disabled(nextStep.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }
    @ViewBuilder var links: some View {
        if model.enabled(.listening), !isNew {
            ForEach(model.items(ListeningRecording.self)) { audio in
                ForEach(audio.clips.filter { $0.taskID == item.id }) { clip in
                    Button("Save and open “" + clip.title + "”", systemImage: "waveform") {
                        save(then: .listening, destination: audio.id, section: .listeningClip(clip.id))
                    }.buttonStyle(.link).lineLimit(2).help(audio.title + "  " + clip.span.label)
                }
            }
        }
        if model.enabled(.library) {
            ForEach(model.items(Note.self).filter { $0.relatedTaskIDs.contains(item.id) }) { note in
                Button(note.title, systemImage: "doc.text") { save(then: .library, destination: note.id) }.buttonStyle(.link)
            }
        }
        if model.enabled(.research) {
            ForEach(model.items(ResearchQuestion.self).filter { $0.taskID == item.id }) { q in
                Button(q.title, systemImage: "text.magnifyingglass") { save(then: .research, destination: q.id) }.buttonStyle(.link)
            }
        }
        if model.enabled(.agents) {
            ForEach(model.items(AgentRun.self).filter { $0.taskID == item.id }) { run in
                Button { save(then: .agents, destination: run.id) } label: {
                    HStack(spacing: 8) {
                        AgentActivityLabel(status: run.status)
                        Text(run.summary).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.mutedInk).font(.caption)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }
    func addStep() {
        let title = nextStep.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { item.steps.append(Step(title: title)); nextStep = "" }
    }
    func save(force: Bool = false, toggle: Bool = false, then page: ModuleID? = nil, destination: UUID? = nil, open link: WorkItem? = nil, divide: Bool = false, section: PageSection = .main) {
        addStep()
        item.title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        item.tags = TagInput.includingDraft(item.tags, pendingTag)
        pendingTag = ""
        item.steps.removeAll { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        do {
            var completion: Triage.Receipt?
            try model.db.transaction {
                if !isNew {
                    guard let stored = try model.db.get(WorkItem.self, id: item.id) else {
                        throw DaymarkError("This task was removed elsewhere. Close the editor to refresh.")
                    }
                    guard stored.nextID == initial.nextID, stored.completedAt == initial.completedAt else {
                        throw DaymarkError("Completion changed elsewhere. Reopen this task to see the latest occurrence.")
                    }
                    if !force, stored != initial { conflict = true; return }
                }
                if let day = item.day, let minute = item.minute, Planner().date(on: day, minute: minute) == nil {
                    throw DaymarkError("The clock skips this time. Choose another start time.")
                }
                if let chosenTime, chosenTime == SuggestedTime(item: item) {
                    let hours = PlannerPreference.hours(start: workStart, end: workEnd)
                    try chosenTime.validate(item, in: model, hours: hours, gap: min(1440, max(workGap, 0)))
                }
                if addingProject {
                    let name = newProject.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { throw DaymarkError("Enter a project name.") }
                    let project = Project(name: name)
                    try model.db.save(project)
                    item.projectID = project.id
                }
                try model.db.storeTask(item)
                if toggle { completion = try Triage(database: model.db).toggle(item) }
            }
            guard !conflict else { return }
            model.reload()
            if divide, let current = model.dependencies.items[item.id] {
                model.modal = .divide(current)
                return
            }
            if let link {
                if let fresh = model.dependencies.items[link.id] {
                    model.editTask(fresh)
                } else {
                    model.modal = nil
                    model.toast("Saved changes. The linked task no longer exists.")
                }
                return
            }
            model.modal = nil
            if let completion {
                let message = completion.spawned?.day.map { "Next task on " + $0.formatted(date: .abbreviated, time: .omitted) }
                    ?? (completion.after.isDone ? "Task completed" : "Task reopened")
                model.toast(message) { [weak model] in
                    model?.write { try Triage(database: $0).undo(completion) }
                }
            }
            if let page { model.go(page, id: destination ?? item.id, section: section) }
        } catch { localError = error.localizedDescription }
    }
}

struct ProjectEditor: View {
    @EnvironmentObject var model: Workspace
    @State private var project: Project
    @State private var confirm = false
    @State private var original: Project?
    @State private var issue: String?
    init(initial: Project, existing: Bool) {
        _project = State(initialValue: initial)
        _original = State(initialValue: existing ? initial : nil)
    }
    var body: some View {
        let existing = original != nil
        VStack(alignment: .leading, spacing: 16) {
            Text(existing ? "Edit project" : "New project").font(.title2.bold())
            TextField("Name", text: $project.name)
            TextField("What does finished look like?", text: $project.details, axis: .vertical).lineLimit(2...4)
            HStack(spacing: 13) {
                ForEach(["blue","purple","teal","green","orange","red"], id: \.self) { tint in
                    Button { project.tint = tint } label: {
                        Circle().fill(Color.project(tint)).frame(width: 22, height: 22)
                            .overlay { if project.tint == tint { Image(systemName: "checkmark").foregroundStyle(.white).bold() } }
                    }.buttonStyle(.plain).accessibilityLabel(tint)
                }
                Spacer()
                if existing { Toggle("Archive", isOn: $project.archived) }
            }
            if let issue { Text(issue).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if existing { Button("Delete…", role: .destructive) { confirm = true } }
                Spacer()
                Button("Cancel") { model.modal = nil }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
                    .disabled(project.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 425)
            .confirmationDialog("Delete this project?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Delete project", role: .destructive) {
                    guard let original else { return }
                    do {
                        try model.db.removeProject(original)
                        finish(id: nil)
                    } catch { issue = error.localizedDescription }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Tasks will stay in your workspace. The project description and its milestones will be removed.") }
    }

    private func save() {
        do {
            let saved = try model.db.updateProject(project, replacing: original)
            finish(id: saved.id)
        } catch { issue = error.localizedDescription }
    }

    private func finish(id: UUID?) {
        model.reload()
        model.modal = nil
        if model.page == .projects || !model.enabled(.tasks) { model.go(.projects, id: id) }
        else if model.enabled(.tasks) { model.go(.tasks, id: id) }
    }
}
