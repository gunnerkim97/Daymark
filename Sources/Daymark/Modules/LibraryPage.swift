import SwiftUI
import UniformTypeIdentifiers
import DaymarkCore

/// Reuse the immutable snapshot across selection, resize and unrelated workspace updates.
final class LibrarySnapshot {
    private var records: [Note] = []
    private var index = LibraryIndex(notes: [])
    func get(_ notes: [Note]) -> LibraryIndex {
        if records != notes {
            records = notes
            index = LibraryIndex(notes: notes)
        }
        return index
    }
}

private enum LibraryFilter: String, CaseIterable {
    case all = "All notes", sources = "Sources", meetings = "Meetings", attached = "With tasks", unlinked = "Unlinked"

    func accepts(_ note: Note, index: LibraryIndex) -> Bool {
        switch self {
        case .all: return true
        case .sources: return note.sourceURL != nil
        case .meetings: return note.displayMeeting != nil
        case .attached: return !note.relatedTaskIDs.isEmpty
        case .unlinked: return index.linkedCount(for: note.id) == 0
        }
    }
}

struct LibraryPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var query = ""
    @State private var filter = LibraryFilter.all
    @State private var map = false
    @State private var paths = false
    @State private var reviewingLinks = false
    @State private var showDetails = false
    @State private var draft: LibraryDraft?
    @State private var pendingTask: Note?
    @State private var deleting: Note?
    @State private var transferring = false
    @State private var snapshot = LibrarySnapshot()
    @FocusState private var searching: Bool

    var body: some View {
        if model.location.section == .decisionLog {
            DecisionLog()
        } else {
            notesPage
        }
    }

    @ViewBuilder private var notesPage: some View {
        let index = snapshot.get(model.items(Note.self))
        let matches = index.search(query, limit: index.notes.count).filter { filter.accepts($0, index: index) }
        let selected = matches.first(where: { $0.id == model.selection }) ?? matches.first
        GeometryReader { size in
            let compact = size.size.width < 675
            let single = compact && showDetails && selected != nil
            VStack(alignment: .leading, spacing: 14) {
                toolbar(index, room: size.size.width, single: single, compact: compact, hasSelection: selected != nil)
                if index.notes.isEmpty {
                    VStack(spacing: 14) {
                        EmptyPanel("Keep a useful thought", symbol: "books.vertical",
                                   message: "Save a source or write a note. Connect it to a task or another idea.")
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 10) {
                            Button("Write a note", systemImage: "plus") { draft = LibraryDraft() }.buttonStyle(.borderedProminent)
                            Button("Meeting note…", systemImage: "person.2") { model.modal = .meeting(MeetingDraft()) }
                            Button("Import Markdown…") { importNotes() }.disabled(transferring)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
                } else if let selected {
                    HStack(alignment: .top, spacing: 14) {
                        if !single {
                            noteList(matches, selected: selected, index: index, compact: compact)
                                .frame(width: compact ? nil : min(296, max(213, size.size.width * 0.315)))
                        }
                        if !compact || single {
                            LibraryReader(
                                note: selected,
                                index: index,
                                map: $map,
                                draft: $draft,
                                pendingTask: $pendingTask,
                                deleting: $deleting,
                                select: { select($0, clearSearch: true) },
                                searchTag: { tag in
                                    query = "#" + tag
                                    filter = .all
                                    showDetails = false
                                },
                                export: { exportNote(selected) }
                            ).id(selected.id)
                        }
                    }
                } else {
                    VStack(spacing: 15) {
                        EmptyPanel("No matches", symbol: "magnifyingglass",
                                   message: "Try a different title, phrase or #tag.").fixedSize(horizontal: false, vertical: true)
                        Button("Clear filters") { resetSearch() }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onChange(of: model.selection, initial: true) { _, id in
            showDetails = id != nil
            if let id, !matches.contains(where: { $0.id == id }) { resetSearch() }
        }
        .onChange(of: model.location.section, initial: true) { _, section in
            if case .citation = section {
                resetSearch()
                showDetails = true
                map = false
            }
        }
        .sheet(item: $draft) { draft in
            LibraryEditor(draft) { id in
                map = false
                select(id, clearSearch: true)
            }.environmentObject(model)
        }
        .sheet(isPresented: $reviewingLinks) {
            ReferenceDesk { id in
                map = false
                select(id, clearSearch: true)
            }
        }
        .sheet(isPresented: $paths) {
            MemoryPaths(startID: selected?.id) { id in
                map = false
                select(id, clearSearch: true)
            }.environmentObject(model)
        }
        .sheet(item: $pendingTask) { LibraryTaskSheet($0).environmentObject(model) }
        .confirmationDialog("Delete this note?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { note in
            Button("Delete note", role: .destructive) { remove(note) }
            Button("Cancel", role: .cancel) {}
        } message: { note in
            Text("“\(note.title)” and its saved links will be removed. Its task will stay in your list.")
        }
    }

    private func toolbar(_ index: LibraryIndex, room: CGFloat, single: Bool, compact: Bool, hasSelection: Bool) -> some View {
        ModuleToolbar {
            if single {
                Button("Notes", systemImage: "chevron.left") { showDetails = false }
                    .buttonStyle(.plain).foregroundStyle(.brand)
                Spacer()
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.mutedInk)
                    TextField("Search notes or #tag", text: $query)
                        .textFieldStyle(.plain).focused($searching).accessibilityLabel("Search notes")
                        .onExitCommand { query = ""; searching = false }
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.mutedInk) }
                            .buttonStyle(.plain).accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 10).frame(maxWidth: 330, minHeight: 31)
                .background(.paper, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(searching ? Color.brand : .line, lineWidth: 1))
                Menu {
                    Picker("View", selection: $filter) {
                        ForEach(LibraryFilter.allCases, id: \.self) { choice in Text(choice.rawValue).tag(choice) }
                    }.pickerStyle(.inline)
                } label: {
                    Image(systemName: filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                        .font(.system(size: 16)).foregroundStyle(filter == .all ? Color.mutedInk : .brand)
                        .frame(width: 28, height: 28)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Filter notes\n\(filter.rawValue)").accessibilityLabel("Filter notes, \(filter.rawValue)")
                Spacer(minLength: 0)
            }
            if !compact || single {
                Picker("View", selection: $map) {
                    Text("Note").tag(false)
                    Text("Map").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 130).disabled(!hasSelection)
            }
            if !compact && !single {
                Button("Recall", systemImage: "text.quote") { model.modal = .recall(query) }
                    .fixedSize().help("Find and cite passages (⇧⌘R)").disabled(index.notes.isEmpty)
            }
            if room > 820 {
                Button("Decisions", systemImage: "checkmark.seal") { model.openDecisions() }
                    .fixedSize().help("Review decisions and their sources")
            }
            Button("Paths", systemImage: "point.topleft.down.curvedto.point.bottomright.up") { paths = true }
                .fixedSize().help("Explore connections between notes").disabled(index.notes.isEmpty)
            if transferring {
                ProgressView().controlSize(.small).frame(width: 28).accessibilityLabel("Transferring notes")
            } else {
                Menu {
                    Button("Decision log", systemImage: "checkmark.seal") { model.openDecisions() }
                    Button("New decision…", systemImage: "square.and.pencil") { model.modal = .decision(DecisionDraft()) }
                    Divider()
                    Button("Link review…", systemImage: "link") { reviewingLinks = true }
                        .disabled(index.notes.isEmpty)
                    Button("Recall passages…", systemImage: "text.quote") { model.modal = .recall(query) }
                    Button("New meeting note…", systemImage: "person.2") { model.modal = .meeting(MeetingDraft()) }
                    Divider()
                    Button("Import Markdown…", systemImage: "square.and.arrow.down") { importNotes() }
                    Button("Export all notes…", systemImage: "square.and.arrow.up") { exportAll(index.notes) }
                        .disabled(index.notes.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 16)).foregroundStyle(.mutedInk)
                        .frame(width: 28, height: 28)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Decisions, Link review, Recall, meeting notes, import and export").accessibilityLabel("Library actions")
            }
            Button("New note", systemImage: "plus") { draft = LibraryDraft() }
                .buttonStyle(.borderedProminent).fixedSize()
        }
    }

    private func noteList(_ notes: [Note], selected: Note, index: LibraryIndex, compact: Bool) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(filter.rawValue).font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("\(notes.count)").monospacedDigit().font(.system(size: 12)).foregroundStyle(.mutedInk)
            }.padding(.horizontal, 10).frame(height: 34)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(notes) { note in
                            LibraryResultRow(note: note, query: query, count: index.linkedCount(for: note.id),
                                             active: !compact && selected.id == note.id) {
                                select(note.id, clearSearch: false)
                            }
                            .id(note.id)
                            .contextMenu {
                                Button("Edit note…") {
                                    if note.displayMeeting != nil { model.modal = .meeting(MeetingDraft(note: note)) }
                                    else { draft = LibraryDraft(note) }
                                }
                                CopyRecordLink(.note, note.id)
                                OpenWorkspaceMap(.note, note.id)
                                Button("New linked note…") { draft = LibraryDraft(linking: note.id) }
                                Button("Export Markdown…") { exportNote(note) }
                                Divider()
                                Button("Delete…", role: .destructive) { deleting = note }
                            }
                        }
                    }
                }
                .onChange(of: selected.id, initial: true) { _, id in proxy.scrollTo(id) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).panel(padding: 9)
    }

    private func select(_ id: UUID, clearSearch: Bool) {
        if clearSearch { resetSearch() }
        showDetails = true
        model.go(.library, id: id)
    }

    private func resetSearch() {
        query = ""
        filter = .all
    }

    private func remove(_ note: Note) {
        var referring: [UUID] = []
        var reading: ReadingReceipt?
        if model.write({ db in
            if note.digest != nil { reading = try db.get(ReadingReceipt.self, id: note.id) }
            referring = try db.all(Note.self).filter { $0.links.contains(note.id) }.map(\.id)
            try LibraryDocuments.delete(note, in: db)
        }) {
            if model.selection == note.id { model.go(.library) }
            model.toast("Note deleted") { [weak model] in
                model?.write { db in
                    guard try db.get(Note.self, id: note.id) == nil else { return }
                    _ = try LibraryDocuments.insert([note], in: db)
                    if let reading, try db.get(ReadingReceipt.self, id: note.id) == nil {
                        try db.save(reading)
                    }
                    for id in referring {
                        if var item = try db.get(Note.self, id: id), !item.links.contains(note.id) {
                            item.links.append(note.id)
                            try db.save(item)
                        }
                    }
                }
            }
        }
    }

    private func importNotes() {
        let panel = NSOpenPanel()
        panel.prompt = "Import"
        panel.message = "Choose UTF-8 Markdown or text files. Existing Daymark IDs are skipped."
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.plainText, UTType(filenameExtension: "md") ?? .plainText,
                                     UTType(filenameExtension: "markdown") ?? .plainText]
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        transferring = true
        Task {
            defer { transferring = false }
            do {
                let db = model.db
                let ids = try await Task.detached(priority: .userInitiated) {
                    let notes = try LibraryDocuments.read(urls)
                    return try LibraryDocuments.insert(notes, in: db)
                }.value
                model.reload()
                if let id = ids.first, model.page == .library { select(id, clearSearch: true) }
                let skipped = urls.count - ids.count
                let message = "Imported \(ids.count) " + (ids.count == 1 ? "note" : "notes")
                model.toast(message + (skipped > 0 ? ". Skipped \(skipped) existing" : ""))
            } catch { model.report(error) }
        }
    }

    private func exportNote(_ note: Note) {
        let panel = NSSavePanel()
        panel.prompt = "Export"
        panel.nameFieldStringValue = LibraryDocuments.filename(for: note)
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try LibraryDocuments.markdown(note).write(to: url, atomically: true, encoding: .utf8)
            model.toast("Saved \(url.lastPathComponent)")
        } catch { model.report(error) }
    }

    private func exportAll(_ notes: [Note]) {
        let panel = NSOpenPanel()
        panel.prompt = "Export"
        panel.message = "Choose a location for a new folder of Markdown files."
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        transferring = true
        Task {
            defer { transferring = false }
            do {
                let folder = try await Task.detached(priority: .userInitiated) {
                    try LibraryDocuments.export(notes, to: url)
                }.value
                model.toast("Exported \(notes.count) " + (notes.count == 1 ? "note" : "notes") + " to \(folder.lastPathComponent)")
            } catch { model.report(error) }
        }
    }
}

private struct LibraryResultRow: View {
    let note: Note
    let query: String
    let count: Int
    let active: Bool
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 5) {
                Text(note.title).lineLimit(1).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(active ? Color.brand : .ink)
                Text(note.libraryPreview(query: query))
                    .lineLimit(1).foregroundStyle(.mutedInk)
                HStack(spacing: 7) {
                    Text(note.updatedAt.formatted(.dateTime.month(.abbreviated).day()))
                    Spacer()
                    if note.sourceURL != nil { Image(systemName: "globe").accessibilityLabel("Source") }
                    if !note.relatedTaskIDs.isEmpty { Image(systemName: "checkmark.circle").accessibilityLabel("Task") }
                    if count > 0 {
                        HStack(spacing: 3) { Image(systemName: "link"); Text("\(count)") }
                            .accessibilityElement(children: .ignore).accessibilityLabel("\(count) linked notes")
                    }
                }.font(.system(size: 12)).foregroundStyle(.mutedInk)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
            .background(active ? Color.brand.opacity(0.1) : hovering ? Color.wash : .clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityAddTraits(active ? .isSelected : []).help(note.title)
    }
}
