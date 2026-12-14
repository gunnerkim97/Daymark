import SwiftUI
import DaymarkCore

struct BoardContent: View {
    @EnvironmentObject private var model: Workspace
    let item: BoardItem
    var previewStyle: DashboardStyle?

    var body: some View {
        if let id = item.target {
            if item.title(in: model) == nil {
                VStack(spacing: 11) {
                    Label("Source unavailable", systemImage: "pin.slash").font(.headline)
                    Text("It may have been deleted or archived.").foregroundStyle(.mutedInk)
                        .multilineTextAlignment(.center).font(.callout)
                    Button("Remove pin") { model.adjustPin(item, add: false) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch item.module {
                case .tasks:
                    if item.singleTask, let task = model.dependencies.items[id] {
                        BoardTask(item: task)
                    } else if let view = model.taskView(id: id) { BoardTaskList(view: view) }
                case .projects:
                    if let project = model.projects.first(where: { $0.id == id }) { BoardProject(project: project) }
                case .library:
                    if let note = model.item(Note.self, id: id) { BoardNote(note: note) }
                case .research:
                    if let question = model.item(ResearchQuestion.self, id: id) { BoardQuestion(question: question) }
                default: EmptyView()
                }
            }
        } else { (previewStyle ?? model.prefs.style(item)).content(for: item.module) }
    }
}

private struct BoardTaskList: View {
    @EnvironmentObject private var model: Workspace
    let view: TaskViewRule
    @State private var cache = TaskListCache()

    var body: some View {
        let result = cache.read(in: model, scope: .all, view: view)
        let matches = result.items
        let minutes = result.remaining
        VStack(alignment: .leading, spacing: 0) {
            Button { model.go(.tasks, id: view.id) } label: {
                HStack(spacing: 6) {
                    InfoTag(matches.count == 1 ? "1 task" : "\(matches.count) tasks", color: view.taskViewTint)
                    Spacer()
                    if minutes > 0 { Text(Display.minutes(minutes) + " left").foregroundStyle(.mutedInk) }
                }.font(.system(size: 12, weight: .medium)).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if matches.isEmpty {
                Text("No tasks match right now.").font(.callout).foregroundStyle(.mutedInk)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geo in
                    VStack(spacing: 0) {
                        ForEach(matches.prefix(4)) { task in
                            TaskLine(task: task, compact: true, showDetails: geo.size.width >= 480)
                        }
                    }
                }.frame(height: CGFloat(min(matches.count, 4)) * 35).padding(.top, 4)
            }
            Spacer(minLength: 0)
            Button(matches.count > 4 ? "View all \(matches.count)" : "Open task view", systemImage: "arrow.up.right") {
                model.go(.tasks, id: view.id)
            }.buttonStyle(.plain).foregroundStyle(.brand).font(.system(size: 12, weight: .medium))
        }
    }
}

private struct BoardProject: View {
    @EnvironmentObject private var model: Workspace
    let project: Project

    var body: some View {
        let tasks = model.tasks.filter { $0.projectID == project.id }
        let remaining = tasks.filter { !$0.isDone }.sorted(by: WorkItem.plannedOrder)
        let complete = tasks.count - remaining.count
        let color = Color.project(project.tint)
        let next = (project.milestones ?? []).filter { !$0.isDone }.min { $0.day < $1.day }
        VStack(alignment: .leading, spacing: 9) {
            Button { model.go(.projects, id: project.id) } label: {
                HStack(spacing: 9) {
                    ZStack {
                        Circle().stroke(.wash, lineWidth: 4)
                        Circle().trim(from: 0, to: CGFloat(complete) / CGFloat(max(1, tasks.count)))
                            .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                    }.frame(width: 34, height: 34).padding(2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(complete) of \(tasks.count) complete").fontWeight(.medium)
                        Text(Display.minutes(remaining.reduce(0) { $0 + $1.duration }) + " left")
                            .font(.system(size: 12)).foregroundStyle(.mutedInk)
                    }
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let next {
                Button { model.go(.projects, id: project.id, date: next.day) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "diamond.fill").font(.system(size: 9)).foregroundStyle(color)
                        Text(next.title).lineLimit(1)
                        Spacer(minLength: 0)
                        InfoTag(next.day.formatted(.dateTime.month(.abbreviated).day()), color: color, dense: true)
                    }.font(.system(size: 12, weight: .medium)).padding(8)
                        .background(color.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).help("Open the milestone date")
            }
            if model.enabled(.tasks) && !remaining.isEmpty {
                VStack(spacing: 0) {
                    ForEach(remaining.prefix(next == nil ? 3 : 2)) { task in TaskLine(task: task, compact: true) }
                }
            } else if !model.enabled(.tasks) {
                Text(project.details).lineLimit(3).foregroundStyle(.mutedInk)
            } else if tasks.isEmpty {
                Text("No tasks yet").foregroundStyle(.mutedInk)
            } else {
                Label("All tasks complete", systemImage: "checkmark.circle").foregroundStyle(.good)
            }
            Spacer(minLength: 0)
            HStack {
                Button("Project details") { model.go(.projects, id: project.id) }
                Spacer()
                if model.enabled(.tasks) {
                    Button("Add task", systemImage: "plus") {
                        var task = WorkItem(title: "")
                        task.projectID = project.id
                        model.modal = .task(task, isNew: true)
                    }
                }
            }.buttonStyle(.plain).foregroundStyle(.brand).font(.system(size: 12, weight: .medium))
        }
    }
}

private struct BoardNote: View {
    @EnvironmentObject private var model: Workspace
    let note: Note
    private func formatted(_ text: String) -> AttributedString {
        var value = AttributedString()
        for span in ReadingSpan.parse(text) {
            let text: String
            if case .note(let name) = span.destination { text = name }
            else { text = span.text }
            var run = AttributedString(text)
            run.inlinePresentationIntent = span.intent
            if span.destination != nil { run.foregroundColor = Color.tide }
            if span.highlighted { run.backgroundColor = Color.amber.opacity(0.16) }
            value.append(run)
        }
        return value
    }
    var body: some View {
        let meeting = note.displayMeeting
        let content = meeting.map { $0.decisions.isEmpty ? $0.discussion : $0.decisions } ?? note.body
        let excerpt = content.prefix(900).split(separator: "\n").prefix(7)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#> \t")) }.joined(separator: "\n")
        VStack(alignment: .leading, spacing: 10) {
            Button { model.go(.library, id: note.id) } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        if note.decision != nil {
                            DecisionStatus(note: note, index: model.decisions)
                        } else {
                            InfoTag(meeting == nil ? note.origin : "Meeting", symbol: meeting == nil ? "doc.text" : "person.2", color: .tide)
                        }
                        Spacer()
                        Text((meeting?.day ?? note.updatedAt).formatted(.dateTime.month(.abbreviated).day()))
                            .font(.caption).foregroundStyle(.mutedInk).lineLimit(1)
                    }
                    Text(formatted(excerpt.isEmpty ? "Open this note to see its details." : excerpt))
                        .font(.system(size: 13)).lineSpacing(3).lineLimit(6)
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                if let decision = note.decision {
                    InfoTag(model.decisions.due(note, now: model.now) ? "Review due" : "Version \(decision.number)",
                            symbol: "checkmark.seal", color: model.decisions.due(note, now: model.now) ? .amber : .iris, dense: true)
                } else if let meeting, !meeting.actions.isEmpty {
                    InfoTag(meeting.actions.count == 1 ? "1 action" : "\(meeting.actions.count) actions",
                            symbol: "checklist", color: .brand, dense: true)
                } else {
                    ForEach(Array(note.tags.prefix(2).enumerated()), id: \.offset) { _, tag in
                        InfoTag(tag, symbol: "number", color: .tide, dense: true)
                    }
                }
                Spacer(minLength: 1)
                if note.decision != nil {
                    Button("History", systemImage: "clock.arrow.circlepath") { model.openDecisions(note.id) }
                        .font(.system(size: 12, weight: .medium)).buttonStyle(.plain).foregroundStyle(.brand).fixedSize()
                } else {
                    Button("Recall", systemImage: "text.quote") { model.modal = .recall("", note: note.id) }
                        .font(.system(size: 12, weight: .medium)).buttonStyle(.plain).foregroundStyle(.brand).fixedSize()
                }
            }
        }
    }
}

private struct BoardQuestion: View {
    @EnvironmentObject private var model: Workspace
    let question: ResearchQuestion
    @State private var reading: Note?

