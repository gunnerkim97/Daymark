import SwiftUI
import DaymarkCore

/// Every shortcut applies to the card on screen. A project choice is staged
/// until filing, scheduling or completing. Skip never writes a staged choice.
struct TriageSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    var projectID: UUID? = nil

    private enum Page { case review, date, projects }
    @State private var page = Page.review
    @State private var queue: [WorkItem] = []
    @State private var history: [Triage.Receipt?] = []
    @State private var kept: [Triage.Receipt] = []
    @State private var proposedProject: UUID?
    @State private var highlightedProject: UUID?
    @State private var moveDeadline = false
    @State private var pickedDay = Date()
    @State private var issue: String?
    @State private var blockedUndo = false
    @FocusState private var focus: Page?

    private var task: WorkItem? { queue.indices.contains(history.count) ? queue[history.count] : nil }
    private var total: Int { queue.count + kept.count }
    private var reviewed: Int { history.count + kept.count }
    private var today: Date { Calendar.current.startOfDay(for: model.now) }
    private var tomorrow: Date { Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today }
    private var service: Triage { Triage(database: model.db) }
    private var projects: [Project] { model.projects.filter { !$0.archived } }

    var body: some View {
        Group {
            switch page {
            case .review: review
            case .date: datePage
            case .projects: projectPage
            }
        }
        .padding(22)
        .frame(width: 540, height: 478)
        .background(.canvas)
        .onAppear {
            guard queue.isEmpty else { return }
            queue = Triage.queue(model.tasks, projectID: projectID, today: today)
            resetCard()
        }
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Triage").font(.title2.weight(.semibold)).foregroundStyle(.ink)
                if let projectID, let project = model.item(Project.self, id: projectID) {
                    Text(project.name).font(.callout).foregroundStyle(.mutedInk).lineLimit(1)
                }
                Spacer()
                if total > 0 {
                    Text("\(reviewed) of \(total) reviewed")
                        .foregroundStyle(.mutedInk).monospacedDigit()
                }
            }
            if total > 0 {
                ProgressView(value: Double(reviewed), total: Double(total))
                    .tint(.brand).accessibilityLabel("Review progress")
            }
            if let issue {
                HStack {
                    Text(issue).foregroundStyle(.coral).font(.callout).lineLimit(3)
                    Spacer(minLength: 4)
                    if blockedUndo {
                        Button("Keep edits") { keepEdits() }.help("Keep newer edits and allow undoing the previous review")
                    }
                }
            }
            if let task {
                card(task)
                if model.item(WorkItem.self, id: task.id) != task {
                    HStack {
                        Text("This task has changed since you opened triage.").foregroundStyle(.amber)
                        Spacer()
                        Button("Refresh") { refresh(task) }.keyboardShortcut("r")
                    }
                } else {
                    decisions(task)
                }
            } else {
                summary
            }
            HStack(spacing: 14) {
                Button { undo() } label: { Label("Undo  ⌘Z", systemImage: "arrow.uturn.backward") }
                    .keyboardShortcut("z").disabled(history.isEmpty)
                    .accessibilityLabel("Undo review")
                    .help("Undo the last review, including a skip")
                Spacer()
                if task != nil {
                    Button("Skip  S") { advance(nil) }.keyboardShortcut("s", modifiers: [])
                        .accessibilityLabel("Skip task")
                        .help("Leave the task unchanged")
                }
                Button(task == nil ? "Done" : "Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
    }

    private func card(_ item: WorkItem) -> some View {
        let late = item.isOverdue(asOf: today)
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    InfoTag(late ? "Overdue" : "Inbox", symbol: late ? "clock.badge.exclamationmark" : "tray", color: late ? .coral : .brand)
                    if item.priority > 0 {
                        InfoTag(item.priorityName, symbol: "flag.fill", color: item.priorityTint)
                    }
                    Spacer()
                    if !item.steps.isEmpty {
                        let count = item.steps.filter(\.isDone).count
                        InfoTag("\(count) of \(item.steps.count)", symbol: "checklist", color: .tide)
                            .accessibilityLabel("Checklist, \(count) of \(item.steps.count) done")
                    }
                    InfoTag(Display.minutes(item.duration), symbol: "timer", color: .mutedInk)
                }
                Text(item.title).font(.system(size: 21, weight: .semibold)).foregroundStyle(.ink)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                if item.day != nil || item.deadline != nil {
                    HStack(spacing: 18) {
                        if let day = item.day {
                            Label("Planned \(day.formatted(date: .abbreviated, time: .omitted))", systemImage: "calendar")
                        }
                        if let due = item.deadline {
                            Label("Due \(due.formatted(date: .abbreviated, time: .omitted))", systemImage: "flag")
                                .foregroundStyle(due < today ? Color.coral : .mutedInk)
                        }
                    }.foregroundStyle(.mutedInk).font(.callout)
                }
                if !item.notes.isEmpty { Text(item.notes).foregroundStyle(.mutedInk).textSelection(.enabled) }
                if !item.tags.isEmpty || item.repetition != .never {
                    TagFlow {
                        if item.repetition != .never {
                            InfoTag(item.repetition.rawValue.capitalized, symbol: "repeat", color: .tide)
                        }
                        ForEach(Array(item.tags.enumerated()), id: \.offset) { _, tag in
                            InfoTag(tag, symbol: "tag", color: .iris)
                        }
                    }
                }
                ForEach(item.steps) { step in
                    Label(step.title, systemImage: step.isDone ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(step.isDone ? Color.good : .mutedInk)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.id(item.id).panel(padding: 16)
    }

    private func decisions(_ item: WorkItem) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Button {
                    highlightedProject = proposedProject
                    page = .projects
                } label: {
                    let project = proposedProject.flatMap { model.item(Project.self, id: $0) }
                    HStack {
                        Image(systemName: "folder.fill").foregroundStyle(Color.project(project?.tint ?? "blue"))
                        Text(project?.name ?? "No project").lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption)
                        keycap("P")
                    }
                }.buttonStyle(.plain).keyboardShortcut("p", modifiers: []).help("Choose project")
                    .accessibilityLabel("Choose project")
                    .accessibilityValue(proposedProject.flatMap { model.item(Project.self, id: $0)?.name } ?? "No project")
                Spacer()
                if proposedProject != item.projectID {
                    Button("File only  F") { decide(.file) }.keyboardShortcut("f", modifiers: [])
                        .accessibilityLabel("File without changing the day")
                        .help("Save the project and keep the current date")
                }
                Button("Complete  ⌘↩") { decide(.complete) }.keyboardShortcut(.return, modifiers: .command)
                    .accessibilityLabel("Mark task complete")
                    .help(item.repetition == .never ? "Mark complete" : "Mark complete and continue the series")
            }
            if item.deadline != nil {
                HStack {
                    Toggle("Move deadline if I plan past it", isOn: $moveDeadline)
                        .keyboardShortcut("d", modifiers: []).help("Toggle with D")
                    keycap("D")
                }
            }
            if let minute = item.minute {
                Label("Choosing a day removes the \(Display.time(minute)) time block.", systemImage: "clock")
                    .font(.callout).foregroundStyle(.amber)
            }
            HStack(spacing: 10) {
                dayButton("Today", "1", "sun.max") { decide(.schedule(today, moveDeadline: moveDeadline)) }
                dayButton("Tomorrow", "2", "sunrise") { decide(.schedule(tomorrow, moveDeadline: moveDeadline)) }
                dayButton("Pick date", "3", "calendar") { pickedDay = tomorrow; page = .date }
            }
        }
    }

    private func dayButton(_ title: String, _ key: Character, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(.brand)
                Text(title).fontWeight(.medium)
                Spacer(minLength: 2)
                keycap(String(key))
            }.padding(11).frame(maxWidth: .infinity).background(.paper, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.line))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).keyboardShortcut(KeyEquivalent(key), modifiers: []).accessibilityLabel(title)
    }

    private func keycap(_ value: String) -> some View {
        Text(value).font(.system(size: 11, weight: .semibold, design: .rounded))
            .frame(width: 19, height: 19).foregroundStyle(.mutedInk)
            .background(.wash, in: RoundedRectangle(cornerRadius: 4)).accessibilityHidden(true)
    }

    private var datePage: some View {
        VStack(spacing: 14) {
            Text("Choose a day").font(.title2.weight(.semibold))
            Text(task?.title ?? "").font(.callout).foregroundStyle(.mutedInk).lineLimit(2)
            Spacer()
            DatePicker("Date", selection: $pickedDay, in: today..., displayedComponents: .date)
                .labelsHidden().datePickerStyle(.graphical).fixedSize()
            DatePicker("Planned day", selection: $pickedDay, in: today..., displayedComponents: .date)
                .datePickerStyle(.field).focused($focus, equals: .date)
            if let deadline = task?.deadline, deadline < Calendar.current.startOfDay(for: pickedDay) {
                InfoTag(moveDeadline ? "Deadline moves to the selected day" : "Deadline stays \(deadline.formatted(date: .abbreviated, time: .omitted))",
                        symbol: "flag", color: moveDeadline ? .brand : .amber)
            }
            Spacer()
            HStack {
                Button("Back") { page = .review }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Schedule") {
                    page = .review
                    decide(.schedule(pickedDay, moveDeadline: moveDeadline))
                }.keyboardShortcut(.defaultAction)
            }
        }.onAppear { focus = .date }
    }

    private var projectPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose a project").font(.title2.weight(.semibold))
            Text("Your selection applies when you file, plan or complete this task.")
                .foregroundStyle(.mutedInk)
            List(selection: $highlightedProject) {
                projectChoice(nil, index: 0)
                ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
                    projectChoice(project, index: index + 1).tag(project.id)
                }
            }.focused($focus, equals: .projects).scrollContentBackground(.hidden).panel(padding: 8)
            HStack {
                Button("Cancel") { page = .review }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Choose") {
                    proposedProject = highlightedProject
                    page = .review
                }.keyboardShortcut(.defaultAction)
            }
        }.onAppear { focus = .projects }
    }

    private func projectChoice(_ project: Project?, index: Int) -> some View {
        Button {
            proposedProject = project?.id
            page = .review
        } label: {
            HStack {
                Image(systemName: project == nil ? "folder" : "folder.fill")
                    .foregroundStyle(Color.project(project?.tint ?? "blue"))
                Text(project?.name ?? "No project").lineLimit(1)
                Spacer()
                if index <= 9 { keycap(String(index)) }
            }.padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .keyboardShortcut(index <= 9 ? KeyboardShortcut(KeyEquivalent(Character(String(index))), modifiers: []) : nil)
    }

    private var summary: some View {
        let saved = history.compactMap { $0 } + kept
        let complete = saved.filter { $0.after.isDone }.count
        let message = total == 0 ? "Your inbox is clear and no tasks are overdue." :
            (history.isEmpty ? "Newer edits have been kept." : "You can still undo your last decision before closing.")
        return VStack(spacing: 14) {
            EmptyPanel(total == 0 ? "Nothing to review" : "Review complete", symbol: "checkmark.circle", message: message)
            if total > 0 {
                HStack {
                    InfoTag("\(saved.count - complete) planned or filed", symbol: "calendar", color: .brand)
                    InfoTag("\(complete) completed", symbol: "checkmark", color: .good)
                    InfoTag("\(total - saved.count) skipped", symbol: "forward", color: .mutedInk)
                }.padding(.bottom)
            }
        }.panel()
    }

    private func resetCard() {
        proposedProject = task?.projectID
        moveDeadline = false
        blockedUndo = false
        issue = nil
    }

    private func refresh(_ snapshot: WorkItem) {
        model.reload()
        if let current = model.item(WorkItem.self, id: snapshot.id),
           !Triage.queue([current], projectID: projectID, today: today).isEmpty {
            queue[history.count] = current
        } else {
            queue.remove(at: history.count)
        }
        resetCard()
    }

    private func decide(_ action: Triage.Decision) {
        guard let task else { return }
        do {
            let receipt = try service.decide(action, on: task, projectID: proposedProject)
            model.reload()
            advance(receipt)
        } catch {
            model.reload()
            blockedUndo = false
            issue = error.localizedDescription
        }
    }

    private func advance(_ receipt: Triage.Receipt?) {
        history.append(receipt)
        resetCard()
    }

    private func keepEdits() {
        guard blockedUndo, let entry = history.last, let receipt = entry else { return }
        history.removeLast()
        queue.remove(at: history.count)
        kept.append(receipt)
        blockedUndo = false
        issue = nil
    }

    private func undo() {
        guard let last = history.last else { return }
        do {
            if let last { try service.undo(last); model.reload() }
            history.removeLast()
            resetCard()
        } catch {
            model.reload()
            issue = error.localizedDescription
            blockedUndo = true
        }
    }
}
