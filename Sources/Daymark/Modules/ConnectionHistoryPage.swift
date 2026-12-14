import SwiftUI
import DaymarkCore

extension ConnectionReport.Length {
    var label: String {
        switch self {
        case .all: "All replies"
        case .under500: "Under 500 tokens"
        case .from500: "500–1,999 tokens"
        case .from2000: "2,000+ tokens"
        }
    }
}

enum ConnectionFormat {
    static func number(_ value: Double?) -> String {
        value?.formatted(.number.precision(.fractionLength(0...1))) ?? "—"
    }
    static func duration(_ seconds: Double?) -> String {
        guard let seconds else { return "—" }
        if seconds < 1 { return "<1s" }
        // Round to the displayed precision before splitting minutes and seconds.
        let rounded = (seconds * 10).rounded(.toNearestOrEven) / 10
        if rounded < 60 { return number(rounded) + "s" }
        let mins = (rounded / 60).rounded(.down)
        return number(mins) + "m " + number(rounded - mins * 60) + "s"
    }
    static func model(_ id: String) -> String { id.isEmpty ? "Unreported model" : id }
}

struct ConnectionSelection: Hashable {
    let profile: UUID
    let model: String?
    let filter: ConnectionReport.Filter

    init(_ profile: UUID, _ filter: ConnectionReport.Filter = .all, model: String? = nil) {
        self.profile = profile
        self.model = model
        self.filter = filter
    }
}

