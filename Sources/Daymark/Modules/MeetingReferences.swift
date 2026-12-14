import SwiftUI
import DaymarkCore

struct MeetingReferences: View {
    @EnvironmentObject private var model: Workspace
    @Binding var draft: MeetingDraft
    @Binding var tag: String
    @State private var search = ""
    @State private var choosingTask = false

    private var notes: [Note] { model.items(Note.self).filter { $0.id != draft.id } }

    var body: some View {
        let all = notes
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Tags").fontWeight(.medium).frame(width: 100, alignment: .leading)
                TagInput(tags: $draft.tags, pending: $tag, candidates: all.flatMap(\.tags))
            }
            if model.enabled(.tasks) {
                HStack(spacing: 8) {
                    Text("Context task").fontWeight(.medium).frame(width: 100, alignment: .leading)
                    let task = draft.taskID.flatMap { model.item(WorkItem.self, id: $0) }
                    Button {
                        choosingTask = true
                    } label: {
                        Label(task?.title ?? (draft.taskID == nil ? "Choose a task…" : "Replace missing task…"),
                              systemImage: "link").lineLimit(1)
                    }.buttonStyle(.plain).foregroundStyle(.brand)
                        .popover(isPresented: $choosingTask) {
                            MeetingTaskChooser(excluding: [], selected: draft.taskID) { task in
                                draft.taskID = task.id
                                choosingTask = false
                            }
                        }
                    Spacer(minLength: 4)
                    if draft.taskID != nil { IconButton("Remove context task", "xmark") { draft.taskID = nil } }
                }.frame(height: 30)
            }
            if let links = draft.meeting.preparation {
                MeetingPrepLinkEditor(draft: $draft, links: links)
            }
            Divider()
            HStack {
                Text("Related notes").font(.system(size: 14, weight: .semibold))
                if !draft.links.isEmpty { InfoTag("\(draft.links.count)", color: .tide, dense: true) }
                Spacer()
                TextField("Find a note or tag", text: $search).frame(maxWidth: 220)
            }
            choices(all)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func choices(_ notes: [Note]) -> some View {
        let selected = Set(draft.links)
        let needle = search.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let matches = notes.filter { note in
            needle.isEmpty || note.title.localizedCaseInsensitiveContains(needle) ||
            note.tags.contains { $0.localizedCaseInsensitiveContains(needle) }
        }
        let sorted = matches.filter { selected.contains($0.id) } + matches.filter { !selected.contains($0.id) }
        let missing = selected.subtracting(notes.map(\.id))
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 5) {
                if !missing.isEmpty {
                    Button("Remove missing links (\(missing.count))") { draft.links.removeAll { missing.contains($0) } }
                }
                if sorted.isEmpty {
                    Text(notes.isEmpty ? "Other Library notes will appear here." : "No titles or tags match.")
                        .foregroundStyle(.mutedInk).padding(.vertical, 10)
                }
                ForEach(sorted.prefix(200)) { note in
                    Toggle(isOn: Binding(
                        get: { draft.links.contains(note.id) },
                        set: { if $0 { draft.links.append(note.id) } else { draft.links.removeAll { $0 == note.id } } }
                    )) {
                        HStack {
                            Text(note.title).lineLimit(1).help(note.title)
                            Spacer()
                            InfoTag(note.origin, color: .tide, dense: true).frame(maxWidth: 130, alignment: .trailing)
                        }
                    }.toggleStyle(.checkbox).padding(.horizontal, 10).padding(.vertical, 8)
                        .background(.paper, in: RoundedRectangle(cornerRadius: 8))
                }
                if sorted.count > 200 { Text("Narrow your search for more notes.").foregroundStyle(.mutedInk) }
            }
        }.scrollIndicators(.never)
    }
}

struct MeetingTaskChooser: View {
    @EnvironmentObject private var model: Workspace
    let excluding: Set<UUID>
    let selected: UUID?
    let choose: (WorkItem) -> Void
    @State private var search = ""
    @FocusState private var focused: Bool

    var body: some View {
        let projects = Dictionary(uniqueKeysWithValues: model.projects.map { ($0.id, $0) })
        let rows = model.tasks.lazy.filter {
            !excluding.contains($0.id) && (search.isEmpty || $0.title.localizedCaseInsensitiveContains(search))
        }.prefix(101)
        let entries = Array(rows)
        VStack(alignment: .leading, spacing: 9) {
            Text("Link an existing task").font(.headline)
            TextField("Find a task", text: $search).focused($focused)
                .onSubmit { if entries.count == 1, let only = entries.first { choose(only) } }
            if entries.isEmpty {
                EmptyPanel("No tasks found", symbol: "checkmark.circle", message: "Try a different name.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(entries.prefix(100)) { task in
                            Button { choose(task) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(task.isDone ? .good : .mutedInk)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(task.title).lineLimit(2).multilineTextAlignment(.leading)
                                        HStack {
                                            if let project = task.projectID.flatMap({ projects[$0] }) {
                                                InfoTag(project.name, color: .project(project.tint), dense: true)
                                            }
                                            Text(task.day?.formatted(date: .abbreviated, time: .omitted) ?? "Inbox")
                                                .font(.caption).foregroundStyle(.mutedInk).fixedSize()
                                        }
                                    }
                                    Spacer(minLength: 2)
                                    if selected == task.id { Image(systemName: "checkmark").foregroundStyle(.brand) }
                                }.padding(.vertical, 6).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        if entries.count > 100 { Text("Search for more tasks.").foregroundStyle(.mutedInk) }
                    }
                }
            }
        }.padding(16).frame(width: 325, height: 300).onAppear { focused = true }
    }
}
