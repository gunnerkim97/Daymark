import SwiftUI

struct PocketNoteEditor: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Field?
    private enum Field { case title, body }
    private let initial: Note
    private let isNew: Bool
    @State private var draft: Note
    @State private var tags: String
    @State private var website: String
    @State private var discard = false
    @State private var failure: String?

    init(note: Note, isNew: Bool) {
        initial = note
        self.isNew = isNew
        _draft = State(initialValue: note)
        _tags = State(initialValue: note.tags.joined(separator: ", "))
        _website = State(initialValue: note.sourceURL ?? "")
    }

    private var changed: Bool {
        draft != initial || tags != initial.tags.joined(separator: ", ") || website != (initial.sourceURL ?? "")
    }

    private var trimmedSource: String { website.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var badWebsite: Bool {
        !trimmedSource.isEmpty && trimmedSource != initial.sourceURL && LibraryDocuments.website(trimmedSource) == nil
    }

    private var canSave: Bool {
        initial.pocketEditable && (changed || isNew) && !badWebsite &&
            !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Group {
                if initial.pocketEditable {
                    form
                } else {
                    ContentUnavailableView("Read-only note", systemImage: "lock",
                                           description: Text("Open this note on your Mac to edit its history."))
                }
            }
            .navigationTitle(isNew ? "New note" : "Edit note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if changed { discard = true } else { dismiss() } }
                        .confirmationDialog("Discard your changes?", isPresented: $discard, titleVisibility: .visible) {
                            Button("Discard changes", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(!canSave).keyboardShortcut("s", modifiers: .command)
                }
            }
            .alert("Couldn’t save note", isPresented: .init(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("Keep editing", role: .cancel) {}
                if !isNew { Button("Save a copy") { save(copy: true) } }
            } message: {
                Text(failure ?? "")
            }
        }
        .interactiveDismissDisabled(changed)
    }

    private var form: some View {
        Form {
            Section {
                TextField("Note title", text: $draft.title)
                    .font(.title3.weight(.semibold))
                    .focused($focus, equals: .title)
                    .submitLabel(.next).onSubmit { focus = .body }
                TextEditor(text: $draft.body)
                    .focused($focus, equals: .body)
                    .frame(minHeight: 190)
                    .accessibilityLabel("Note text")
                    .overlay(alignment: .topLeading) {
                        if draft.body.isEmpty {
                            Text("Write a thought…").foregroundStyle(.tertiary)
                                .padding(.horizontal, 5).padding(.vertical, 8)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
            } footer: {
                Text("Type [[Note title]] to reference a unique title. Use Link notes to follow a note through renames.")
            }
            Section("Organize") {
                Label {
                    TextField("Tags separated by commas", text: $tags, axis: .vertical)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } icon: { Image(systemName: "tag") }
                Label {
                    TextField("Source website", text: $website)
                        .keyboardType(.URL).textContentType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } icon: { Image(systemName: "globe") }
                if badWebsite {
                    Text("Enter a full HTTP or HTTPS address without sign-in details.")
                        .font(.footnote).foregroundStyle(.red)
                }
            }
            Section("Connections") {
                NavigationLink {
                    PocketTaskPicker(selection: $draft.taskID)
                } label: {
                    Label {
                        if let id = draft.taskID {
                            Text(store.tasks.first { $0.id == id }?.title ?? "Unavailable task").lineLimit(2)
                        } else { Text("Link a task") }
                    } icon: { Image(systemName: "checklist") }
                }
                NavigationLink {
                    PocketLinksPicker(noteID: draft.id, links: $draft.links)
                } label: {
                    LabeledContent {
                        Text(draft.links.count, format: .number).monospacedDigit()
                    } label: { Label("Link notes", systemImage: "link") }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .task { if isNew && draft.title.isEmpty { focus = .title } }
    }

    private func save(copy: Bool = false) {
        guard canSave else { return }
        var note = draft
        note.title = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if tags != initial.tags.joined(separator: ", ") { note.tags = LibraryDocuments.tags(tags) }
        if website != (initial.sourceURL ?? "") { note.sourceURL = trimmedSource.isEmpty ? nil : trimmedSource }
        if copy {
            note.id = UUID()
            note.createdAt = Date()
            note.title += " (copy)"
        }
        if let task = note.taskID, task != initial.taskID, !store.tasks.contains(where: { $0.id == task }) {
            failure = "The selected task is no longer available. Choose another task or remove the link."
            return
        }
        // Keep existing links to notes that have not synced yet. Only a
        // deliberate removal in the link picker should discard such a link.
        var seen = Set([note.id])
        note.links = note.links.filter { seen.insert($0).inserted }
        note.discardAbsentChoices()
        do {
            try store.saveNote(note, replacing: isNew || copy ? nil : initial)
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}

private struct PocketTaskPicker: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: UUID?
    @State private var query = ""

    var body: some View {
        List {
            Button { selection = nil; dismiss() } label: {
                HStack {
                    Text("No linked task")
                    Spacer()
                    if selection == nil { Image(systemName: "checkmark") }
                }
            }
            let matches = store.tasks.filter { query.isEmpty || $0.title.localizedStandardContains(query) }
            if matches.isEmpty {
                Text(store.tasks.isEmpty ? "No tasks yet." : "No matching tasks.").foregroundStyle(.secondary)
            }
            ForEach(matches) { item in
                Button { selection = item.id; dismiss() } label: {
                    HStack {
                        Label(item.title, systemImage: item.isDone ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(.primary)
                        Spacer()
                        if selection == item.id { Image(systemName: "checkmark") }
                    }
                }
                .accessibilityAddTraits(selection == item.id ? .isSelected : [])
            }
        }
        .navigationTitle("Link a task")
        .searchable(text: $query, prompt: "Search tasks")
    }
}

private struct PocketLinksPicker: View {
    @EnvironmentObject private var store: PocketStore
    let noteID: UUID
    @Binding var links: [UUID]
    @State private var query = ""

    var body: some View {
        let all = store.notes.filter { $0.id != noteID }
        let selected = Set(links)
        let missing = selected.subtracting(all.map(\.id)).sorted { $0.uuidString < $1.uuidString }
        let matches = all.filter { query.isEmpty || $0.title.localizedStandardContains(query) }
        List {
            if !missing.isEmpty && query.isEmpty {
                Section {
                    ForEach(missing, id: \.self) { id in
                        Button("Remove link to \(id.uuidString.prefix(8))", role: .destructive) {
                            links.removeAll { $0 == id }
                        }
                    }
                } footer: { Text("These notes aren’t on this device. Keep their links if you expect them to sync.") }
            }
            if matches.isEmpty {
                Text(all.isEmpty ? "No other notes yet." : "No matching notes.").foregroundStyle(.secondary)
            } else {
                Section("Linked \(selected.count)") {
                    ForEach(matches) { note in
                        Button {
                            if selected.contains(note.id) { links.removeAll { $0 == note.id } }
                            else { links.append(note.id) }
                        } label: {
                            HStack {
                                Image(systemName: selected.contains(note.id) ? "checkmark.circle.fill" : "circle")
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(note.title).foregroundStyle(.primary)
                                    if !note.body.isEmpty {
                                        Text(LibraryIndex.snippet(note.body, length: 80))
                                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                            }
                        }
                        .accessibilityAddTraits(selected.contains(note.id) ? .isSelected : [])
                    }
                }
            }
        }
        .navigationTitle("Link notes")
        .searchable(text: $query, prompt: "Search by title")
    }
}
