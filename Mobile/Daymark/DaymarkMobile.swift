import SwiftUI

@main
struct DaymarkMobile: App {
    @State private var store: PocketStore?
    @State private var error: String?
    @Environment(\.scenePhase) private var phase

    init() { PocketTaskAlerts.install() }

    var body: some Scene {
        WindowGroup {
            Group {
                if let store {
                    PocketRoot().environmentObject(store)
                        .defaultAppStorage(settings)
                        .task(id: phase) {
                            guard phase == .active else { return }
                            while !Task.isCancelled {
                                store.tick()
                                do { try await Task.sleep(for: .milliseconds(500)) } catch { break }
                            }
                        }
                } else if let error {
                    ContentUnavailableView {
                        Label("Couldn’t open Daymark", systemImage: "externaldrive.badge.exclamationmark")
                    } description: { Text(error) } actions: {
                        Button("Try again") { open() }
                    }
                } else { ProgressView().task { open() } }
            }
            .onChange(of: phase) {
                if phase == .active || phase == .background { DeviceSync.shared.background(phase == .background) }
            }
        }
    }

    private var settings: UserDefaults {
        #if DEBUG
        if ProcessInfo.processInfo.environment["DAYMARK_MOBILE_PREVIEW"] == "1" {
            return Self.previewSettings
        }
        #endif
        return .standard
    }

    #if DEBUG
    private static let previewSettings: UserDefaults = {
        let name = "app.daymark.mobile.preview"
        let preferences = UserDefaults(suiteName: name)!
        preferences.removePersistentDomain(forName: name)
        return preferences
    }()
    #endif

    private func open() {
        do {
            #if DEBUG
            // Preview runs are opt-in and cannot open or pair the real workspace.
            if ProcessInfo.processInfo.environment["DAYMARK_MOBILE_PREVIEW"] == "1" {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                let db = try Database(url: folder.appendingPathComponent("Sample.sqlite"))
                try PocketStore.sample(db)
                store = try PocketStore(database: db)
                return
            }
            #endif
            let db = try Database()
            store = try PocketStore(database: db)
            DeviceSync.shared.attach(db)
        } catch { self.error = error.localizedDescription }
    }
}

enum PocketPage: String, CaseIterable, Identifiable, Hashable {
    case dashboard, tasks, planner, library, projects, habits, diary, focus, map, settings
    var id: String { rawValue }
    var label: String {
        switch self {
        case .dashboard: "Today"
        case .map: "Connections"
        case .library: "Notes"
        default: rawValue.capitalized
        }
    }
    var symbol: String {
        switch self {
        case .dashboard: "square.grid.2x2.fill"
        case .tasks: "checklist"
        case .planner: "calendar"
        case .library: "doc.text.fill"
        case .projects: "folder.fill"
        case .habits: "leaf.fill"
        case .diary: "book.closed.fill"
        case .focus: "timer"
        case .map: "point.3.connected.trianglepath.dotted"
        case .settings: "gearshape.fill"
        }
    }
    var color: Color {
        switch self {
        case .library: .orange
        case .diary: .purple
        case .focus: .pink
        case .habits: .green
        case .projects, .map: .teal
        case .planner: .cyan
        case .settings: .secondary
        default: .accentColor
        }
    }
    static let tabs: [Self] = [.dashboard, .tasks, .planner, .library]
    static let additional = allCases.filter { !tabs.contains($0) }
}

