import SwiftUI
import DaymarkCore

struct LibraryDraft: Identifiable {
    let original: Note?
    let content: Note
    var id: UUID { content.id }

    init(prefilled: Note) {
        self.original = nil
        self.content = prefilled
    }

    init(_ original: Note? = nil, linking id: UUID? = nil) {
        self.original = original
        var note = original ?? Note(title: "")
        if let id { note.links = [id] }
        self.content = note
    }
}

struct LibraryEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var note: Note
    @State private var source: String
    @State private var pendingTag = ""
    @State private var linking = false
    @State private var choosingTask = false
    @State private var confirmDiscard = false
    @State private var error: String?
    @FocusState private var focus: Field?
    private enum Field { case title, body }
    private let draft: LibraryDraft
    private let saved: (UUID) -> Void

    init(_ draft: LibraryDraft, saved: @escaping (UUID) -> Void) {
        self.draft = draft
        self.saved = saved
        _note = State(initialValue: draft.content)
        _source = State(initialValue: draft.content.sourceURL ?? "")
    }

    private var changed: Bool {
        note != draft.content || !pendingTag.isEmpty
            || source != (draft.content.sourceURL ?? "")
    }
    private var url: String { source.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var invalidURL: Bool {
        !url.isEmpty && url != draft.original?.sourceURL && LibraryDocuments.website(url) == nil
    }
    private var invalid: Bool {
        note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || invalidURL
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(draft.original == nil ? "New note" : "Edit note").font(.system(size: 17, weight: .semibold))
                Spacer()
                Text(note.origin).lineLimit(1).font(.system(size: 12)).foregroundStyle(.mutedInk)
            }

            VStack(alignment: .leading, spacing: 12) {
                TextField("Title", text: $note.title)
                    .font(.system(size: 21, weight: .semibold)).textFieldStyle(.plain)
                    .focused($focus, equals: .title)
                    .onSubmit { focus = .body }
                Divider()
                ZStack(alignment: .topLeading) {
                    if note.body.isEmpty {
                        Text("Write a thought, paste research or reference [[another note]].")
                            .foregroundStyle(.mutedInk).padding(.top, 1).allowsHitTesting(false)
                    }
                    TextEditor(text: $note.body)
                        .font(.system(size: 14)).lineSpacing(3)
                        .scrollContentBackground(.hidden).padding(.horizontal, -5)
                        .accessibilityLabel("Note text").focused($focus, equals: .body)
                }.frame(height: 205)
            }.panel(padding: 16)

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 11) {
                GridRow {
                    Label("Source", systemImage: "globe").foregroundStyle(.mutedInk)
                    TextField("https://…", text: $source)
                        .accessibilityLabel("Source URL")
                }
                if invalidURL {
                    GridRow {
                        Color.clear.frame(width: 1, height: 1)
                        Text("Use a full HTTP or HTTPS address.").font(.caption).foregroundStyle(.coral)
                    }
                }
                GridRow {
                    Label("Tags", systemImage: "tag").foregroundStyle(.mutedInk)
                    TagInput(tags: $note.tags, pending: $pendingTag, candidates: model.items(Note.self).flatMap(\.tags))
                }
                GridRow {
                    Label("Links", systemImage: "link").foregroundStyle(.mutedInk)
                    HStack(spacing: 8) {
                        Button(note.links.isEmpty ? "Link notes…" : "\(note.links.count) selected…") { linking = true }
                            .popover(isPresented: $linking, arrowEdge: .bottom) {
                                LibraryNotePicker(current: note.id, selection: $note.links)
                            }
                        if model.enabled(.tasks) {
                            if let id = note.taskID {
                                Button { choosingTask = true } label: {
                                    Label(model.item(WorkItem.self, id: id)?.title ?? "Missing task",
                                          systemImage: "checkmark.circle").lineLimit(1)
                                }
                                IconButton("Unlink task", "xmark.circle") { note.taskID = nil }
                            } else {
                                Button("Attach a task…") { choosingTask = true }
                            }
                        }
                    }
                    .popover(isPresented: $choosingTask, arrowEdge: .bottom) {
                        LibraryTaskPicker(selection: $note.taskID)
                    }
                }
            }

            if let error {
                HStack {
                    Text(error).foregroundStyle(.coral).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if draft.original != nil {
                        Button("Save a copy") { save(copy: true) }.disabled(invalid)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") {
                    if changed { confirmDiscard = true } else { dismiss() }
                }
                .keyboardShortcut(.cancelAction)
                Button("Save note") { save() }
                    .disabled(invalid)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("s", modifiers: .command)
                    .help("Save note (⌘S)")
            }
        }
        .frame(width: 536).padding(24).foregroundStyle(.ink)
        .onAppear { focus = draft.original == nil ? .title : .body }
        .interactiveDismissDisabled(changed)
        .confirmationDialog("Discard your unsaved changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) { }
        }
    }

    private func save(copy: Bool = false) {
        guard !invalid else { return }
        var updated = note
        updated.tags = TagInput.includingDraft(note.tags, pendingTag)
        updated.sourceURL = url.isEmpty ? nil : url
        if copy {
            updated.id = UUID()
            updated.createdAt = Date()
            updated.title += " (copy)"
            if let id = updated.taskID, model.item(WorkItem.self, id: id) == nil { updated.taskID = nil }
        }
        do {
            try LibraryDocuments.save(updated, replacing: copy ? nil : draft.original, in: model.db)
            model.reload()
            dismiss()
            saved(updated.id)
        } catch {
            self.error = error.localizedDescription
            model.reload()
        }
    }
}