    var body: some View {
        let sources = question.sourceIDs.compactMap { model.item(Note.self, id: $0) }
        let unread = sources.filter { !question.reviewedIDs.contains($0.id) }
        let progress = sources.count - unread.count
        VStack(alignment: .leading, spacing: 9) {
            Button { model.go(.research, id: question.id) } label: {
                HStack {
                    Text("\(progress) of \(sources.count) read").fontWeight(.medium)
                    Spacer()
                    InfoTag("\(question.highlights.count)", symbol: "highlighter", color: .amber)
                        .accessibilityLabel("\(question.highlights.count) highlights")
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            GeometryReader { geo in
                Capsule().fill(.wash)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Color.brand)
                            .frame(width: geo.size.width * CGFloat(progress) / CGFloat(max(1, sources.count)))
                    }
            }.frame(height: 5)
                .accessibilityElement().accessibilityLabel("Sources reviewed")
                .accessibilityValue("\(progress) of \(sources.count)")
            if sources.isEmpty {
                Text("Add a source to start reading.").foregroundStyle(.mutedInk)
            } else if unread.isEmpty {
                Label("All sources reviewed", systemImage: "checkmark.circle").foregroundStyle(.good)
            } else {
                ForEach(unread.prefix(3)) { note in
                    Button { reading = note } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "doc.text").foregroundStyle(.tide)
                            Text(note.title).lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                        }.frame(height: 24).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
            Button("Open question", systemImage: "arrow.up.right") { model.go(.research, id: question.id) }
                .font(.system(size: 12, weight: .medium)).buttonStyle(.plain).foregroundStyle(.brand)
        }.sheet(item: $reading) { note in
            ResearchReader(questionID: question.id, source: note, isSource: true)
        }
    }
}
