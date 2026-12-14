import SwiftUI
import DaymarkCore

/// The parent owns module navigation and the full evidence inspector. A new
/// project or permission revision destroys all labels, selections and history.
struct MemoryAtlas: View {
    @EnvironmentObject private var model: Workspace
    let service: MemoryService
    let project: UUID?
    let revision: Int64
    var openSearch: ((String, MemoryClass?) -> Void)? = nil
    let inspect: (MemoryFact) -> Void

    private struct Scope: Hashable {
        let workspace: ObjectIdentifier
        let project: UUID?
        let revision: Int64
    }

    var body: some View {
        AtlasBrowser(service: service, project: project, openSearch: openSearch, inspect: inspect)
            .id(Scope(workspace: ObjectIdentifier(model.db), project: project, revision: revision))
    }
}

enum AtlasAction {
    case choose(MemoryFact)
    case inspect(MemoryFact)
    case isolate(MemoryEntity)
    case compare(MemoryFact)
    case timeline(MemoryEntity?, MemoryFact)
    case otherEntities
    case depth(Int)
    case broader
    case retry
}

private struct AtlasBrowser: View {
    let service: MemoryService
    let project: UUID?
    var openSearch: ((String, MemoryClass?) -> Void)? = nil
    let inspect: (MemoryFact) -> Void

    private struct Stop {
        let query: MemoryAtlasRequest
        let selection: String?
    }
    private struct Load: Equatable {
        let query: MemoryAtlasRequest
        let attempt: Int
    }

    @State private var query = MemoryAtlasRequest()
    @State private var selection: String?
    @State private var trail = [Stop]()
    @State private var snapshot: MemoryAtlasSnapshot?
    @State private var attempt = 0
    @State private var failed = false
    @State private var inspecting: MemoryFact?
    @State private var width: CGFloat = 520
    @State private var showSearch = false
    @State private var seeking: Load?
    @FocusState private var searching: Bool

