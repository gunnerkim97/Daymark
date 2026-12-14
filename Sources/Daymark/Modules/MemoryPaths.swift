import SwiftUI
import DaymarkCore

/// A Library sheet. All exploration is transient, including the context selection.
struct MemoryPaths: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var start: UUID?
    @State private var end: UUID?
    @State private var suggestions: Bool
    @State private var snapshot: Snapshot?
    @State private var proposal: Proposal?
    private let selection: ((UUID) -> Void)?

    init(startID: UUID? = nil, destinationID: UUID? = nil, includeSuggestions: Bool = false,
         open: ((UUID) -> Void)? = nil) {
        _start = State(initialValue: startID)
        _end = State(initialValue: destinationID)
        _suggestions = State(initialValue: includeSuggestions)
        selection = open
    }

    private struct Proposal: Identifiable {
        let id = UUID()
        let notes: [UUID]
    }

    private struct Snapshot: Sendable {
        let id = UUID()
        let index: MemoryPathIndex
        let notes: [Note]
        let tasks: [WorkItem]
    }

    private struct Revision: Equatable {
        let number: Int
        let tasks: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "point.topleft.down.curvedto.point.bottomright.up").foregroundStyle(.tide)
                    .font(.system(size: 17, weight: .medium))
                Text("Note paths").font(.system(size: 19, weight: .semibold)).tracking(-0.3)
                Spacer()
                if let snapshot, snapshot.notes.count > 1 {
                    Toggle("Include suggestions", isOn: $suggestions)
                        .help("Look for shared tags and tasks only when links cannot connect two notes.")
                }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let snapshot {
                if snapshot.notes.isEmpty {
                    EmptyPanel("Start with a note", symbol: "doc.text",
                               message: "Create two notes and link one to the other to explore their connection.")
                } else {
                    endpoints(snapshot.index.library)
                    if let start, snapshot.index.library.note(start) != nil {
                        MemoryPathResults(index: snapshot.index, start: start, end: $end,
                                          suggestions: suggestions, open: open,
                                          compose: { proposal = Proposal(notes: $0) })
                            .id(snapshot.id)
                    } else {
                        EmptyPanel("Choose a starting note", symbol: "doc.text.magnifyingglass",
                                   message: "The previous note is unavailable. Choose another starting note above.")
                    }
                }
            } else {
                ProgressView("Reading links…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.padding(20).frame(width: 564, height: 490)
            .background(.canvas).foregroundStyle(.ink)
            .task(id: Revision(number: model.revision, tasks: model.enabled(.tasks))) { await rebuild() }
            // Keep the draft alive while another client edits a record and
            // the result view refreshes below it.
            .sheet(item: $proposal) { request in
                AgentComposer(draft: AgentRequest(
                    prompt: "What do these notes have in common? Cite each note by title, distinguish direct evidence from inference and identify any missing evidence.",
                    role: .researcher, noteIDs: request.notes
                ))
            }
    }

    private func endpoints(_ library: LibraryIndex) -> some View {
        HStack(spacing: 8) {
            MemoryPathSelector(first: true, library: library, selected: start, other: end) { id in
                start = id
                if end == id { end = nil }
            }
            IconButton("Reverse path", "arrow.left.arrow.right") {
                let old = start
                start = end
                end = old
            }.disabled(end.flatMap(library.note) == nil || start.flatMap(library.note) == nil)
            MemoryPathSelector(first: false, library: library, selected: end, other: start) { end = $0 }
        }
    }

    private func rebuild() async {
        let notes = model.items(Note.self)
        let tasks = model.enabled(.tasks) ? model.tasks : []
        if let snapshot, snapshot.notes == notes, snapshot.tasks == tasks { return }
        let built = await Task.detached(priority: .userInitiated) {
            let library = LibraryIndex(notes: notes)
            return Snapshot(index: MemoryPathIndex(library: library, tasks: tasks), notes: notes, tasks: tasks)
        }.value
        guard !Task.isCancelled else { return }
        if start == nil { start = built.index.library.notes.first?.id }
        snapshot = built
    }

    private func open(_ id: UUID) {
        guard model.enabled(.library), model.item(Note.self, id: id) != nil else { return }
        dismiss()
        if let selection { selection(id) }
        else { model.go(.library, id: id) }
    }
}

