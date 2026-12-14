import SwiftUI
import DaymarkCore

struct PeopleFollowUpCard: View {
    @EnvironmentObject private var model: Workspace
    let person: PersonRecord
    let item: PersonRecord.FollowUp
    let today: Date
    let present: (PeopleSheet) -> Void
    @State private var deleting = false

    private var closed: Bool { item.resolvedAt != nil }
    private var task: WorkItem? {
        guard model.enabled(.tasks), let id = item.taskID else { return nil }
        return model.item(WorkItem.self, id: id)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Button(action: resolve) {
                Image(systemName: closed ? "checkmark.circle.fill" : "circle").font(.system(size: 18))
                    .foregroundStyle(closed ? Color.good : .mutedInk)
                    .frame(width: 24, height: 30).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel((closed ? "Reopen " : "Resolve ") + item.title)
                .help(closed ? "Reopen this follow-up" : "Resolve this follow-up without changing any task")
            VStack(alignment: .leading, spacing: 7) {
                Button { edit() } label: {
                    Text(item.title).fontWeight(.medium).lineLimit(3).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help(item.title)
                TagFlow(gap: 6) {
                    InfoTag(item.direction.label, symbol: item.direction.symbol, color: item.direction.color, dense: true)
                    if model.enabled(.library), let source = item.meetingSource {
                        let note = model.item(Note.self, id: source.noteID)
                        Button { model.go(.library, id: source.noteID) } label: {
                            InfoTag(note == nil ? "Meeting unavailable" : "Meeting", symbol: "book", color: .brand, dense: true)
                        }.buttonStyle(.plain).disabled(note == nil).help(note?.title ?? "Original unavailable")
                    }
                    if let date = item.resolvedAt {
                        InfoTag("Resolved " + date.formatted(.dateTime.month(.abbreviated).day()),
                                symbol: "checkmark", color: .good, dense: true)
                    } else if let due = item.due { PeopleDate(date: due, today: today, dense: true) }
                }
            }
            if model.enabled(.tasks) {
                if let task {
                    Button(task.isDone ? "Task done" : "Open task",
                           systemImage: task.isDone ? "checkmark.circle" : "arrow.up.right") {
                        model.editTask(task)
                    }.controlSize(.small).fixedSize().help(task.title)
                } else if item.taskID != nil {
                    Button("Task missing") { present(.link(person, item)) }
                        .controlSize(.small).fixedSize().help("Replace the missing task link")
                } else if !closed {
                    Button("Make task", systemImage: "plus") { create() }
                        .controlSize(.small).fixedSize()
                        .help("Copy the title and due date into a new Inbox task. The follow-up stays open.")
                }
            }
            Menu {
                Button("Edit follow-up…", systemImage: "pencil", action: edit)
                if model.enabled(.tasks) {
                    Button(item.taskID == nil ? "Link existing task…" : "Change task link…", systemImage: "link") {
                        present(.link(person, item))
                    }
                    if item.taskID != nil {
                        Button("Unlink task", systemImage: "link") {
                            model.updatePerson(person, message: "Task unlinked") { next in
                                if let index = next.followUps.firstIndex(where: { $0.id == item.id }) {
                                    next.followUps[index].taskID = nil
                                }
                            }
                        }
                    }
                }
                Divider()
                Button("Delete follow-up…", systemImage: "trash", role: .destructive) { deleting = true }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuIndicator(.hidden).fixedSize().accessibilityLabel("More follow-up actions")
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 14)
            .confirmationDialog("Delete follow-up?", isPresented: $deleting) {
                Button("Delete follow-up", role: .destructive) {
                    model.updatePerson(person, message: "Follow-up deleted") { next in
                        next.followUps.removeAll { $0.id == item.id }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Delete “\(item.title)”? A linked task stays in Tasks.") }
    }

    private func edit() { present(.followUp(person, item, item.direction)) }

    private func resolve() {
        model.updatePerson(person, message: closed ? "Follow-up reopened" : "Follow-up resolved") { next in
            if let index = next.followUps.firstIndex(where: { $0.id == item.id }) {
                next.followUps[index].resolve(!closed, now: model.now)
            }
        }
    }

    private func create() {
        guard model.enabled(.tasks) else { return }
        if model.tasks.contains(where: { PeopleService.matches($0, title: item.title) }) {
            present(.link(person, item))
            return
        }
        do {
            try model.changePeople("Task added to Inbox") { try $0.makeTask(for: item.id, in: person) }
        } catch { model.report(error) }
    }
}

struct PeopleConversationCard: View {
    @EnvironmentObject private var model: Workspace
    let person: PersonRecord
    let log: PersonRecord.Conversation
    let edit: () -> Void
    @State private var deleting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                InfoTag(log.channel.label, symbol: log.channel.symbol, color: person.tint.color, dense: true)
                Text(log.day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()))
                    .font(.callout).foregroundStyle(.mutedInk)
                Spacer()
                IconButton("Edit conversation", "pencil", action: edit)
                IconButton("Delete conversation", "trash") { deleting = true }
            }
            if !log.text.isEmpty { PeopleExcerpt(text: log.text, lines: 4) }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 14)
            .confirmationDialog("Delete conversation?", isPresented: $deleting) {
                Button("Delete conversation", role: .destructive) {
                    model.updatePerson(person, message: "Conversation deleted") { next in
                        next.conversations.removeAll { $0.id == log.id }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Remove this entry? A recurring check-in uses the most recent conversation left in the history.")
            }
    }
}

struct PeopleReferences: View {
    @EnvironmentObject private var model: Workspace
    let person: PersonRecord
    let present: (PeopleSheet) -> Void

    var body: some View {
        let tasks = model.enabled(.tasks) ? person.taskIDs : []
        let notes = model.enabled(.library) ? person.noteIDs : []
        if tasks.isEmpty && notes.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "link").font(.title2).foregroundStyle(.mutedInk)
                Text("Keep reference material close").font(.headline)
                Text("Tasks attached to a specific follow-up stay on its card.").font(.callout).foregroundStyle(.mutedInk)
                Button("Add a link") { present(.link(person, nil)) }
            }.frame(maxWidth: .infinity).padding(.vertical, 18).panel()
        } else {
            LazyVStack(spacing: 9) {
                ForEach(tasks, id: \.self) { id in
                    let value = model.item(WorkItem.self, id: id)
                    reference(id: id, task: true, title: value?.title, done: value?.isDone == true) {
                        if let value { model.editTask(value) }
                    }
                }
                ForEach(notes, id: \.self) { id in
                    let value = model.item(Note.self, id: id)
                    reference(id: id, task: false, title: value?.title, done: false, note: value) {
                        if let value { model.go(.library, id: value.id) }
                    }
                }
            }
        }
    }

