import SwiftUI
import DaymarkCore
import DaymarkChanges

enum MemoryDestination: String, CaseIterable, Identifiable {
    case overview = "Overview", find = "Search", following = "Following", atlas = "Atlas", trace = "Find a path", timeline = "Timeline"
    case review = "Review", conflicts = "Conflicts", log = "Agent history", access = "Sources"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .find: "magnifyingglass"
        case .following: "text.magnifyingglass"
        case .atlas: "point.3.connected.trianglepath.dotted"
        case .trace: "point.topleft.down.to.point.bottomright.curvepath"
        case .timeline: "clock"
        case .review: "checklist"
        case .conflicts: "arrow.triangle.branch"
        case .log: "rectangle.stack"
        case .access: "books.vertical"
        }
    }
}

enum MemoryPanel: Identifiable {
    case practice
    case copies(MemorySourceKey?)
    case impact(String?)
    case intervals(String,Date)
    case fact(String), receipt(UUID), settings, entry, files, vectors, export, resolve, source(MemorySourceKey)
    var id: String {
        switch self {
        case .practice: "practice"
        case .copies(let source): "copies-" + (source?.key ?? "all")
        case .intervals(let claim, _): "intervals-" + claim
        case .impact(let claim): "impact-" + (claim ?? "all")
        case .fact(let id): "fact-" + id
        case .receipt(let id): "receipt-" + id.uuidString
        case .settings: "settings"
        case .entry: "entry"
        case .files: "files"
        case .vectors: "vectors"
        case .export: "export"
        case .resolve: "resolve"
        case .source(let key): "source-" + key.key
        }
    }
}

@MainActor final class MemoryDesk: ObservableObject {
    @Published var page: MemoryDestination = .overview
    @Published var project: UUID?
    @Published var panel: MemoryPanel?
    @Published var comparingExports = false
    struct FollowDraft {
        let question: String
        let category: MemoryClass?
        let budget: MemoryBudget
    }
    struct PriorityTarget: Equatable {
        let project: UUID
        let receipt: UUID?
    }
    @Published var priorities: PriorityTarget?
    var followDraft: FollowDraft?
    @Published var query = ""
    @Published var filter: MemoryFilter = .all
    @Published var category: MemoryClass?
    @Published var entity: MemoryEntity?
    @Published var focusRequest = UUID()

    func open(_ page: MemoryDestination) {
        panel = nil
        priorities = nil
        if page != .following { followDraft = nil }
        self.page = page
        filter = .all
        category = nil
        entity = nil
        focusRequest = UUID()
    }
    func editPriorities(in project: UUID, receipt: UUID? = nil) {
        open(.log)
        self.project = project
        priorities = PriorityTarget(project: project, receipt: receipt)
    }
    func inspect(_ fact: MemoryFact) { panel = .fact(fact.id) }
    func jump(_ item: PageSection) {
        project = nil
        switch item {
        case .memoryReview: open(.review)
        case .memoryConflicts: open(.conflicts)
        case .memorySources: open(.access)
        case .memoryAtlas: open(.atlas)
        case .memoryLog: open(.log)
        case .memorySettings: open(.overview); panel = .settings
        case .memoryFact(let id): open(.overview); panel = .fact(id)
        case .memoryReceipt(let id): open(.log); panel = .receipt(id)
        default: open(.overview)
        }
    }
}

struct MemoryPage: View {
    @EnvironmentObject private var model: Workspace
    @StateObject private var desk = MemoryDesk()
    var body: some View {
        MemoryContent(shelf: model.memoryShelf)
            .environmentObject(desk)
            .onChange(of: model.pageVisit, initial: true) { _, visit in
                guard visit.location.page == .memory else { return }
                desk.jump(visit.location.section)
            }
    }
}

