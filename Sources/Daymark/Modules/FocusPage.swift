import SwiftUI
import DaymarkCore

struct FocusPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var chosen: UUID?
    @State private var choosing = false
    @State private var editing: FocusSession?

    private var tasksOn: Bool { model.enabled(.tasks) }
    private var session: FocusSession? { model.currentSession }
    private var task: WorkItem? {
        guard tasksOn else { return nil }
        if let session {
            guard let id = session.taskID else { return nil }
            return model.dependencies.items[id]
        }
        guard let chosen, let task = model.dependencies.items[chosen], !task.isDone else { return nil }
        return task
    }

    private var suggestions: [WorkItem] {
        guard tasksOn, session == nil, task == nil else { return [] }
        let dependencies = model.dependencies
        return Array(model.tasks.filter {
            !$0.isDone && $0.progress != .hold && ($0.belongs(to: model.now) || $0.deadline.map { Calendar.current.isDate($0, inSameDayAs: model.now) } == true)
                && !dependencies.blocked($0)
        }.sorted(by: WorkItem.plannedOrder).prefix(3))
    }

    var body: some View {
        let linked = task
        let ready = suggestions
        let history = model.items(FocusSession.self).filter { !$0.active && !$0.isBreak }
            .sorted { $0.startedAt > $1.startedAt }
        let previous = history.first { $0.taskID == linked?.id }
        let recentNote = session?.cue != nil ? session : previous
        let hasContext = linked != nil || !ready.isEmpty
        GeometryReader { geometry in
            let wide = geometry.size.width >= 790 && hasContext
            PageScroll {
                VStack(alignment: .leading, spacing: 16) {
                    controls(linked)
                    if session == nil, let linked, model.hasBefore(linked, moment: .focus) {
                        BeforeFocusCue(task: linked).id(linked.id)
                    }
                    let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 16)) : AnyLayout(VStackLayout(spacing: 14))
                    layout {
                        FocusControl(compact: false, task: linked, minutes: model.prefs.focusMinutes)
                            .frame(maxWidth: .infinity).frame(height: geometry.size.height < 540 ? 264 : 300)
                        if hasContext {
                            FocusTaskCard(task: linked, ready: ready,
                                          active: session != nil, choose: { chosen = $0 })
                            .frame(width: wide ? min(360, geometry.size.width * 0.38) : nil)
                            .frame(minHeight: wide ? (geometry.size.height < 540 ? 211 : 247) : nil, alignment: .top)
                            .panel(padding: 0)
                        }
                    }
                    if session?.isBreak != true, let recentNote, let message = recentNote.cue,
                       (session?.taskID == nil || linked != nil || recentNote.id == session?.id) {
                        FocusCueBanner(text: message, recent: recentNote.id != session?.id) { editing = recentNote }
                    }
                    FocusHistory(rows: history) { editing = $0 }
                }.frame(maxWidth: 1060).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 14)
            }
        }
        .sheet(item: $editing) { row in FocusCueEditor(session: row) }
        .onChange(of: model.location, initial: true) { chosen = model.selection }
        .onChange(of: session?.taskID, initial: true) {
            if let id = session?.taskID { chosen = id }
        }
    }

    @ViewBuilder private func controls(_ linked: WorkItem?) -> some View {
        ModuleToolbar {
            if let session {
                InfoTag(session.paused ? "Paused" : session.isBreak ? "On break" : "Focusing",
                        symbol: session.paused ? "pause.fill" : session.isBreak ? "cup.and.saucer" : "timer",
                        color: session.isBreak ? .tide : .iris)
                if let end = session.predictedEnd {
                    HStack(spacing: 5) {
                        Text("Ends")
                        Text(end, style: .time).monospacedDigit()
                    }.foregroundStyle(.mutedInk)
                }
                Spacer(minLength: 3)
                if !session.isBreak {
                    if tasksOn {
                        Button("Capture for later", systemImage: "tray.and.arrow.down") { model.modal = .capture }
                            .help("Capture another task without stopping the timer (⌘N)")
                    }
                    if session.cue == nil {
                        Button("Add note", systemImage: "bookmark") { editing = session }
                            .help("Leave a note for the next session")
                    }
                }
            } else {
                if tasksOn {
                    Button {
                        choosing = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "checklist")
                            Text(linked == nil ? "Choose task" : "Change task")
                            Image(systemName: "chevron.down").font(.caption2)
                        }
                    }.popover(isPresented: $choosing) {
                        FocusTaskPicker(selected: linked?.id) { chosen = $0; choosing = false }
                    }
                    if linked != nil {
                        IconButton("Switch to open focus", "xmark.circle") { chosen = nil }
                    }
                }
                Spacer(minLength: 4)
                FocusPresets(choices: [15,25,45,60], value: $model.prefs.focusMinutes).frame(width: 180)
                Stepper("\(model.prefs.focusMinutes) min", value: $model.prefs.focusMinutes, in: 1...240)
                    .monospacedDigit().fixedSize().accessibilityLabel("Focus length in minutes")
            }
            IconButton("Open Mini Focus (⇧⌘0)", "pip.enter") { model.showMiniFocus?(linked?.id) }
        }
    }
}

