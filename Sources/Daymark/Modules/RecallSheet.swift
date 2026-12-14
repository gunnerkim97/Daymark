import SwiftUI
import DaymarkCore

/// Search within a scope, inspect a source and collect only chosen excerpts.
/// These drafts are intentionally transient.
struct RecallSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var scope: RecallScope
    @State private var includeLinks: Bool
    @FocusState private var focused: Bool
    @State private var offset = 0
    @State private var cursor = 0
    @State private var answered: Request?
    @State private var pendingReturn: Request?
    @State private var data: RecallPage?
    @State private var issue: String?
    @State private var selected = [RecallHit]()
    @State private var reviewing = false
    @State private var readingPack: PackDraft?
    @State private var reading: RecallHit?
    @State private var notice: Notice?
    @State private var preparing = false
    @State private var active = false
    @State private var draft: Draft?
    private let pageSize = 8

    init(initial: String = "", noteID: UUID? = nil, taskID: UUID? = nil, projectID: UUID? = nil,
         includeLinks: Bool = false) {
        _text = State(initialValue: initial)
        let filter = noteID.map(RecallScope.note) ?? taskID.map(RecallScope.task)
            ?? projectID.map(RecallScope.project) ?? .library
        _scope = State(initialValue: filter)
        _includeLinks = State(initialValue: includeLinks)
    }

    private struct Request: Equatable {
        let text: String
        let scope: RecallScope
        let includeLinks: Bool
        let offset: Int
        let notes: UUID?
        let tasks: UUID?
        let projects: UUID?
    }
    private struct Notice {
        let text: String
        let error: Bool
    }
    private struct Draft: Identifiable {
        let id = UUID()
        let request: AgentRequest
    }
    private var request: Request {
        let needsTasks: Bool
        let needsProjects: Bool
        switch scope {
        case .task: needsTasks = true; needsProjects = false
        case .project: needsTasks = true; needsProjects = true
        default: needsTasks = false; needsProjects = false
        }
        return Request(text: text.trimmingCharacters(in: .whitespacesAndNewlines), scope: scope, includeLinks: includeLinks,
                       offset: offset, notes: model.stamp(Note.self),
                       tasks: needsTasks && model.enabled(.tasks) ? model.stamp(WorkItem.self) : nil,
                       projects: needsProjects && model.enabled(.projects) ? model.stamp(Project.self) : nil)
    }
    private var visible: [RecallHit] {
        guard let data, request == answered else { return [] }
        return data.items + data.linked
    }

    var body: some View {
        let current = request
        VStack(alignment: .leading, spacing: 12) {
            header
            if let reading {
                RecallReader(hit: reading, selected: selection(reading), canAdd: canAdd,
                             copy: { prepare([reading], action: $0 ? .anchor : .copy) },
                             open: { open(reading) }).id(reading.id)
            } else if reviewing {
                review
            } else {
                controls
                results(current)
                footer
            }
            if let notice {
                Label(notice.text, systemImage: notice.error ? "exclamationmark.triangle" : "checkmark.circle.fill")
                    .foregroundStyle(notice.error ? Color.coral : .good)
                    .font(.callout).lineLimit(2)
            }
        }.padding(18).frame(width: 580, height: 506)
            .background(.canvas).foregroundStyle(.ink)
            .onAppear { focused = true; active = true }
            .onDisappear { active = false }
            .task(id: current) { await search(current) }
            .sheet(item: $readingPack) { value in
                PackComposer(initial: value) { saved in
                    notice = Notice(text: "Saved to Reading packs", error: false)
                }
            }
            .sheet(item: $draft) { value in AgentComposer(draft: value.request) }
    }

    private var header: some View {
        HStack(spacing: 10) {
            if reading != nil || reviewing {
                Button { back() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                }.help("Back (⌘[)").accessibilityLabel("Back").keyboardShortcut("[", modifiers: .command)
            } else {
                Image(systemName: "text.magnifyingglass").foregroundStyle(.tide).font(.system(size: 18, weight: .medium))
            }
            Text(reading != nil ? "Source passage" : reviewing ? "Selected passages" : "Recall")
                .font(.system(size: 19, weight: .semibold)).tracking(-0.25)
            Spacer()
            if reading == nil && !reviewing {
                Toggle("Linked context", isOn: $includeLinks)
                    .onChange(of: includeLinks) { _, _ in reset() }
                    .help("Show passages from directly linked notes in a separate group. Task, project and tag filters stay in effect.")
            }
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.mutedInk)
                TextField("Search words, “phrases” or #tags", text: $text)
                    .textFieldStyle(.plain).focused($focused).onChange(of: text) { _, _ in reset() }
                    .onKeyPress(.upArrow) { cursor = max(0, cursor - 1); return .handled }
                    .onKeyPress(.downArrow) { cursor = max(0, min(visible.count - 1, cursor + 1)); return .handled }
                    .onSubmit {
                        if answered != request { pendingReturn = request }
                        else if visible.indices.contains(cursor) { inspect(visible[cursor]) }
                    }
                if !text.isEmpty {
                    Button { text = ""; focused = true } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.mutedInk).accessibilityLabel("Clear search")
                }
                Button("⌘F") { focused = true }.buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.mutedInk)
                    .keyboardShortcut("f").help("Find a passage")
            }.padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 32)
                .background(.paper, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? Color.brand.opacity(0.7) : .line))
            RecallSource(scope: $scope) { reset(); focused = true }
        }
    }

    @ViewBuilder private func results(_ current: Request) -> some View {
        if model.items(Note.self).isEmpty {
            EmptyPanel("No notes yet", symbol: "books.vertical", message: "Save a note in Library to search its passages here.")
        } else if current.text.isEmpty {
            EmptyPanel("Find the original words", symbol: "quote.bubble",
                       message: "Use quotation marks to keep a phrase together. Search within one note or narrow the results to a task or project.")
        } else if answered != current {
            ProgressView("Finding passages…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let issue {
            EmptyPanel("Check your search", symbol: "magnifyingglass", message: issue)
        } else if let data, !data.items.isEmpty {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 9) {
                        ForEach(Array(data.items.enumerated()), id: \.element.id) { index, hit in
                            card(hit, index: index)
                        }
                        if !data.linked.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: "link").foregroundStyle(.iris)
                                Text("Linked context").fontWeight(.semibold)
                                Text("\(data.linked.count)").foregroundStyle(.mutedInk).monospacedDigit()
                                Spacer()
                            }.padding(.top, 7)
                            ForEach(Array(data.linked.enumerated()), id: \.element.id) { index, hit in
                                card(hit, index: data.items.count + index)
                            }
                        }
                        if data.clippedNotes > 0 {
                            Text(scope == .library ? "Up to three passages per note. Select one note to search it more deeply."
                                 : "Some passages are hidden. Narrow the search to see more.")
                                .font(.callout).foregroundStyle(.mutedInk).padding(.vertical, 4)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 3)
                }.onChange(of: cursor) { _, index in
                    if visible.indices.contains(index) { proxy.scrollTo(visible[index].id) }
                }.onAppear {
                    if visible.indices.contains(cursor) { proxy.scrollTo(visible[cursor].id) }
                }
            }
        } else {
            EmptyPanel("No matching passages", symbol: "text.magnifyingglass",
                       message: "Try fewer words on the same line, or widen the search to all notes.")
        }
    }

    private func card(_ hit: RecallHit, index: Int) -> some View {
        RecallCard(hit: hit, current: focused && cursor == index,
                   selected: selection(hit), canAdd: canAdd, inspect: {
            cursor = index
            inspect(hit)
        }).id(hit.id)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let data, answered == request, !data.items.isEmpty {
                let total = data.total
                Text(total == 1 ? "1 passage" : "\(total) passages").font(.callout.weight(.medium)).monospacedDigit()
                if offset > 0 || data.nextOffset != nil {
                    IconButton("Previous passages", "chevron.left") {
                        offset = max(0, offset - pageSize)
                    }.disabled(offset == 0)
                    Text("\(offset + 1)–\(offset + data.items.count)").monospacedDigit().font(.callout)
                    IconButton("Next passages", "chevron.right") {
                        if let next = data.nextOffset { offset = next }
                    }.disabled(data.nextOffset == nil)
                } else {
                    Text(data.matchingNotes == 1 ? "in 1 note" : "in \(data.matchingNotes) notes")
                        .foregroundStyle(.mutedInk).font(.callout)
                }
            } else {
                Label("On this Mac", systemImage: "lock").font(.callout).foregroundStyle(.mutedInk)
            }
            Spacer()
            if selected.isEmpty {
                Text("Select up to six passages").font(.callout).foregroundStyle(.mutedInk)
            } else {
                Button("Review selection (\(selected.count))") {
                    focused = false; reviewing = true; notice = nil
                }.buttonStyle(.borderedProminent)
            }
        }.frame(height: 28)
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Only the passages below will be included. Open a card to check the original wording.")
                .font(.callout).foregroundStyle(.mutedInk)
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(selected) { hit in
                        RecallCard(hit: hit, current: false, selected: selection(hit), canAdd: true, reviewing: true, inspect: { inspect(hit) })
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                Button("Clear selection") { selected = []; back() }.buttonStyle(.plain).foregroundStyle(.brand)
                Spacer()
                if model.enabled(.packs) {
                    Button("Pack…") { prepare(selected, action: .pack) }
                        .help("Create a reading pack with only these verified excerpts")
                }
                if model.enabled(.agents) {
                    Button("Ask an agent…", systemImage: "bubble.left") { prepare(selected, action: .draft) }
                        .help("Prepare a request with titles and selected passages for your review")
                }
                Button(selected.count == 1 ? "Copy citation" : "Copy \(selected.count) citations", systemImage: "doc.on.doc") {
                    prepare(selected, action: .copy)
                }.buttonStyle(.borderedProminent)
            }.disabled(preparing)
        }
    }

    private var canAdd: Bool { selected.count < RecallSelection.limit }
    private func selection(_ hit: RecallHit) -> Binding<Bool> {
        Binding(get: { selected.contains(where: { $0.id == hit.id }) }, set: { value in
            notice = nil
            if value {
                if canAdd && !selected.contains(where: { $0.id == hit.id }) { selected.append(hit) }
            } else {
                selected.removeAll { $0.id == hit.id }
                if selected.isEmpty { reviewing = false }
            }
        })
    }

    private func reset() {
        notice = nil
        cursor = 0
        offset = 0
        if pendingReturn != request { pendingReturn = nil }
    }
    private func back() {
        if reading != nil { reading = nil } else { reviewing = false }
        notice = nil
        if !reviewing { focused = true }
    }
    private func inspect(_ hit: RecallHit) {
        focused = false
        notice = nil
        reading = hit
    }
    private func open(_ hit: RecallHit) {
        guard model.enabled(.library), model.item(Note.self, id: hit.citation.noteID) != nil else {
            notice = Notice(text: "The source is unavailable.", error: true)
            return
        }
        dismiss()
        model.go(.library, id: hit.citation.noteID, section: .citation(UUID()))
    }

    private func search(_ current: Request) async {
        guard current == request, answered != current else { return }
        cursor = 0
        guard !current.text.isEmpty else { data = nil; issue = nil; answered = current; return }
        do {
            try await Task.sleep(for: .milliseconds(100))
            let notes = model.items(Note.self)
            let tasks = current.tasks == nil ? [] : model.tasks
            let projects = current.projects == nil ? [] : model.projects
            let limit = pageSize
            let worker = Task.detached(priority: .userInitiated) {
                try RecallSearch.find(current.text, notes: notes, tasks: tasks, projects: projects,
                                      scope: current.scope, includeLinks: current.includeLinks,
                                      limit: limit, offset: current.offset)
            }
            let fresh = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, current == request else { return }
            if fresh.items.isEmpty && current.offset > 0 { offset = 0; return }
            data = fresh
            issue = nil
            answered = current
            if pendingReturn == current, let first = fresh.items.first { inspect(first) }
            pendingReturn = nil
        } catch {
            guard !Task.isCancelled, current == request else { return }
            issue = error.localizedDescription
            data = nil
            answered = current
            pendingReturn = nil
        }
    }

    private enum Action { case copy, anchor, draft, pack }
    private func prepare(_ hits: [RecallHit], action: Action) {
        guard !preparing, !hits.isEmpty else { return }
        let anchors = hits.map(\.id)
        let database = model.db
        preparing = true
        notice = nil
        Task {
            defer { preparing = false }
            do {
                let selection = try await Task.detached(priority: .userInitiated) {
                    try RecallSelection(anchors: anchors, in: database)
                }.value
                guard active, !Task.isCancelled else { return }
                switch action {
                case .copy, .anchor:
                    let clipboard = NSPasteboard.general
                    clipboard.clearContents()
                    let ok = clipboard.setString(action == .anchor ? anchors[0] : selection.citedText, forType: .string)
                    notice = Notice(text: ok ? (action == .anchor ? "Verification anchor copied" : "Copied with source references")
                                        : "The clipboard was unavailable.", error: !ok)
                case .pack:
                    guard model.enabled(.packs), model.enabled(.library) else { return }
                    let clips = try selection.citations.map { citation -> PackClip in
                        guard let note = try database.get(Note.self, id: citation.noteID) else {
                            throw DaymarkError("This source was removed. Review the selection.")
                        }
                        return try PackSource(note: note, titleOnly: citation.field == .title).pick(citation.quote)
                    }
                    readingPack = PackDraft(clips: clips)
                case .draft:
                    guard model.enabled(.agents) else { return }
                    draft = Draft(request: try selection.request())
                }
            } catch { notice = Notice(text: error.localizedDescription, error: true) }
        }
    }
}