struct MemoryContent: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @Environment(\.narrowPage) private var compact
    @ObservedObject var shelf: MemoryShelf
    @State private var rebuilding = false
    @State private var scoped: MemoryOverview?
    @State private var failure: String?
    private var enabled: Bool { model.memoryPolicy?.enabled == true }
    private var overview: MemoryOverview? { desk.project == nil ? shelf.overview : scoped }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if enabled { toolbar }
            PageScroll {
                VStack(alignment: .leading, spacing: 15) {
                    if !enabled {
                        MemoryIntroduction()
                    } else {
                        if let message = failure ?? shelf.message { warning(message) }
                        MemoryIndexActivity(shelf: shelf)
                        destination
                    }
                }.padding(.bottom, 28)
            }.id(desk.page)
        }
        .environmentObject(shelf)
        .sheet(isPresented: $desk.comparingExports) {
            DaymarkChangeSheet()
                .onChange(of: model.revision) {
                    if !model.enabled(.memory) { desk.comparingExports = false }
                }
        }
        .sheet(item: $desk.panel) { panel in
            MemorySheet(panel: panel)
                .environmentObject(desk)
                .environmentObject(model)
                .environmentObject(shelf)
        }
        .task(id: "\(desk.project?.uuidString ?? "all")-\(shelf.revision)") {
            scoped = nil
            failure = nil
            guard enabled, let project = desk.project, shelf.overview != nil || !shelf.updating else { return }
            do {
                let value = try await model.memoryJob { try MemoryOverview($0, project: project) }
                if !Task.isCancelled { scoped = value }
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
        .onChange(of: desk.project) {
            desk.entity = nil
            if desk.priorities?.project != desk.project { desk.priorities = nil }
        }
        .onChange(of: model.revision) { _, _ in
            if !enabled { desk.open(.overview) }
            desk.entity = nil
            if let id = desk.project, !model.enabled(.projects)
                || model.memoryPolicy?.providers.contains(.projects) != true
                || model.memoryPolicy?.exclusions.contains(.init(kind: Project.kind, id: id)) == true
                || !model.projects.contains(where: { $0.id == id }) {
                desk.project = nil
                desk.open(.overview)
            }
        }
        .confirmationDialog("Rebuild memory from the approved sources?", isPresented: $rebuilding) {
            Button("Rebuild index", role: .destructive) { model.refreshMemory(rebuild: true) }
        } message: {
            Text("This removes cached vectors and retrieval history. Your original records, corrections and source choices stay on this Mac.")
        }
    }

    @ViewBuilder private var destination: some View {
        switch desk.page {
        case .overview:
            if let overview { MemoryHome(overview: overview) }
            else if shelf.indexing == nil, shelf.updating || failure == nil && shelf.message == nil {
                ProgressView("Checking your sources").frame(maxWidth: .infinity, minHeight: 230)
            }
        case .find: MemorySearch()
        case .following: MemoryFollowingPage().id(desk.project)
        case .atlas:
            MemoryAtlasHost(revision: shelf.revision)
        case .trace: MemoryTracePage(start: desk.entity).id(desk.focusRequest)
        case .timeline, .review: MemoryTimeline(review: desk.page == .review)
        case .conflicts: MemoryConflicts()
        case .log:
            if let target = desk.priorities, target.project == desk.project {
                MemoryPriorityPage(target: target).id(desk.focusRequest)
            } else { MemoryHistory() }
        case .access: MemorySourcesPage()
        }
    }

    private var toolbar: some View {
        ModuleToolbar {
            if desk.page != .overview {
                IconButton("Back to memory overview", "chevron.left") { desk.open(.overview) }
            }
            Menu {
                ForEach(MemoryDestination.allCases) { target in
                    Button(target.rawValue, systemImage: target.symbol) { desk.open(target) }
                }
            } label: {
                Label(desk.page.rawValue, systemImage: desk.page.symbol).fontWeight(.semibold)
            }.menuStyle(.borderlessButton).fixedSize()
            Spacer(minLength: 0)
            if model.enabled(.projects) && model.memoryPolicy?.providers.contains(.projects) == true {
                Picker("Filter by project", selection: $desk.project) {
                    Text("All projects").tag(nil as UUID?)
                    ForEach(model.projects.filter { model.memoryPolicy?.exclusions.contains(.init($0)) != true }) { project in
                        Text(project.name).tag(Optional(project.id))
                    }
                }.labelsHidden().frame(maxWidth: compact ? 125 : 200)
            }
            if shelf.updating {
                ProgressView().controlSize(.small).frame(width: 26)
            } else {
                IconButton("Refresh memory", "arrow.clockwise") { model.refreshMemory() }
            }
            Menu {
                Button("Try Memory", systemImage: "book") { desk.panel = .practice }
                Button("Memory settings", systemImage: "slider.horizontal.3") { desk.panel = .settings }
                Button("Sources & exclusions", systemImage: "books.vertical") { desk.open(.access) }
                Button("Saved copies", systemImage: "externaldrive") { desk.panel = .copies(nil) }
                Button("Entity rules", systemImage: "person.2") { desk.panel = .resolve }
                Divider()
                if model.memoryPolicy?.embedding.usesNetwork == true {
                    Button("Review embedding batch", systemImage: "network") { desk.panel = .vectors }
                }
                Button("Export relationships…", systemImage: "square.and.arrow.up") { desk.panel = .export }
                Button("Compare exports…", systemImage: "rectangle.on.rectangle.angled") { desk.comparingExports = true }
                Button("Rebuild index…", systemImage: "arrow.triangle.2.circlepath") { rebuilding = true }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 16))
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Manage memory").accessibilityLabel("Manage memory")
            Button("Add memory", systemImage: "plus") { desk.panel = .entry }
                .labelStyle(MemoryButtonLabel(compact: compact))
                .buttonStyle(.borderedProminent).controlSize(.large).help("Add memory")
        }
    }

    private func warning(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.amber)
            Text(message).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Settings") { desk.panel = .settings }
        }.padding(12).background(.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct MemoryButtonLabel: LabelStyle {
    var compact: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
            if !compact { configuration.title }
        }
    }
}


/// Isolate render and interaction reads from the desktop's record lock.
private struct MemoryAtlasHost: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    let revision: Int64
    @State private var reader: MemoryService?
    @State private var failure: String?
    var body: some View {
        Group {
            if let reader {
                MemoryAtlas(service: reader, project: desk.project, revision: revision, openSearch: { text, kind in
                    desk.open(.find)
                    desk.query = text
                    desk.category = kind
                }) { desk.inspect($0) }
            } else if let failure { MemoryNotice(failure) }
            else { ProgressView().frame(maxWidth: .infinity, minHeight: 165) }
        }.task(id: model.db.url) {
            failure = nil
            reader = nil
            do { reader = try await model.memoryJob { $0 } }
            catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }
}