struct FocusTaskPicker: View {
    @EnvironmentObject private var model: Workspace
    let selected: UUID?
    var includeCompleted = false
    let choose: (UUID?) -> Void
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var highlight = 0

    private var rows: [WorkItem] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let projects = Set((model.enabled(.projects) ? model.projects : []).filter { $0.name.localizedCaseInsensitiveContains(text) }.map(\.id))
        return model.tasks.filter { task in
            (includeCompleted || !task.isDone) && (text.isEmpty || task.title.localizedCaseInsensitiveContains(text)
                || task.projectID.map(projects.contains) == true || task.tags.contains { $0.localizedCaseInsensitiveContains(text) })
        }.sorted {
            if includeCompleted, $0.completedAt != $1.completedAt {
                return ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast)
            }
            return WorkItem.plannedOrder($0, $1)
        }
    }

    var body: some View {
        let options = rows
        let results = Array(options.prefix(80))
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField(model.enabled(.projects) ? "Task, project or tag" : "Task or tag", text: Binding(get: { query }, set: { query = $0; highlight = 0 }))
                    .focused($searching)
                    .onKeyPress(.upArrow) { highlight = max(0, highlight - 1); return .handled }
                    .onKeyPress(.downArrow) { highlight = max(0, min(results.count - 1, highlight + 1)); return .handled }
                    .onSubmit {
                        // Recompute on Return, including when the field committed before its
                        // next render or selection changed just before typing.
                        let current = rows.prefix(80)
                        if current.indices.contains(highlight) { choose(current[highlight].id) }
                    }
                if selected != nil, !includeCompleted {
                    Button("Open focus") { choose(nil) }
                }
            }
            if results.isEmpty {
                EmptyPanel(includeCompleted ? "No tasks found" : "No open tasks", symbol: "checklist",
                           message: query.isEmpty ? "Start open focus or add a task first." : "Try a different search.")
                    .frame(height: 100)
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, task in
                                Button { choose(task.id) } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: task.id == selected ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(task.id == selected ? Color.brand : .mutedInk)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(verbatim: task.title).lineLimit(1).fontWeight(.medium)
                                            HStack(spacing: 5) {
                                                if task.isDone { InfoTag("Done", symbol: "checkmark", color: .good, dense: true) }
                                                FocusTaskFacts(task: task)
                                            }
                                        }
                                        Spacer(minLength: 2)
                                        Text(Display.minutes(task.duration)).foregroundStyle(.mutedInk).monospacedDigit()
                                    }.padding(8).contentShape(Rectangle())
                                        .background(index == highlight ? Color.brand.opacity(0.1) : .clear,
                                                    in: RoundedRectangle(cornerRadius: 8))
                                }.buttonStyle(.plain).help(task.title).id(index)
                            }
                        }
                    }.frame(height: min(290, CGFloat(results.count) * 56))
                        .onChange(of: highlight) { scroll.scrollTo(highlight) }
                        .onChange(of: query) { scroll.scrollTo(0) }
                }
                if options.count > results.count {
                    Text("Showing the first \(results.count) of \(options.count). Type to narrow the list.").font(.caption).foregroundStyle(.mutedInk)
                }
            }
        }.padding(15).frame(width: 370).foregroundStyle(.ink).onAppear { searching = true }
    }
}

struct FocusTaskFacts: View {
    @EnvironmentObject private var model: Workspace
    let task: WorkItem
    var body: some View {
        HStack(spacing: 6) {
            if model.dependencies.blocked(task) {
                InfoTag("Waiting", symbol: "hourglass", color: .amber, dense: true)
            }
            if model.enabled(.projects), let id = task.projectID, let project = model.projects.first(where: { $0.id == id }) {
                InfoTag(project.name, symbol: "folder.fill", color: .project(project.tint), dense: true)
            }
            if let deadline = task.deadline, Calendar.current.isDate(deadline, inSameDayAs: model.now) {
                InfoTag("Due today", symbol: "flag.fill", color: .amber, dense: true)
            } else if let day = task.day {
                let when = Calendar.current.isDate(day, inSameDayAs: model.now)
                    ? task.minute.map(Display.time) ?? "Today"
                    : day.formatted(.dateTime.month(.abbreviated).day())
                Text(when).font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize()
            } else if let date = task.deadline {
                InfoTag("Due " + date.formatted(.dateTime.month(.abbreviated).day()), symbol: "flag.fill", color: .amber, dense: true)
            } else {
                Text("Inbox").font(.system(size: 12)).foregroundStyle(.mutedInk)
            }
        }
    }
}