private struct PocketRoot: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.horizontalSizeClass) private var width
    @State private var current: PocketPage? = .dashboard
    @State private var stack = [PocketPage]()
    @State private var find = false
    @State private var syncing = false
    @State private var create = false
    @State private var quickAdd = false
    @State private var columns: NavigationSplitViewVisibility = .all

    var body: some View {
        Group {
            if width == .regular {
                NavigationSplitView(columnVisibility: $columns) {
                    List(selection: $current) {
                        Section("Plan") { ForEach(PocketPage.tabs) { page in side(page) } }
                        Section("Workspace") { ForEach(PocketPage.additional) { page in side(page) } }
                    }
                    .navigationTitle("Daymark")
                    .listStyle(.sidebar)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Search", systemImage: "magnifyingglass") { find = true }
                        }
                    }
                    .safeAreaInset(edge: .bottom) {
                        PocketSyncButton { syncing = true }
                            .padding().background(.bar)
                    }
                } detail: {
                    NavigationStack { page(current ?? .dashboard) }.id(current)
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                TabView(selection: Binding(get: { current.flatMap { PocketPage.tabs.contains($0) ? $0 : nil } ?? .settings },
                                           set: { current = $0; stack = [] })) {
                    ForEach(PocketPage.tabs) { screen in
                        NavigationStack { page(screen) }.tag(screen)
                            .tabItem { Label(screen.label, systemImage: screen.symbol) }
                    }
                    NavigationStack(path: $stack) {
                        List {
                            ForEach(PocketPage.additional) { screen in side(screen) }
                            PocketSyncButton { syncing = true }
                        }
                        .navigationTitle("More")
                        .navigationDestination(for: PocketPage.self) { page($0) }
                    }
                    .tag(PocketPage.settings).tabItem { Label("More", systemImage: "ellipsis.circle") }
                }
            }
        }
        .background {
            Group {
                Button("Search Daymark") { find = true }.keyboardShortcut("k")
                Button("Add task") { create = true }.keyboardShortcut("n")
                if current != .tasks {
                    Button("Quick add") { quickAdd = true }.keyboardShortcut("n", modifiers: [.command, .shift])
                }
            }.hidden()
        }
        .pocketTaskAlerts()
        .sheet(isPresented: $find) { PocketFind() }
        .sheet(isPresented: $quickAdd) { PocketQuickAdd(today: current == .dashboard) }
        .sheet(isPresented: $syncing) { DeviceSyncSettings() }
        .sheet(isPresented: $create) { PocketTaskEditor(task: WorkItem(title: ""), isNew: true, scheduledFor: store.now) }
        .alert("Daymark", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
            Button("OK") { store.message = nil }
        } message: { Text(store.message ?? "") }
        .onAppear {
            #if DEBUG
            let env = ProcessInfo.processInfo.environment
            if env["DAYMARK_MOBILE_PREVIEW"] == "1" {
                if env["DAYMARK_MOBILE_PEER_TRIAL"] == "1" {
                    if env["DAYMARK_PEER_SCREEN"] == "1" { show(.tasks) }
                    PocketSyncTrial.run(store)
                    return
                }
                if env["DAYMARK_MOBILE_PAGE"] == "quickAdd" { quickAdd = true }
                if env["DAYMARK_MOBILE_CHECKS"] == "1" { PocketChecks.run(store); return }
                if env["DAYMARK_MOBILE_PAGE"] == "sync" { syncing = true }
                if let destination = PocketPage(rawValue: env["DAYMARK_MOBILE_PAGE"] ?? "") { show(destination) }
                if env["DAYMARK_MOBILE_PAGE"] == "search" { find = true }
            }
            #endif
        }
    }

    private func show(_ goal: PocketPage) {
        if width != .regular, !PocketPage.tabs.contains(goal) {
            current = .settings
            stack = [goal]
        } else {
            current = goal
            stack = []
        }
    }

    private func side(_ page: PocketPage) -> some View {
        NavigationLink(value: page) {
            Label { Text(page.label) } icon: { Image(systemName: page.symbol).foregroundStyle(width == .regular && current == page ? Color.white : page.color) }
        }.accessibilityIdentifier("page." + page.id)
    }

    @ViewBuilder private func page(_ page: PocketPage) -> some View {
        switch page {
        case .dashboard: PocketHome(open: show, search: { find = true }, create: { create = true }, quickAdd: { quickAdd = true })
        case .tasks: PocketTasks()
        case .planner: PocketPlanner()
        case .projects: PocketProjects()
        case .library: PocketLibrary()
        case .diary: PocketDiary()
        case .habits: PocketHabits()
        case .map: PocketMap()
        case .focus: PocketFocus()
        case .settings:
            List {
                Section { PocketSyncButton { syncing = true } }
                PocketTaskAlertSettings()
                Section("Dashboard") {
                    NavigationLink("Choose widgets") { PocketWidgets() }
                }
                Section("About") {
                    LabeledContent("Daymark", value: "1.0")
                    Text("Records stay on this device until you pair it and select categories. Focus timers, drafts and widget positions are local.")
                        .foregroundStyle(.secondary)
                }
            }.navigationTitle("Settings")
        }
    }
}

private struct PocketSyncButton: View {
    @ObservedObject var sync = DeviceSync.shared
    let show: () -> Void
    var body: some View {
        Button(action: show) {
            HStack {
                Image(systemName: "arrow.triangle.2.circlepath")
                VStack(alignment: .leading) {
                    Text("Sync devices").fontWeight(.medium)
                    Text(sync.summary).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                if !sync.status.conflicts.isEmpty {
                    Text("\(sync.status.conflicts.count)").font(.caption.bold()).padding(6)
                        .background(.orange.opacity(0.14), in: Circle())
                }
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }
        }
    }
}