struct ConnectionHistoryPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var period = ConnectionReport.Period.month
    @State private var role: AgentRole?
    @State private var length = ConnectionReport.Length.all
    @State private var taskID: UUID?
    @State private var choosingTask = false
    @State private var runID: UUID?
    @State private var explaining = false
    @State private var selected: ConnectionSelection?
    @State private var snapshot: Snapshot?
    let close: () -> Void

    init(initial: ConnectionSelection? = nil, close: @escaping () -> Void) {
        self.close = close
        _selected = State(initialValue: initial)
    }

    private struct Query: Equatable {
        let period: ConnectionReport.Period
        let role: AgentRole?
        let length: ConnectionReport.Length
        let taskID: UUID?
        let runs: UUID?
        let profiles: UUID?
        let date: Date
        let zone: TimeZone
    }
    private struct Snapshot {
        let query: Query
        let report: ConnectionReport
        let index: [UUID: AgentRun]
        let lastUsed: [UUID: Date]
        let hasHistory: Bool
        let duplicateNames: Set<String>
    }

    var body: some View {
        let task = model.enabled(.tasks) ? taskID.flatMap { model.item(WorkItem.self, id: $0) } : nil
        let query = Query(period: period, role: role, length: length, taskID: task?.id,
                          runs: model.stamp(AgentRun.self),
                          profiles: model.stamp(AgentProfile.self), date: Calendar.current.startOfDay(for: model.now),
                          zone: .current)
        Group {
            if let selected, let report = snapshot?.report,
               let group = report.groups.first(where: { $0.id == selected.profile }) {
                ConnectionAttempts(group: group, selection: selected, role: role, period: period, length: length,
                                   index: snapshot?.index ?? [:], task: task,
                                   showID: snapshot?.duplicateNames.contains(group.name) == true, runID: $runID) {
                    self.selected = nil
                    runID = nil
                }.id(selected)
            } else {
                GeometryReader { frame in
                    VStack(alignment: .leading, spacing: 12) {
                        filters(frame.size.width)
                        if let task {
                            HStack {
                                InfoTag(task.title, symbol: "checklist", color: .brand).help(task.title)
                                Button("Clear task") { taskID = nil }.buttonStyle(.plain).foregroundStyle(.brand).fixedSize()
                            }
                        }
                        if let snapshot, snapshot.query == query {
                            report(snapshot.report, width: frame.size.width)
                        } else {
                            ProgressView("Reading local runs…").frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
            }
        }
        .onChange(of: task?.id) { _, after in
            if after == nil {
                taskID = nil
                selected = nil
                runID = nil
            }
        }
        .task(id: query) {
            let runs = model.items(AgentRun.self)
            let profiles = model.items(AgentProfile.self)
            let worker = Task.detached(priority: .userInitiated) {
                let report = ConnectionReport(runs: runs, profiles: profiles, period: query.period, role: query.role,
                                              length: query.length, taskID: query.taskID, now: query.date)
                let index = Dictionary(runs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                var lastUsed: [UUID: Date] = [:]
                var hasHistory = false
                for run in runs where run.profileID != nil && run.provider != .external {
                    hasHistory = true
                    guard let id = run.taskID else { continue }
                    lastUsed[id] = max(lastUsed[id] ?? .distantPast, run.createdAt)
                }
                let duplicates = Dictionary(grouping: report.groups, by: \.name).filter { $0.value.count > 1 }.keys
                return Snapshot(query: query, report: report, index: index, lastUsed: lastUsed,
                                hasHistory: hasHistory, duplicateNames: Set(duplicates))
            }
            let computed = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            if let selected, !computed.report.groups.contains(where: { $0.id == selected.profile }) {
                self.selected = nil
                runID = nil
            }
            if let runID, computed.index[runID] == nil { self.runID = nil }
            snapshot = computed
        }
    }

    @ViewBuilder private func filters(_ width: CGFloat) -> some View {
        ModuleToolbar {
            Button("Connections", systemImage: "chevron.left", action: close).keyboardShortcut("[")
            if width >= 490 { Text("History").font(.system(size: 16, weight: .semibold)) }
            Spacer(minLength: 4)
            Picker("Period", selection: $period) {
                Text("7 days").tag(ConnectionReport.Period.week)
                Text("30 days").tag(ConnectionReport.Period.month)
                Text("All time").tag(ConnectionReport.Period.all)
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
            IconButton("How to read connection history", "info.circle") { explaining = true }
                .popover(isPresented: $explaining) { explanation }
        }
        HStack(spacing: 10) {
            Picker("Role", selection: $role) {
                Text("All roles").tag(nil as AgentRole?)
                ForEach(AgentRole.allCases, id: \.self) { value in
                    Label(value.label, systemImage: value.symbol).tag(Optional(value))
                }
            }.fixedSize()
            if model.enabled(.tasks), let lastUsed = snapshot?.lastUsed, !lastUsed.isEmpty {
                Group {
                    if width < 475 {
                        IconButton("Compare connections on the same task", "checklist") { choosingTask = true }
                    } else {
                        Button("Task…", systemImage: "checklist") { choosingTask = true }
                            .help("Compare connections on the same task").fixedSize()
                    }
                }.popover(isPresented: $choosingTask) {
                    ConnectionTaskChooser(lastUsed: lastUsed) { id in
                        choosingTask = false
                        taskID = id
                    }
                }
            }
            Spacer(minLength: 3)
            if width >= 570 { Text("Timing sample") }
            Picker("Timing sample", selection: $length) {
                ForEach(ConnectionReport.Length.allCases, id: \.self) { size in
                    Text(size.label).tag(size)
                }
            }.labelsHidden().fixedSize().help("Limit time comparisons by reported output tokens. All outcomes stay visible.")
        }
    }

    @ViewBuilder private func report(_ value: ConnectionReport, width: CGFloat) -> some View {
        if value.groups.isEmpty {
            VStack(spacing: 14) {
                EmptyPanel("No connection history", symbol: "chart.bar.xaxis",
                           message: "This view uses Daymark runs that meet the selected filters. External workers and imported sessions stay separate.")
                    .fixedSize(horizontal: false, vertical: true)
                if snapshot?.hasHistory == true, period != .all || role != nil || taskID != nil {
                    Button("Show all history") {
                        period = .all
                        role = nil
                        length = .all
                        taskID = nil
                    }
                } else {
                    Button("Back to connections", action: close)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            PageScroll {
                LazyVStack(alignment: .leading, spacing: 13) {
                    if value.sampled == 0, length != .all {
                        HStack {
                            Text("No timings in this reply size.").foregroundStyle(.mutedInk)
                            Spacer()
                            Button("Use all replies") { length = .all }
                        }.padding(.vertical, 3)
                    }
                    ForEach(value.groups) { group in
                        ConnectionOutcomeCard(group: group, longest: value.longestMedian, width: width,
                                              showID: snapshot?.duplicateNames.contains(group.name) == true) {
                            if model.enabled(.agents) { selected = $0 }
                        }
                    }
                    Label("Based on local runs. Larger replies can take longer.", systemImage: "info.circle")
                        .foregroundStyle(.mutedInk).font(.system(size: 12)).padding(.leading, 3)
                }.padding(.bottom, 14)
            }
        }
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Reading the history").font(.headline)
            Text("The period uses each run’s creation day in your current time zone. A retry counts separately. For a closer comparison, choose one task and role.")
            Text("Each connection shows all attempts by outcome. Failures can include local setup problems. A recorded model name can differ from the connection’s current setting.")
            Text("Median time uses the start and finish of completed runs, grouped by their recorded model. The sample shows how many have usable times and fit the selected reply size.")
            Text("Median output uses reported output tokens in the timing sample. A size filter requires that count. Timing and length cannot measure answer quality.")
        }.fixedSize(horizontal: false, vertical: true).padding(17).frame(width: 350)
    }
}

struct ConnectionTaskChooser: View {
    @EnvironmentObject private var model: Workspace
    let lastUsed: [UUID: Date]
    let choose: (UUID) -> Void
    @State private var search = ""
    @FocusState private var focused: Bool

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates = model.enabled(.tasks) ? model.items(WorkItem.self).filter {
            lastUsed[$0.id] != nil && (query.isEmpty || $0.title.localizedStandardContains(query))
        }.sorted {
            if lastUsed[$0.id] == lastUsed[$1.id] { return $0.id.uuidString < $1.id.uuidString }
            return (lastUsed[$0.id] ?? .distantPast) > (lastUsed[$1.id] ?? .distantPast)
        } : []
        VStack(alignment: .leading, spacing: 9) {
            Text("Compare runs on one task").font(.headline)
            TextField("Find a task with runs", text: $search).focused($focused)
                .onSubmit { if candidates.count == 1, let first = candidates.first { select(first.id) } }
            if candidates.isEmpty {
                Text("No matching tasks").foregroundStyle(.mutedInk)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(candidates) { task in
                            Button { select(task.id) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(task.isDone ? .good : .mutedInk)
                                    Text(task.title).lineLimit(2).multilineTextAlignment(.leading)
                                    Spacer(minLength: 2)
                                    if let day = task.day {
                                        Text(day.formatted(date: .abbreviated, time: .omitted))
                                            .font(.caption).foregroundStyle(.mutedInk).fixedSize()
                                    }
                                }.padding(.vertical, 7).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }.padding(16).frame(width: 345, height: 266).onAppear { focused = true }
    }

    private func select(_ id: UUID) {
        guard model.enabled(.tasks), model.enabled(.agents), model.item(WorkItem.self, id: id) != nil else { return }
        choose(id)
    }
}