    private func reference(id: UUID, task: Bool, title: String?, done: Bool, note: Note? = nil,
                           open: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Button(action: open) {
                HStack(spacing: 9) {
                    Image(systemName: task ? "checklist" : "book").foregroundStyle(task ? Color.brand : .tide)
                    Text(title ?? (task ? "Task unavailable" : "Note unavailable"))
                        .fontWeight(.medium).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 3)
                    if title != nil {
                        if done { InfoTag("Done", symbol: "checkmark", color: .good, dense: true) }
                        Image(systemName: "arrow.up.right").foregroundStyle(.mutedInk)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(title == nil).help(title ?? "Original unavailable")
            if let note, let meeting = note.displayMeeting, !meeting.actions.isEmpty {
                Button("Review actions", systemImage: "checklist") {
                    do {
                        let tasks = model.enabled(.tasks) ? meeting.actions.compactMap(\.taskID).compactMap {
                            model.item(WorkItem.self, id: $0)
                        } : []
                        present(.meetingActions(try PeopleMeetingPlan(person: person, note: note, tasks: tasks)))
                    } catch { model.report(error) }
                }.controlSize(.small).fixedSize().help("Choose meeting actions to track in People")
            }
            IconButton("Remove link", "xmark") {
                model.updatePerson(person, message: "Link removed") { next in
                    if task { next.taskIDs.removeAll { $0 == id } }
                    else { next.unlinkNote(id) }
                }
            }
        }.panel(padding: 13)
    }
}
