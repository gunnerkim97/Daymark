import SwiftUI
import DaymarkCore

struct PeopleLinkPicker: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let person: PersonRecord
    let followUp: PersonRecord.FollowUp?
    @State private var notes = false
    @State private var query = ""
    @State private var message = ""
    @State private var limit = 50
    @State private var selectedTask: WorkItem?
    @State private var selectedNote: Note?
    @FocusState private var focused: Bool
    private var useNotes: Bool {
        followUp == nil && model.enabled(.library) && (notes || !model.enabled(.tasks))
    }
    private var duplicates: Bool {
        guard let followUp, followUp.taskID == nil, followUp.resolvedAt == nil, model.enabled(.tasks) else { return false }
        return model.tasks.contains { PeopleService.matches($0, title: followUp.title) }
    }

    var body: some View {
        let match = duplicates
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(followUp == nil ? "Add a link" : "Link a task").font(.title3.weight(.semibold))
                Spacer()
                if followUp == nil && model.enabled(.tasks) && model.enabled(.library) {
                    Picker("Record type", selection: $notes) {
                        Text("Tasks").tag(false)
                        Text("Library").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                        .onChange(of: notes) { query = ""; clearSelection() }
                }
            }
            Label(followUp?.title ?? person.name, systemImage: followUp == nil ? "person" : "checklist")
                .foregroundStyle(.mutedInk).lineLimit(2)
            if match {
                Label("An open task already has this title. Reuse a task below or create a separate Inbox task.",
                      systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true).foregroundStyle(.amber).font(.callout)
            }
            TextField(useNotes ? "Find a note by title" : "Find a task by title", text: $query)
                .focused($focused).onChange(of: query) { clearSelection() }
            PageScroll {
                if useNotes { noteRows }
                else if model.enabled(.tasks) { taskRows }
            }.frame(height: 235)
            if !message.isEmpty { Text(message).font(.callout).foregroundStyle(.coral) }
            Divider()
            HStack {
                if match {
                    Button("Create separate task") { create() }
                        .help("Copy just the follow-up title and due date into a new task")
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save link") { attach() }.keyboardShortcut(.defaultAction)
                    .disabled(useNotes ? selectedNote == nil : selectedTask == nil)
            }
        }.padding(20).frame(width: 510).onAppear { focused = true }
    }

    private var taskRows: some View {
        let existing = person.relatedTasks
        let list = model.tasks.filter { item in
            !existing.contains(item.id) && (query.isEmpty || item.title.localizedStandardContains(query))
        }
        let same = Set(followUp.map { entry in
            list.filter { PeopleService.matches($0, title: entry.title) }.map(\.id)
        } ?? [])
        let sorted = list.filter { same.contains($0.id) } +
            list.filter { !same.contains($0.id) && !$0.isDone } + list.filter(\.isDone)
        return LazyVStack(spacing: 5) {
            ForEach(sorted.prefix(limit)) { item in
                let project = model.enabled(.projects) ? item.projectID.flatMap { model.item(Project.self, id: $0) } : nil
                let day = item.day.map { $0.formatted(.dateTime.month(.abbreviated).day()) } ?? "Inbox"
                row(item.title, selected: item.id == selectedTask?.id,
                    subtitle: project?.name, label: item.isDone ? "Done" : day, id: item.id,
                    same: same.contains(item.id)) { selectedTask = item }
            }
            end(sorted.count)
        }.padding(1)
    }

    private var noteRows: some View {
        let existing = Set(person.noteIDs)
        let list = model.items(Note.self).filter { !existing.contains($0.id) && (query.isEmpty || $0.title.localizedStandardContains(query)) }
        return LazyVStack(spacing: 5) {
            ForEach(list.prefix(limit)) { item in
                row(item.title, selected: item.id == selectedNote?.id,
                    subtitle: item.meeting == nil ? nil : "Meeting", label: item.createdAt.formatted(.dateTime.month(.abbreviated).day().year()), id: item.id) {
                    selectedNote = item
                }
            }
            end(list.count)
        }.padding(1)
    }

    @ViewBuilder private func end(_ count: Int) -> some View {
        if count > limit { Button("Show more") { limit += 50 } }
        if count == 0 {
            Text("No matches. Records already linked here are hidden.").font(.callout).foregroundStyle(.mutedInk)
                .frame(maxWidth: .infinity).padding(.top, 36)
        }
    }

    private func row(_ title: String, selected: Bool, subtitle: String?, label: String, id: UUID,
                     same: Bool = false, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            HStack(spacing: 10) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.brand : .mutedInk)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).fontWeight(.medium).lineLimit(2).multilineTextAlignment(.leading)
                    TagFlow {
                        if same { InfoTag("Same title", color: .amber, dense: true) }
                        if let subtitle { InfoTag(subtitle, symbol: useNotes ? "book" : "folder", color: .tide, dense: true) }
                        InfoTag(label, color: .mutedInk, dense: true)
                        Text(id.uuidString.prefix(6)).font(.system(.caption, design: .monospaced)).foregroundStyle(.mutedInk)
                    }
                }
                Spacer(minLength: 0)
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(selected ? Color.brand.opacity(0.09) : .paper, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(title).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func clearSelection() {
        selectedTask = nil
        selectedNote = nil
        limit = 50
        message = ""
    }

    private func create() {
        guard let followUp, model.enabled(.tasks), duplicates else { return }
        do {
            try model.changePeople("Task added to Inbox") {
                try $0.makeTask(for: followUp.id, in: person, allowDuplicate: true)
            }
            dismiss()
        } catch { message = error.localizedDescription }
    }

    private func attach() {
        var next = person
        if useNotes, let selectedNote {
            next.noteIDs.append(selectedNote.id)
        } else if !useNotes, model.enabled(.tasks), let selectedTask {
            if let followUp, let index = next.followUps.firstIndex(where: { $0.id == followUp.id }) {
                next.followUps[index].taskID = selectedTask.id
            } else { next.taskIDs.append(selectedTask.id) }
        } else { return }
        do {
            try model.commitPerson(next, replacing: person, message: "Link saved", task: selectedTask, note: selectedNote)
            dismiss()
        } catch { message = error.localizedDescription }
    }
}
