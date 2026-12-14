import SwiftUI
import DaymarkCore

struct ReadingQueuePage: View {
    @EnvironmentObject private var model: Workspace
    @State private var queue: ReadingQueue?
    @State private var provider: ReadingQueue.Provider?
    @State private var scope = ReadingQueue.Scope.all
    @State private var query = ""
    @State private var selection: UUID?
    @State private var inspecting = false
    @State private var reviewing: ReadingQueueService.Review?
    @State private var extra = 0
    @FocusState private var searching: Bool
    @FocusState private var focused: UUID?
    let create: (RoutineAction) -> Void
    private let linkedItem: UUID?

    init(linkedItem: UUID? = nil, create: @escaping (RoutineAction) -> Void) {
        self.create = create
        self.linkedItem = linkedItem
        _selection = State(initialValue: linkedItem)
        _inspecting = State(initialValue: linkedItem != nil)
    }

    private var snapshot: [UUID?] {
        [model.stamp(Note.self), model.stamp(Routine.self), model.stamp(RoutineRun.self)]
    }
    private var routine: UUID? { model.location.section == .readingQueue ? model.selection : nil }
    private var jobs: [Routine] {
        let origins = Set(queue?.items.compactMap(\.routineID) ?? [])
        return model.items(Routine.self).filter { $0.action.readsFeeds || origins.contains($0.id) }.sorted {
            $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }
    private var filtered: Bool { provider != nil || routine != nil }

    var body: some View {
        let stamp = snapshot
        Group {
            if let queue, let linkedItem, selection == linkedItem, queue.entry(linkedItem) == nil {
                VStack(spacing: 12) {
                    EmptyPanel("Reading item unavailable", symbol: "book.closed",
                               message: "The original digest may have changed or been removed.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open reading list") { model.go(.routines, section: .readingQueue) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
            } else if let queue, !queue.items.isEmpty {
                let rows = queue.filtered(scope, provider: provider, routine: routine, query: query)
                let selected = selection.flatMap { id in rows.first { $0.id == id } } ?? rows.first
                GeometryReader { area in
                    let narrow = area.size.width < 695
                    let detailOnly = narrow && inspecting && selected != nil
                    VStack(alignment: .leading, spacing: 12) {
                        if detailOnly {
                            HStack {
                                Button("Reading list", systemImage: "chevron.left") { inspecting = false }
                                Spacer()
                                if let selected { navigation(rows, selected) }
                            }
                        } else {
                            controls(rows, wide: area.size.width >= 760)
                            if filtered { filterLabels }
                        }
                        if rows.isEmpty {
                            noResults
                        } else {
                            HStack(alignment: .top, spacing: 14) {
                                if !detailOnly {
                                    list(rows, active: narrow ? selection : selected?.id)
                                        .frame(width: narrow ? nil : min(337, max(246, area.size.width * 0.342)))
                                }
                                if (!narrow || detailOnly), let selected {
                                    ReadingQueueDetail(entry: selected, afterMark: advanceIfNeeded)
                                        .id(selected.id)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .onChange(of: selected?.id) { _, id in
                        if id == nil { inspecting = false }
                    }
                }
            } else if queue == nil {
                ProgressView("Loading saved headlines…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                empty
            }
        }
        .sheet(item: $reviewing) { review in
            ReadingQueueReview(review, additional: extra).environmentObject(model)
        }
        .task(id: stamp) {
            // Verifying archived article cards can involve a large amount of
            // Markdown. Only rebuild for a different source snapshot.
            let notes = model.items(Note.self)
            let schedules = model.items(Routine.self)
            let runs = model.items(RoutineRun.self)
            var value = await Task.detached(priority: .userInitiated) {
                ReadingQueue(notes: notes, routines: schedules, runs: runs)
            }.value
            guard !Task.isCancelled, stamp == snapshot else { return }
            value.update(model.items(ReadingReceipt.self))
            queue = value
        }
        .onChange(of: model.stamp(ReadingReceipt.self)) { _, _ in
            queue?.update(model.items(ReadingReceipt.self))
        }
        .onChange(of: routine) { _, _ in inspecting = false; selection = nil }
        .onChange(of: scope) { _, _ in inspecting = false; selection = nil }
        .onChange(of: provider) { _, _ in inspecting = false; selection = nil }
        .onChange(of: query) { _, _ in inspecting = false; selection = nil }
    }

    private func controls(_ rows: [ReadingQueue.Entry], wide: Bool) -> some View {
        HStack(spacing: 9) {
            HStack(spacing: 7) {
                Button { searching = true } label: {
                    Image(systemName: "magnifyingglass").foregroundStyle(.mutedInk)
                }.buttonStyle(.plain).keyboardShortcut("f").accessibilityLabel("Search reading list")
                    .help("Search reading list (⌘F)")
                TextField("Search reading", text: $query).textFieldStyle(.plain).focused($searching)
                    .onExitCommand { query = ""; searching = false }
                    .onSubmit {
                        guard let selected = queue?.filtered(scope, provider: provider, routine: routine, query: query).first else { return }
                        selection = selected.id
                        inspecting = true
                        searching = false
                    }
                if !query.isEmpty { IconButton("Clear search", "xmark.circle.fill") { query = "" } }
            }.padding(.horizontal, 10).frame(maxWidth: 350, minHeight: 32)
                .background(.paper, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(searching ? Color.brand : .line))
            Spacer(minLength: 0)
            Picker("Show", selection: $scope) {
                ForEach(ReadingQueue.Scope.allCases, id: \.self) { value in Text(value.rawValue.capitalized).tag(value) }
            }.labelsHidden().pickerStyle(.segmented).frame(width: 231)
            Menu {
                Picker("Source type", selection: $provider) {
                    Text("All sources").tag(nil as ReadingQueue.Provider?)
                    ForEach(ReadingQueue.Provider.allCases, id: \.self) { type in Text(type.title).tag(Optional(type)) }
                }.pickerStyle(.inline)
                if !jobs.isEmpty {
                    Divider()
                    Picker("Routine", selection: Binding(get: { routine }, set: changeRoutine)) {
                        Text("All routines").tag(nil as UUID?)
                        ForEach(jobs) { job in Text(job.title).tag(Optional(job.id)) }
                    }.pickerStyle(.inline)
                }
            } label: {
                Image(systemName: filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    .font(.system(size: 17)).foregroundStyle(filtered ? Color.brand : .mutedInk)
                    .frame(width: 29, height: 29)
            }
            .fixedSize().menuIndicator(.hidden).menuStyle(.borderlessButton)
            .accessibilityLabel("Filter by source or routine").help("Filter by source or routine")
            Group {
                if wide {
                    Button("Review unread…", systemImage: "checklist", action: reviewUnread)
                        .fixedSize().help("Choose several items to mark read")
                } else {
                    IconButton("Mark several items read…", "checklist", action: reviewUnread)
                }
            }.disabled(!rows.contains { !$0.isRead })
        }
    }

    private func reviewUnread() {
        guard let rows = queue?.filtered(scope, provider: provider, routine: routine, query: query) else { return }
        let unread = rows.filter { !$0.isRead }
        let limit = ReadingQueueService.Review.limit
        extra = max(0, unread.count - limit)
        reviewing = try? ReadingQueueService.Review(Array(unread.prefix(limit)))
    }

    /// When the active filter will hide this item, continue from the next
    /// visible article instead of jumping to the top of a long queue.
    private func advanceIfNeeded(_ id: UUID, _ read: Bool) {
        guard (scope == .unread && read) || (scope == .read && !read),
              let rows = queue?.filtered(scope, provider: provider, routine: routine, query: query),
              let index = rows.firstIndex(where: { $0.id == id }) else { return }
        if index + 1 < rows.count { selection = rows[index + 1].id }
        else if index > 0 { selection = rows[index - 1].id }
        else { selection = nil; inspecting = false }
    }

    private var filterLabels: some View {
        TagFlow {
            if let provider {
                Button { self.provider = nil } label: {
                    InfoTag(provider.title, symbol: "xmark.circle", color: .tide)
                }.buttonStyle(.plain).help("Show all source types")
            }
            if let routine {
                let name = jobs.first { $0.id == routine }?.title ?? "Routine unavailable"
                Button { changeRoutine(nil) } label: {
                    InfoTag(name, symbol: "xmark.circle", color: .brand)
                }.buttonStyle(.plain).help("Show all routines")
            }
        }
    }

    private func changeRoutine(_ id: UUID?) {
        model.go(.routines, id: id, section: .readingQueue)
    }

    private func move(_ offset: Int, focus: Bool = false) {
        guard !searching, let rows = queue?.filtered(scope, provider: provider, routine: routine, query: query),
              !rows.isEmpty else { return }
        let current = rows.firstIndex { $0.id == selection } ?? 0
        let target = current + offset
        guard rows.indices.contains(target) else { return }
        selection = rows[target].id
        if focus { focused = selection }
    }

    private func navigation(_ rows: [ReadingQueue.Entry], _ selected: ReadingQueue.Entry) -> some View {
        let index = rows.firstIndex(where: { $0.id == selected.id }) ?? 0
        return HStack(spacing: 6) {
            Text("\(index + 1) of \(rows.count)").monospacedDigit().foregroundStyle(.mutedInk).font(.callout)
            IconButton("Previous article", "chevron.up") { move(-1) }
                .disabled(index == 0)
            IconButton("Next article", "chevron.down") { move(1) }
                .disabled(index + 1 == rows.count)
        }
    }

    private func list(_ rows: [ReadingQueue.Entry], active: UUID?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Reading list").font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(rows.count == 1 ? "1 item" : "\(rows.count) items")
                    .font(.callout).foregroundStyle(.mutedInk).monospacedDigit()
            }.padding(.horizontal, 10).frame(height: 29)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(rows) { entry in
                            Button {
                                selection = entry.id
                                inspecting = true
                                searching = false
                            } label: {
                                ReadingQueueRow(entry: entry, selected: active == entry.id)
                            }.buttonStyle(.plain).id(entry.id).focused($focused, equals: entry.id)
                                .accessibilityAddTraits(active == entry.id ? [.isSelected] : [])
                                .help(entry.item.title)
                        }
                    }
                }
                .onMoveCommand { direction in
                    if direction == .down { move(1, focus: true) }
                    if direction == .up { move(-1, focus: true) }
                }
                .onChange(of: active ?? selection, initial: true) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).panel(padding: 10)
    }

    private var noResults: some View {
        VStack(spacing: 16) {
            let cleared = scope == .unread && query.isEmpty && !filtered
            let message = scope == .saved && query.isEmpty ? "Save an excerpt to Library to find it here." :
                cleared ? "Every item is marked read. The next digest will bring new headlines." : "Try searching for a different title or source."
            EmptyPanel(cleared ? "All caught up" : "No matching items", symbol: cleared ? "checkmark.circle" : "magnifyingglass",
                       message: message).fixedSize(horizontal: false, vertical: true)
            Button("Show all items") { query = ""; provider = nil; scope = .all; changeRoutine(nil) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
    }

    private var empty: some View {
        VStack(spacing: 16) {
            EmptyPanel("Bring your reading together", symbol: "book",
                       message: "Headlines and starred repositories appear here after a routine saves its first digest. Keep an excerpt or turn it into a task.")
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                if !jobs.isEmpty {
                    Button("Show schedules", systemImage: "clock") { model.go(.routines) }.buttonStyle(.borderedProminent)
                } else {
                    Button("Add a feed", systemImage: "dot.radiowaves.left.and.right") { create(.feed) }.buttonStyle(.borderedProminent)
                    Button("Follow GitHub stars", systemImage: "star") { create(.githubStars) }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
    }
}

private struct ReadingQueueRow: View {
    let entry: ReadingQueue.Entry
    let selected: Bool

    var body: some View {
        let item = entry.item
        let action: RoutineAction = item.provider == .feed ? .feed : .githubStars
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: action.symbol).foregroundStyle(action.tint)
                Text(item.source ?? item.article.website?.host ?? item.provider.title)
                    .font(.system(size: 12, weight: .medium)).lineLimit(1)
                Spacer(minLength: 4)
                Text(item.captured.formatted(.dateTime.month(.abbreviated).day())).font(.caption).monospacedDigit()
            }.foregroundStyle(.mutedInk)
            Text(item.title).lineLimit(2).font(.system(size: 14, weight: entry.isRead ? .regular : .semibold))
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(entry.isRead ? Color.mutedInk : .ink)
            HStack(spacing: 8) {
                if entry.isRead { Label("Read", systemImage: "checkmark").font(.caption).foregroundStyle(.mutedInk) }
                else { InfoTag("Unread", color: .brand, dense: true) }
                if item.isSaved { InfoTag("In Library", symbol: "bookmark.fill", color: .good, dense: true) }
                if let language = item.article.language, !item.isSaved {
                    InfoTag(language, color: .iris, dense: true)
                }
            }
        }
        .padding(11).frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Color.brand.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
    }
}
