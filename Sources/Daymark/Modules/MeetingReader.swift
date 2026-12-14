import SwiftUI
import DaymarkCore

/// The Library owns scrolling, the note title, tags and related records.
struct MeetingReader: View {
    @EnvironmentObject private var model: Workspace
    let note: Note
    let meeting: MeetingRecord
    var index: LibraryIndex? = nil
    var select: ((UUID) -> Void)? = nil
    private enum Editor: String, Identifiable {
        case add, review
        var id: String { rawValue }
    }
    @State private var editor: Editor?
    @State private var unlink: MeetingAction?
    @State private var issue: String?
    private var showTasks: Bool { model.enabled(.tasks) }

    var body: some View {
        let linked = Set(meeting.actions.compactMap(\.taskID))
        let tasks = showTasks ? Dictionary(uniqueKeysWithValues: model.tasks.filter { linked.contains($0.id) }.map { ($0.id, $0) }) : [:]
        VStack(alignment: .leading, spacing: 18) {
            TagFlow {
                InfoTag(meeting.day.formatted(date: .abbreviated, time: .omitted), symbol: "calendar", color: .tide)
                if !meeting.actions.isEmpty {
                    InfoTag(meeting.actions.count == 1 ? "1 action" : "\(meeting.actions.count) actions",
                            symbol: "checklist", color: .brand)
                }
                if !tasks.isEmpty {
                    InfoTag("\(tasks.values.filter(\.isDone).count) of \(tasks.count) done", symbol: "checkmark.circle", color: .good)
                }
            }
            if !meeting.decisions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Decisions", systemImage: "checkmark.seal.fill")
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(.good)
                    reading(meeting.decisions)
                }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.good.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
            }
            if !meeting.actions.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Actions").font(.system(size: 15, weight: .semibold))
                        Spacer()
                        if showTasks && linked.count < meeting.actions.count {
                            Button("Review tasks…", systemImage: "checklist") { editor = .review }
                                .buttonStyle(.plain).foregroundStyle(.brand)
                        }
                    }
                    if let issue { MeetingIssue(text: issue) }
                    ForEach(meeting.actions) { item in
                        MeetingActionRow(action: item, task: item.taskID.flatMap { tasks[$0] },
                                         used: linked, link: { relink(item, to: $0) }, unlink: { unlink = item })
                    }
                }
            }
            if let links = meeting.preparation {
                MeetingPrepContext(note: note, links: links, select: select, addAction: { editor = .add })
            }
            if let agenda = MeetingPrepAgenda(meeting) { agenda }
            else if !meeting.agenda.isEmpty { part("Agenda", symbol: "list.bullet", text: meeting.agenda) }
            if !meeting.discussion.isEmpty { part("Discussion", symbol: "text.alignleft", text: meeting.discussion) }
            if meeting.agenda.isEmpty && meeting.discussion.isEmpty && meeting.decisions.isEmpty && meeting.actions.isEmpty {
                Text("Edit this meeting to add an agenda, decisions or follow-up tasks.").foregroundStyle(.mutedInk)
            }
        }
        .sheet(item: $editor) { mode in
            MeetingEditor(draft: MeetingDraft(note: note), tab: .actions, reviewing: mode == .review)
        }
        .confirmationDialog("Remove this action’s task link?",
                            isPresented: Binding(get: { unlink != nil }, set: { if !$0 { unlink = nil } }),
                            titleVisibility: .visible, presenting: unlink) { value in
            Button("Remove link", role: .destructive) { relink(value, to: nil) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The action stays in this note. Any existing task stays in Tasks.")
        }
    }

    private func reading(_ text: String) -> some View {
        ReadingView(text: text, resolve: { title in
            index?.resolve(title: title).flatMap { $0 == note.id ? nil : $0 }
        }, select: { id in
            if let select { select(id) } else { model.go(.library, id: id) }
        })
    }

    private func part(_ label: String, symbol: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(label, systemImage: symbol).font(.system(size: 14, weight: .semibold))
            reading(text)
        }
    }

    private func relink(_ action: MeetingAction, to task: WorkItem?) {
        do {
            try MeetingService(database: model.db).link(action.id, in: note, to: task)
            model.reload()
            issue = nil
            model.toast(task == nil ? "Task link removed" : "Task linked")
        } catch {
            model.reload()
            issue = error.localizedDescription
        }
    }
}