struct LibraryNotePicker: View {
    @EnvironmentObject private var model: Workspace
    let current: UUID
    @Binding var selection: [UUID]
    var limit: Int = .max
    @State private var query = ""

    var body: some View {
        let candidates = model.items(Note.self).filter { $0.id != current }
        let records = LibraryIndex(notes: candidates).search(query, limit: candidates.count)
        VStack(alignment: .leading, spacing: 10) {
            Text("Linked notes").font(.headline)
            TextField("Find a note or #tag", text: $query)
            if records.isEmpty {
                EmptyPanel("No notes found", symbol: "doc.text", message: "Create another note to link it here.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(records) { record in
                            Toggle(isOn: Binding(get: { selection.contains(record.id) }, set: { selected in
                                if selected { selection.append(record.id) }
                                else { selection.removeAll { $0 == record.id } }
                            })) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(record.title).lineLimit(1)
                                    Text(LibraryIndex.snippet(record.body, length: 70)).font(.caption)
                                        .lineLimit(1).foregroundStyle(.mutedInk)
                                }
                            }
                            .toggleStyle(.checkbox).padding(.vertical, 4)
                            .disabled(selection.count >= limit && !selection.contains(record.id))
                        }
                    }
                }
            }
        }.padding(16).frame(width: 330, height: 290)
    }
}

struct LibraryTaskPicker: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: Workspace
    @Binding var selection: UUID?
    @State private var query = ""

    var body: some View {
        let tasks = model.items(WorkItem.self)
            .filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
            .sorted(by: WorkItem.plannedOrder)
        VStack(alignment: .leading, spacing: 12) {
            TextField("Find a task", text: $query)
            if tasks.isEmpty {
                EmptyPanel("No tasks found", symbol: "checkmark.circle", message: "You can create a task after saving the note.")
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(tasks) { task in
                        Button {
                            selection = task.id
                            dismiss()
                        } label: {
                            HStack {
                                Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(task.isDone ? Color.good : .mutedInk)
                                Text(task.title).lineLimit(1)
                                Spacer()
                                if task.id == selection { Image(systemName: "checkmark").foregroundStyle(.brand) }
                            }.padding(.vertical, 6).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.padding(16).frame(width: 320, height: 262)
    }
}

struct LibraryTaskSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let note: Note
    @State private var title: String
    @State private var error: String?

    init(_ note: Note) {
        self.note = note
        _title = State(initialValue: note.title)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Make a task").font(.system(size: 17, weight: .semibold))
            TextField("Task name", text: $title).controlSize(.large)
            Label(note.title, systemImage: "link").lineLimit(2).foregroundStyle(.mutedInk)
            Text("The new task will appear in your inbox with a link to this note.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create task") {
                    do {
                        _ = try LibraryDocuments.createTask(for: note, title: title, in: model.db)
                        model.reload()
                        model.toast("Task added to Inbox")
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                        model.reload()
                    }
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.frame(width: 380).padding(24)
    }
}