    private var ready: MemoryAtlasSnapshot? { snapshot?.request == query ? snapshot : nil }
    private var loadKey: Load { Load(query: query, attempt: attempt) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            controls
            if width < 615 && (showSearch || !query.search.isEmpty) { searchField }
            if query.filtered { filterSummary }
            if failed {
                empty("Refresh the map", "The source changed or memory access is unavailable. Check which sources Memory can use.")
            } else if let data = ready {
                if data.facts.isEmpty && data.center == nil { noResults(data) }
                else {
                    switch data.request.lens {
                    case .links:
                        AtlasLinks(snapshot: data, selection: $selection, width: width, action: navigate)
                            .id(data.id)
                    case .similarity:
                        if let center = data.center {
                            AtlasSimilar(snapshot: data, center: center, selection: $selection, width: width, action: navigate)
                                .id(data.id)
                        }
                    case .topics:
                        if let map = data.map {
                            AtlasTopics(map: map, preferred: data.facts.first { map.point($0.id) != nil }?.id,
                                        selection: $selection, field: $query.mapField, width: width,
                                        action: navigate).id(data.id)
                        }
                    case .history:
                        AtlasHistory(snapshot: data, selection: $selection, width: width, action: navigate)
                            .id(data.id)
                    }
                }
                if query.lens != .similarity { windowNavigation(data) }
            } else {
                ProgressView("Reading memory…").controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 220).panel()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: loadKey) { await read(loadKey) }
        .task(id: seeking) { if let seeking { await findOlder(seeking) } }
        .task(id: inspecting?.id) { if let inspecting { await open(inspecting) } }
        .onChange(of: query) { _, _ in
            seeking = nil
            inspecting = nil
            failed = false
        }
    }

    private var controls: some View {
        ModuleToolbar {
            if !trail.isEmpty {
                IconButton("Back within the atlas", "chevron.backward") {
                    if let previous = trail.popLast() {
                        selection = previous.selection
                        query = previous.query
                        refresh()
                    }
                }
            }
            Picker("View", selection: Binding(get: { query.lens }, set: show)) {
                Text("Links").tag(MemoryAtlasRequest.Lens.links)
                Text("Similarity").tag(MemoryAtlasRequest.Lens.similarity)
                Text("History").tag(MemoryAtlasRequest.Lens.history)
                Text("Topics").tag(MemoryAtlasRequest.Lens.topics)
            }
            .labelsHidden().pickerStyle(.segmented)
            .frame(maxWidth: width >= 615 ? 360 : 299)
            Spacer(minLength: 0)
            if width >= 615 {
                searchField.frame(maxWidth: 252)
            } else {
                IconButton("Find in these items", "magnifyingglass") {
                    if showSearch && query.search.isEmpty { showSearch = false }
                    else { showSearch = true; searching = true }
                }
            }
            filterMenu
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.mutedInk).accessibilityHidden(true)
            TextField("Find in these items", text: $query.search)
                .textFieldStyle(.plain).focused($searching)
                .onExitCommand { query.search = ""; showSearch = false; searching = false }
            if !query.search.isEmpty {
                Button { query.search = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.mutedInk).help("Clear search").accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10).frame(height: 31)
        .background(.paper, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(searching ? Color.brand : .line, lineWidth: 1))
    }

    private var filterMenu: some View {
        Menu {
            Picker("Review", selection: $query.review) {
                ForEach(MemoryAtlasRequest.Review.allCases, id: \.self) { Text($0.atlasName).tag($0) }
            }.pickerStyle(.inline)
            Divider()
            Picker("Memory type", selection: Binding(get: { query.category }, set: { category in
                query.category = category
                query.offset = 0
            })) {
                Text("All memory types").tag(nil as MemoryClass?)
                ForEach(MemoryClass.allCases, id: \.self) { Text($0.atlasName).tag(Optional($0)) }
            }
            if query.lens == .similarity {
                Toggle("Exclude shared entities", isOn: $query.otherEntities)
                Toggle("Different sources only", isOn: $query.otherSources)
                    .help("Includes comparisons where both citation lists are complete.")
            }
            Divider()
            Button("Clear filters") { query = query.clearingFilters() }.disabled(!query.filtered)
        } label: {
            Image(systemName: query.filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .font(.system(size: 17)).foregroundStyle(query.filtered ? Color.brand : .mutedInk).frame(width: 28, height: 28)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Filter the atlas").help("Filter by review status and memory type")
    }

    private var filterSummary: some View {
        HStack(spacing: 8) {
            TagFlow {
                if query.review != .all { InfoTag(query.review.atlasName, color: .tide) }
                if let category = query.category { InfoTag(category.atlasName, color: .iris) }
                if query.otherEntities && query.lens == .similarity { InfoTag("No shared entities", color: .iris) }
                if query.otherSources && query.lens == .similarity { InfoTag("Different sources", color: .tide) }
                if let ready, !query.search.isEmpty { InfoTag("\(ready.facts.count) found", color: .mutedInk) }
            }
            Spacer(minLength: 0)
            Button("Clear filters") { query = query.clearingFilters() }.buttonStyle(.link).fixedSize()
        }
    }

    @ViewBuilder
    private func noResults(_ data: MemoryAtlasSnapshot) -> some View {
        if query.filtered {
            let range = data.inspected > 0 ? "\(query.offset + 1)–\(query.offset + data.inspected)" : "this set"
            VStack(spacing: 13) {
                Image(systemName: "magnifyingglass").font(.system(size: 24)).foregroundStyle(.memoryInk)
                Text(query.canPage ? "No matches in \(range)" : "No matches nearby")
                    .font(.headline).monospacedDigit()
                Text(searchHint(data))
                    .font(.callout).foregroundStyle(.mutedInk)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 390)
                if seeking != nil {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Checking older items…")
                        Button("Stop") { seeking = nil }
                    }
                } else {
                    TagFlow {
                        if query.canPage && data.more {
                            Button("Find older matches", systemImage: "clock.arrow.circlepath") { seeking = loadKey }
                                .help("Look through up to 1,600 more items, keeping these filters")
                        }
                        if let openSearch, !query.search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button(project == nil ? "Open full search" : "Search this project", systemImage: "magnifyingglass") {
                                openSearch(query.search, query.category)
                            }.help("Carry the search words and kind into Memory Search. Review before running.")
                        }
                        if !query.canPage {
                            Button("All links") { navigate(.broader) }
                        }
                    }.fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, minHeight: 198).panel()
        } else if query.isolate != nil || query.origin != nil {
            empty("That selection is unavailable", "The relationship may have changed. Return to current links to choose another.")
        } else if query.lens == .similarity {
            empty("Choose a current link", "Start from a current relationship to explore its nearest indexed passages.")
        } else {
            empty("No relationships here yet", "Choose sources in Memory and let indexing finish. The atlas follows your project selection.")
        }
    }

    private func searchHint(_ data: MemoryAtlasSnapshot) -> String {
        if !query.canPage { return "Only the current neighborhood was checked. Change filters or look beyond it in Search." }
        if data.more { return "Find the next matching set in up to 1,600 older items. The search stays on this Mac and keeps these filters." }
        if query.offset > 0 { return "This is the oldest set. Use the left arrow for newer items or change the filters." }
        return "All available items in this view have been checked. Change the filters to try again."
    }

    private func findOlder(_ key: Load) async {
        let source = service, scope = project
        let job = Task.detached(priority: .userInitiated) {
            try key.query.olderMatch(from: source, project: scope)
        }
        do {
            let next = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
            guard !Task.isCancelled, seeking == key, key == loadKey else { return }
            seeking = nil
            move(to: next)
        } catch {
            if !Task.isCancelled, seeking == key {
                seeking = nil
                snapshot = nil
                failed = true
            }
        }
    }

    private func empty(_ title: String, _ explanation: String) -> some View {
        VStack(spacing: 13) {
            EmptyPanel(title, symbol: "point.3.connected.trianglepath.dotted", message: explanation)
                .fixedSize(horizontal: false, vertical: true)
            if !failed && (query.isolate != nil || query.origin != nil || query.lens == .similarity) {
                Button("All links", systemImage: "arrow.uturn.backward") { navigate(.broader) }
            } else {
                Button("Refresh", systemImage: "arrow.clockwise") { refresh() }
            }
        }.frame(maxWidth: .infinity, minHeight: 218).panel()
    }

    @ViewBuilder
    private func windowNavigation(_ data: MemoryAtlasSnapshot) -> some View {
        if query.isolate != nil && query.lens == .links {
            if data.more {
                Text("Showing up to \(MemoryAtlasRequest.pageSize) nearby relationships. Focus on a neighbor to explore further.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        } else if data.more || query.offset > 0 {
            HStack {
                Text("Recent items").font(.callout).foregroundStyle(.mutedInk)
                Spacer()
                IconButton("Read a newer set", "chevron.left") { turn(-1) }.disabled(query.offset == 0)
                Text(data.inspected == 0 ? "No items" : "\(query.offset + 1)–\(query.offset + data.inspected)")
                    .monospacedDigit().frame(minWidth: 78)
                IconButton("Read an older set", "chevron.right") { turn(1) }.disabled(!data.more)
            }
        }
    }

    private func turn(_ direction: Int) {
        query.offset = max(0, query.offset + direction * MemoryAtlasRequest.pageSize)
        selection = nil
    }

    private func show(_ lens: MemoryAtlasRequest.Lens) {
        guard query.lens != lens else { return }
        let chosen = ready?.facts.first { $0.id == selection }
        var next = query
        next.lens = lens
        next.offset = 0
        next.otherSources = false
        next.otherEntities = false
        next.isolate = nil
        next.depth = 1
        next.origin = nil
        if lens == .similarity, let start = chosen ?? ready?.facts.first {
            next.origin = start.id
        }
        next.search = ""
        selection = lens == .similarity ? nil : (chosen?.id ?? ready?.center?.id)
        query = next
        trail.removeAll()
        showSearch = false
        searching = false
    }

    private func refresh() {
        seeking = nil
        failed = false
        snapshot = nil
        attempt += 1
    }

    private func navigate(_ action: AtlasAction) {
        switch action {
        case .choose(let item): selection = item.id
        case .inspect(let item): inspecting = item
        case .depth(let value):
            query.depth = value
            selection = nil
        case .isolate(let entity):
            var next = MemoryAtlasRequest()
            next.isolate = entity.id
            move(to: next)
        case .timeline(let entity, let item):
            var next = MemoryAtlasRequest()
            next.lens = .history
            next.isolate = entity?.id
            move(to: next)
            selection = item.id
        case .compare(let item):
            var next = MemoryAtlasRequest()
            next.lens = .similarity
            next.origin = item.id
            move(to: next)
        case .broader:
            query = MemoryAtlasRequest()
            trail.removeAll()
            selection = nil
            refresh()
        case .otherEntities: query.otherEntities.toggle()
        case .retry: refresh()
        }
    }

    private func move(to next: MemoryAtlasRequest) {
        guard next != query else { return }
        trail = Array((trail + [Stop(query: query, selection: selection)]).suffix(24))
        showSearch = false
        selection = nil
        query = next
        searching = false
    }

    private func read(_ key: Load) async {
        do {
            if !key.query.search.isEmpty { try await Task.sleep(for: .milliseconds(145)) }
            try Task.checkCancellation()
            let source = service, target = project
            let job = Task.detached(priority: .userInitiated) { try key.query.read(from: source, project: target) }
            let result = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
            guard !Task.isCancelled, key == loadKey else { return }
            snapshot = result
            failed = false
            if let deadline = result.nextChange {
                repeat {
                    let delay = max(0.15, deadline.timeIntervalSinceNow + 0.1)
                    try await Task.sleep(for: .seconds(min(86_400, delay)))
                } while deadline > Date()
                if !Task.isCancelled && key == loadKey { refresh() }
            }
        } catch {
            if !Task.isCancelled && key == loadKey { snapshot = nil; failed = true }
        }
    }

    private func open(_ item: MemoryFact) async {
        let source = service, target = project
        let job = Task.detached(priority: .userInitiated) { try source.fact(item.id, project: target) }
        let current = try? await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
        guard !Task.isCancelled && inspecting?.id == item.id else { return }
        inspecting = nil
        guard let current, current == item else {
            snapshot = nil
            failed = true
            return
        }
        inspect(current)
    }
}