private struct MemoryPathSelector: View {
    let first: Bool
    let library: LibraryIndex
    let selected: UUID?
    let other: UUID?
    let select: (UUID) -> Void
    @State private var showing = false

    var body: some View {
        let note = selected.flatMap(library.note)
        let label = first ? "From" : "To"
        let text = note?.title ?? (selected == nil ? "Choose a note" : "Unavailable")
        Button { showing = true } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                    Text(text).font(.system(size: 14, weight: .medium)).lineLimit(1)
                        .foregroundStyle(note == nil ? Color.brand : .ink)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.mutedInk)
            }.padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 56)
                .background(.paper, in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(showing ? Color.brand : .line))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(label + " " + text)
            .keyboardShortcut("f", modifiers: first ? [.command, .shift] : [.command])
            .help(text + (first ? "\nChange start (⇧⌘F)" : "\nChange destination (⌘F)"))
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                MemoryPathPicker(library: library, excluded: other, chosen: selected) { id in
                    select(id)
                    showing = false
                }
            }
    }
}

private struct MemoryPathPicker: View {
    @Environment(\.dismiss) private var dismiss
    let library: LibraryIndex
    let excluded: UUID?
    let chosen: UUID?
    let select: (UUID) -> Void
    @State private var query = ""
    @State private var matches: [Note] = []
    @State private var cursor = 0
    @State private var loading = true
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.mutedInk)
                TextField("Search notes or #tag", text: $query)
                    .textFieldStyle(.plain).focused($focused)
                    .onChange(of: query) { loading = true; cursor = 0 }
                    .onSubmit { if !loading, matches.indices.contains(cursor) { select(matches[cursor].id) } }
                    .onKeyPress(.upArrow) { cursor = max(0, cursor - 1); return .handled }
                    .onKeyPress(.downArrow) { cursor = min(max(0, matches.count - 1), cursor + 1); return .handled }
                    .onExitCommand { dismiss() }
            }.padding(5)
            Divider()
            if loading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if matches.isEmpty {
                EmptyPanel("No other notes", symbol: "magnifyingglass",
                           message: "Try a different search or add another note to your Library.")
            } else {
                ScrollViewReader { scroller in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(Array(matches.enumerated()), id: \.element.id) { offset, note in
                                row(note, offset: offset).id(offset)
                            }
                            if matches.count == 40 {
                                Text("Showing 40 results. Type to narrow the list.")
                                    .font(.system(size: 12)).foregroundStyle(.mutedInk).padding(5)
                            }
                        }
                    }.onChange(of: cursor) { scroller.scrollTo(cursor) }
                }
            }
        }.padding(12).frame(width: 364, height: 315)
            .onAppear { focused = true }
            .task(id: query) { await filter() }
    }

    private func row(_ note: Note, offset: Int) -> some View {
        Button { select(note.id) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(note.title).fontWeight(.medium).lineLimit(1)
                    Spacer(minLength: 2)
                    if chosen == note.id { Image(systemName: "checkmark").foregroundStyle(.brand) }
                }
                Text(LibraryIndex.snippet(note.body, length: 85)).lineLimit(1)
                    .font(.system(size: 12)).foregroundStyle(.mutedInk)
                HStack(spacing: 8) {
                    InfoTag(note.origin, color: .tide, dense: true)
                    Text(note.updatedAt, format: .dateTime.month().day().year()).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(note.id.uuidString.prefix(6)).monospaced()
                }.font(.system(size: 11.5)).foregroundStyle(.mutedInk)
            }.padding(9).frame(maxWidth: .infinity, alignment: .leading)
                .background(cursor == offset ? Color.brand.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(cursor == offset ? .isSelected : [])
    }

    private func filter() async {
        let term = query
        let worker = Task.detached(priority: .userInitiated) { [library, excluded] in
            Array(library.search(term, limit: 41).filter { $0.id != excluded }.prefix(40))
        }
        let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
        guard !Task.isCancelled else { return }
        matches = result
        loading = false
    }
}
