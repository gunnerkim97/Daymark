import SwiftUI

struct PocketNoteDetail: View {
    @EnvironmentObject private var store: PocketStore
    let id: UUID
    @State private var catalog: PocketCatalog?
    @State private var edit: Note?
    @State private var linkedDraft: Note?
    @State private var linkedTask: WorkItem?
    @State private var destination: UUID?
    @State private var source = false

    var body: some View {
        Group {
            if let note = store.notes.first(where: { $0.id == id }) {
                List {
                    header(note)
                    if source && !note.body.isEmpty {
                        PocketNoteSource(bodyText: note.body)
                    } else if let meeting = note.displayMeeting {
                        meetingSections(meeting)
                    } else if case let .tasks(groups, minutes) = note.displayDigest {
                        taskDigest(groups, minutes: minutes)
                    } else if !note.body.isEmpty {
                        Section {
                            PocketNoteReader(note: note, catalog: catalog, destination: $destination)
                        }
                    }
                    connections(note)
                }
                .navigationTitle(note.pocketKind)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        if note.pocketEditable {
                            Button("Edit") { edit = note }
                        }
                        Menu {
                            Button("New linked note", systemImage: "square.and.pencil") {
                                var child = Note(title: "")
                                child.links = [note.id]
                                linkedDraft = child
                            }
                            if !note.body.isEmpty {
                                Button(source ? "Show reader" : "Show Markdown", systemImage: "textformat") {
                                    source.toggle()
                                }
                            }
                        } label: {
                            Label("Note actions", systemImage: "ellipsis.circle")
                        }
                    }
                }
            } else {
                ContentUnavailableView("Note unavailable", systemImage: "doc.badge.ellipsis",
                                       description: Text("This note isn’t on this device."))
            }
        }
        .task(id: store.notes) {
            let current = await PocketCatalog.load(store.notes)
            if !Task.isCancelled { catalog = current }
        }
        .sheet(item: $edit) { PocketNoteEditor(note: $0, isNew: false) }
        .sheet(item: $linkedDraft) { PocketNoteEditor(note: $0, isNew: true) }
        .sheet(item: $linkedTask) { PocketTaskEditor(task: $0, isNew: false) }
        .navigationDestination(item: $destination) { PocketNoteDetail(id: $0) }
    }

    private func header(_ note: Note) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Text(note.title).font(.title2.weight(.bold)).textSelection(.enabled)
                    .accessibilityAddTraits(.isHeader)
                Label {
                    Text(note.updatedAt.formatted(date: .abbreviated, time: .shortened))
                } icon: {
                    Image(systemName: "clock")
                }
                .font(.subheadline).foregroundStyle(.secondary)
                if !note.tags.isEmpty {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(note.tags.indices, id: \.self) { index in
                                NavigationLink {
                                    PocketLibrary(tag: note.tags[index])
                                } label: {
                                    PocketTag(name: note.tags[index]).frame(minHeight: 44)
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint("Show notes with this tag")
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .padding(.vertical, 4)
            if note.origin != "Personal" && !note.origin.isEmpty {
                LabeledContent("Origin", value: note.origin)
            }
            if let url = LibraryDocuments.website(note.sourceURL) {
                Link(destination: url) {
                    Label(url.host ?? url.absoluteString, systemImage: "arrow.up.right.square")
                }
                .accessibilityHint("Open source website")
            }
            if let decision = note.decision {
                LabeledContent("Topic", value: decision.topic)
                LabeledContent("Revision", value: "\(decision.number)")
                if let date = decision.reviewOn {
                    LabeledContent("Review", value: date.formatted(date: .abbreviated, time: .omitted))
                }
            }
        } footer: {
            if !note.pocketEditable {
                Label("Edit this \(note.pocketKind.lowercased()) on your Mac.", systemImage: "lock")
            }
        }
    }

    @ViewBuilder private func connections(_ note: Note) -> some View {
        let ids = note.relatedTaskIDs
        if !ids.isEmpty {
            Section("Linked tasks") {
                ForEach(ids, id: \.self) { id in
                    if let task = store.tasks.first(where: { $0.id == id }) {
                        Button { linkedTask = task } label: {
                            Label {
                                Text(task.title).foregroundStyle(.primary).strikethrough(task.isDone)
                            } icon: {
                                Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(task.isDone ? Color.teal : .accentColor)
                            }
                        }
                        .accessibilityHint(task.isDone ? "Open completed task" : "Open task")
                    } else {
                        Label("Task unavailable", systemImage: "questionmark.circle").foregroundStyle(.secondary)
                    }
                }
            }
        }
        if let catalog {
            let index = catalog.index
            let related = index.related(to: id, includeSuggestions: false)
            let missing = index.unresolvedCount(for: id) + note.links.filter { index.note($0) == nil }.count
            if !related.isEmpty || missing > 0 {
                Section {
                    ForEach(related) { connection in
                        NavigationLink {
                            PocketNoteDetail(id: connection.id)
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(connection.title)
                                    Text(connection.reason).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName: "link") }
                        }
                    }
                } header: {
                    Text("Connections")
                } footer: {
                    if missing > 0 {
                        Text("\(missing) unresolved. A note may be missing or a title may match more than once.")
                    }
                }
            }
        }
    }

    @ViewBuilder private func meetingSections(_ meeting: MeetingRecord) -> some View {
        Section {
            LabeledContent("Meeting date", value: meeting.day.formatted(date: .long, time: .omitted))
        }
        if !meeting.agenda.isEmpty { Section("Agenda") { Text(meeting.agenda).textSelection(.enabled) } }
        if !meeting.discussion.isEmpty { Section("Discussion") { Text(meeting.discussion).textSelection(.enabled) } }
        if !meeting.decisions.isEmpty { Section("Decisions") { Text(meeting.decisions).textSelection(.enabled) } }
        if !meeting.actions.isEmpty {
            Section("Actions") {
                ForEach(meeting.actions) { action in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(action.title)
                        if !action.owner.isEmpty { Label(action.owner, systemImage: "person") }
                        if let due = action.deadline {
                            Label(due.formatted(date: .abbreviated, time: .omitted), systemImage: "calendar")
                        }
                    }
                    .textSelection(.enabled)
                }
            }
        }
    }

    @ViewBuilder private func taskDigest(_ groups: [NoteDigest.Group], minutes: Int?) -> some View {
        if let minutes {
            LabeledContent("Planned duration", value: ScheduleStyle.duration(minutes))
        }
        ForEach(groups.indices, id: \.self) { i in
            let group = groups[i]
            Section {
                if group.rows.isEmpty { Text(group.kind.empty).foregroundStyle(.secondary) }
                ForEach(group.rows, id: \.taskID) { row in
                    let task = store.tasks.first { $0.id == row.taskID }
                    Button { linkedTask = task } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(row.title).foregroundStyle(.primary)
                            HStack {
                                if let minute = row.minute { Text(ScheduleStyle.time(minute)) }
                                if let duration = row.duration { Text(ScheduleStyle.duration(duration)) }
                                if row.status == .overdue { Text("Overdue").foregroundStyle(.orange) }
                                if row.status == .dueToday { Text("Due today") }
                                if task == nil { Text("Task unavailable") }
                            }
                            .monospacedDigit().font(.caption)
                        }
                    }
                    .disabled(task == nil)
                }
            } header: {
                HStack {
                    Text(group.kind.title)
                    Spacer()
                    Text(group.count, format: .number).monospacedDigit()
                }
            } footer: {
                if group.count > group.rows.count { Text("First \(group.rows.count) tasks shown.") }
            }
        }
    }
}