private struct MeetingActionRow: View {
    @EnvironmentObject private var model: Workspace
    let action: MeetingAction
    let task: WorkItem?
    let used: Set<UUID>
    let link: (WorkItem) -> Void
    let unlink: () -> Void
    @State private var choosing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let task {
                    Button { model.toggle(task) } label: {
                        Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 16)).foregroundStyle(task.isDone ? .good : .brand)
                    }.buttonStyle(.plain).help(task.isDone ? "Reopen task" : "Complete task")
                        .accessibilityLabel((task.isDone ? "Reopen " : "Complete ") + task.title)
                    Button { model.editTask(task) } label: {
                        Text(task.title).fontWeight(.medium).lineLimit(2).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(.brand).help("Open " + task.title)
                } else {
                    Image(systemName: "circle.dashed").foregroundStyle(.mutedInk)
                    Text(action.title).fontWeight(.medium).frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                if model.enabled(.tasks) {
                    Menu {
                        Button(action.taskID == nil ? "Link existing task…" : "Choose replacement…", systemImage: "link") {
                            choosing = true
                        }
                        if action.taskID != nil {
                            Button("Remove link…", systemImage: "minus.circle", role: .destructive, action: unlink)
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.system(size: 15))
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("Manage task for \(action.title)")
                }
            }
            if let task {
                let project = task.projectID.flatMap { model.item(Project.self, id: $0) }
                TagFlow {
                    if !action.owner.isEmpty { InfoTag(action.owner, symbol: "person", color: .iris, dense: true) }
                    if let project { InfoTag(project.name, symbol: "folder", color: .project(project.tint), dense: true) }
                    if task.isDone {
                        InfoTag("Done", symbol: "checkmark", color: .good, dense: true)
                    } else {
                        InfoTag(task.day?.formatted(date: .abbreviated, time: .omitted) ?? "Inbox",
                                symbol: task.day == nil ? "tray" : "calendar", color: .mutedInk, dense: true)
                    }
                    if let deadline = task.deadline {
                        InfoTag("Due " + deadline.formatted(date: .abbreviated, time: .omitted),
                                symbol: "flag", color: !task.isDone && deadline < Calendar.current.startOfDay(for: model.now) ? .coral : .tide, dense: true)
                    }
                }
                if task.title != action.title || task.deadline != action.deadline {
                    DisclosureGroup("Original commitment") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(action.title).textSelection(.enabled)
                            MeetingActionTags(action: action)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 5)
                    }.font(.system(size: 12)).foregroundStyle(.mutedInk)
                }
            } else {
                MeetingActionTags(action: action)
                if model.enabled(.tasks) && action.taskID != nil {
                    ViewThatFits(in: .horizontal) {
                        HStack { missing; repair }
                        VStack(alignment: .leading, spacing: 5) { missing; repair }
                    }
                } else if model.enabled(.tasks) {
                    Button("Link existing task…", systemImage: "link") { choosing = true }
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.brand)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.line))
        .popover(isPresented: $choosing) {
            MeetingTaskChooser(excluding: used, selected: nil) { item in
                choosing = false
                link(item)
            }
        }
    }

    private var missing: some View {
        InfoTag("Task unavailable", symbol: "exclamationmark.triangle", color: .amber, dense: true).fixedSize()
    }
    private var repair: some View {
        HStack(spacing: 12) {
            Button("Replace…") { choosing = true }
            Button("Remove link", action: unlink)
        }.buttonStyle(.plain).foregroundStyle(.brand).font(.system(size: 12)).fixedSize()
    }
}
