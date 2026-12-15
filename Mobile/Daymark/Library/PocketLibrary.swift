import SwiftUI

extension Note {
    var pocketKind: String {
        if decision != nil { return "Decision" }
        if meeting != nil { return "Meeting" }
        if digest != nil { return "Digest" }
        return "Note"
    }

    var pocketEditable: Bool { decision == nil && meeting == nil && digest == nil }

    var pocketSymbol: String {
        if decision != nil { return "signpost.right" }
        if meeting != nil { return "person.2" }
        if digest != nil { return "newspaper" }
        if LibraryDocuments.website(sourceURL) != nil { return "link" }
        return "doc.text"
    }
}

struct PocketTag: View {
    let name: String
    var selected = false

    var body: some View {
        HStack(spacing: 4) {
            if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            Text("#" + name).lineLimit(1)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(selected ? Color.primary : Color.accentColor)
        .background(Color.accentColor.opacity(selected ? 0.21 : 0.09), in: Capsule())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Build the link index away from the UI. Typing in the search field reuses
/// the index, including the desktop's exact ranking and written links.
struct PocketCatalog: Sendable {
    let source: [Note]
    let index: LibraryIndex
    let tags: [String]

    static func load(_ notes: [Note]) async -> Self {
        var keys = Set<String>()
        var tags = [String]()
        for note in notes {
            for tag in note.tags {
                let key = LibraryIndex.key(tag)
                if !key.isEmpty, keys.insert(key).inserted { tags.append(tag) }
            }
        }
        return Self(source: notes, index: LibraryIndex(notes: notes), tags: tags)
    }

    func search(_ text: String, tag: String?) async -> [Note] {
        let notes = index.search(text, limit: .max)
        guard let tag else { return notes }
        let key = LibraryIndex.key(tag)
        return notes.filter { $0.tags.contains { LibraryIndex.key($0) == key } }
    }
}

struct PocketLibrary: View {
    @EnvironmentObject private var store: PocketStore
    @State private var catalog: PocketCatalog?
    @State private var query = ""
    @State private var tag: String?
    @State private var result: [Note]?
    @State private var draft: Note?

    init(tag: String? = nil) { _tag = State(initialValue: tag) }

    private struct Request: Equatable {
        let notes: [Note]
        let query: String
        let tag: String?
    }

    var body: some View {
        let request = Request(notes: store.notes, query: query, tag: tag)
        Group {
            if store.notes.isEmpty {
                ContentUnavailableView {
                    Label("Your library", systemImage: "books.vertical")
                } description: {
                    Text("Keep a thought, a source or the details behind a task.")
                } actions: {
                    Button("Write a note", action: compose).buttonStyle(.borderedProminent)
                }
            } else if let catalog, let result {
                listing(catalog, notes: result)
            } else {
                ProgressView("Opening library")
            }
        }
        .navigationTitle("Notes")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Search notes or #tags")
        .autocorrectionDisabled()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New note", systemImage: "square.and.pencil", action: compose)
                    .keyboardShortcut("n", modifiers: [.shift, .command])
            }
        }
        .sheet(item: $draft) { PocketNoteEditor(note: $0, isNew: true) }
        .task(id: request) {
            let snapshot: PocketCatalog
            if let catalog, catalog.source == request.notes {
                snapshot = catalog
            } else {
                snapshot = await PocketCatalog.load(request.notes)
            }
            guard !Task.isCancelled else { return }
            let matches = await snapshot.search(request.query, tag: request.tag)
            guard !Task.isCancelled else { return }
            catalog = snapshot
            result = matches
        }
    }

    private func compose() {
        var note = Note(title: "")
        if let tag { note.tags = [tag] }
        draft = note
    }

    private func listing(_ catalog: PocketCatalog, notes: [Note]) -> some View {
        List {
            if !catalog.tags.isEmpty || tag != nil {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 8) {
                        if let tag {
                            tagButton(tag)
                            Button("Clear tag") { self.tag = nil }.font(.footnote).padding(.horizontal, 4)
                        }
                        let selected = tag.map(LibraryIndex.key)
                        ForEach(catalog.tags.filter { LibraryIndex.key($0) != selected }, id: \.self) { tagButton($0) }
                    }
                    .padding(.horizontal, 18)
                }
                .id(tag)
                .scrollIndicators(.hidden)
                .buttonStyle(.borderless)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            if notes.isEmpty {
                ContentUnavailableView {
                    Label("No matching notes", systemImage: "magnifyingglass")
                } description: {
                    Text("Try another word or remove a filter.")
                } actions: {
                    Button("Clear filters") { query = ""; tag = nil }
                }
                .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(notes) { note in
                        NavigationLink {
                            PocketNoteDetail(id: note.id)
                        } label: {
                            PocketNoteRow(note: note, query: query, links: catalog.index.linkedCount(for: note.id))
                        }
                    }
                } header: {
                    HStack {
                        Text(query.isEmpty ? "Recently updated" : "Best matches")
                        Spacer()
                        Text(notes.count, format: .number).monospacedDigit()
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func tagButton(_ name: String) -> some View {
        Button { tag = tag == name ? nil : name } label: {
            PocketTag(name: name, selected: tag == name).frame(minHeight: 44).contentShape(Rectangle())
        }
    }
}

private struct PocketNoteRow: View {
    @Environment(\.dynamicTypeSize) private var size
    let note: Note
    let query: String
    let links: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                                                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 7))
            layout {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: note.pocketSymbol).foregroundStyle(.tint)
                        .accessibilityLabel(note.pocketKind)
                    Text(note.title).font(.headline).lineLimit(size.isAccessibilitySize ? 4 : 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(note.updatedAt, format: .dateTime.month(.abbreviated).day())
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize()
            }
            let preview = note.displayDigest?.summary ?? LibraryIndex.snippet(note.body, query: query)
            if !preview.isEmpty {
                Text(preview).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            if !note.tags.isEmpty || links > 0 || note.taskID != nil {
                HStack(spacing: 6) {
                    ForEach(note.tags.prefix(size.isAccessibilitySize ? 1 : 2).indices, id: \.self) {
                        PocketTag(name: note.tags[$0])
                    }
                    Spacer(minLength: 0)
                    if note.taskID != nil {
                        Image(systemName: "checklist").accessibilityLabel("Linked task")
                    }
                    if links > 0 {
                        Label("\(links)", systemImage: "link").monospacedDigit()
                            .accessibilityLabel(links == 1 ? "One connection" : "\(links) connections")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
