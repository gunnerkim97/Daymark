import SwiftUI
import DaymarkCore

extension RoutineAction {
    var symbol: String {
        switch self {
        case .dayPlan: return "sunrise"
        case .wrapUp: return "moon.stars"
        case .feed: return "dot.radiowaves.left.and.right"
        case .githubStars: return "star"
        case .agent: return "bubble.left.and.bubble.right"
        }
    }

    var tint: Color {
        switch self {
        case .dayPlan: return .amber
        case .wrapUp: return .brand
        case .feed: return .tide
        case .githubStars: return .ink
        case .agent: return .iris
        }
    }

    var template: Routine {
        var item = Routine(title: title, action: self, schedule: .weekdays(minute: self == .wrapUp ? 1020 : 540))
        if self == .feed || self == .githubStars { item.schedule = .daily(minute: 480) }
        if self == .agent { item.enabled = false }
        return item
    }
}

extension Routine {
    func nextLabel(_ now: Date) -> String {
        if status == .running { return "Running" }
        if !enabled { return "Paused" }
        guard let date = nextRun else { return "No next run" }
        if date <= now { return "Due now" }
        let time = date.formatted(date: .omitted, time: .shortened)
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return "Today at " + time }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(date, inSameDayAs: tomorrow) { return "Tomorrow at " + time }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    static func scheduledOrder(_ a: Routine, _ b: Routine) -> Bool {
        if a.enabled != b.enabled { return a.enabled }
        if a.nextRun != b.nextRun { return (a.nextRun ?? .distantFuture) < (b.nextRun ?? .distantFuture) }
        return a.title.localizedStandardCompare(b.title) == .orderedAscending
    }
}

extension RoutineStatus {
    var label: String {
        switch self {
        case .ready: return "Ready"
        case .running: return "Running"
        case .succeeded: return "Complete"
        case .failed: return "Failed"
        case .partial: return "Partial"
        }
    }

    var tint: Color {
        switch self {
        case .ready: return .mutedInk
        case .running: return .brand
        case .succeeded: return .good
        case .failed: return .coral
        case .partial: return .amber
        }
    }
    var symbol: String {
        switch self {
        case .ready: return "clock"
        case .running: return "arrow.triangle.2.circlepath"
        case .succeeded: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        case .partial: return "exclamationmark.triangle.fill"
        }
    }
}

extension PageSection {
    var readingEntryID: UUID? {
        if case .readingEntry(let id) = self { return id }
        return nil
    }
    var showsReading: Bool { self == .readingQueue || readingEntryID != nil }
}

struct RoutinesPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var editing: Routine?
    @State private var deleting: Routine?
    @State private var runConfirmation: Routine?
    @State private var pending: Set<UUID> = []
    @State private var history = false
    private enum Tab { case schedules, history, reading }
    private var reading: Bool { model.enabled(.library) && model.location.section.showsReading }
    private var chosenTab: Binding<Tab> {
        Binding(get: { reading ? .reading : history ? .history : .schedules }, set: { tab in
            if tab == .reading {
                if !reading, model.enabled(.library) { model.go(.routines, section: .readingQueue) }
            } else {
                history = tab == .history
                if reading { model.go(.routines) }
            }
        })
    }
    @State private var expanded: UUID?
    @State private var filterID: UUID?
    @State private var failuresOnly = false
    @State private var category = PageSection.main

    private var jobs: [Routine] { model.items(Routine.self).sorted(by: Routine.scheduledOrder) }
    private var timeline: [RoutineRun] { model.items(RoutineRun.self).sorted { $0.startedAt > $1.startedAt } }
    private var service: RoutineService {
        RoutineService(database: model.db, agentsEnabled: model.enabled(.agents))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ModuleToolbar {
                Picker("Routines", selection: chosenTab) {
                    Text("Schedules").tag(Tab.schedules)
                    Text("History").tag(Tab.history)
                    if model.enabled(.library) { Text("Reading").tag(Tab.reading) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: model.enabled(.library) ? 265 : 177)
                Spacer()
                Button("New routine", systemImage: "plus") {
                    editing = (reading ? RoutineAction.feed : RoutineAction.dayPlan).template
                }
                    .buttonStyle(.borderedProminent)
            }
            if reading {
                ReadingQueuePage(linkedItem: model.location.section.readingEntryID) { action in editing = action.template }
                    .id(model.location.section.readingEntryID)
            } else if history {
                historyPage
            } else if jobs.isEmpty {
                templates
            } else {
                schedules
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: model.location, initial: true) { old, destination in
            expanded = destination.section.showsReading ? nil : destination.id
            category = destination.section.showsReading ? .main : destination.section
            if !old.section.showsReading || destination.section != .main || destination.id != nil {
                history = false
            }
        }
        .sheet(item: $editing) { item in
            RoutineEditor(item) { value in
                history = false
                expanded = value.id
                model.go(.routines, id: value.id)
            }.environmentObject(model)
        }
        .confirmationDialog("Delete this routine?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { item in
            Button("Delete routine", role: .destructive) {
                if model.write({ _ in try service.delete(item.id) }) {
                    if filterID == item.id { filterID = nil }
                    if model.selection == item.id { model.go(.routines) }
                    model.toast("Routine deleted")
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: { item in
            Text("“\(item.title)” and its run history will be removed. Saved notes and agent results will remain.")
        }
        .confirmationDialog("Send this prompt now?",
                            isPresented: Binding(get: { runConfirmation != nil }, set: { if !$0 { runConfirmation = nil } }),
                            titleVisibility: .visible, presenting: runConfirmation) { item in
            Button("Run now") { run(item) }
            Button("Cancel", role: .cancel) { }
        } message: { item in
            Text("“\(item.title)” will use its saved connection and any attached task. API charges or plan limits may apply.")
        }
    }

    private var templates: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 14) {
                Text("Choose a starting point").font(.system(size: 15, weight: .semibold))
                VStack(spacing: 0) {
                    ForEach(RoutineAction.allCases, id: \.self) { action in
                        if action != .dayPlan { Divider().padding(.leading, 50) }
                        Button { editing = action.template } label: {
                            HStack(spacing: 14) {
                                RoutineIcon(action)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(action.title).font(.system(size: 14, weight: .semibold))
                                    Text(action.detail).foregroundStyle(.mutedInk)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(.mutedInk)
                            }.padding(.vertical, 14).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Create a \(action.title) routine")
                    }
                }.panel()
                hint
            }.padding(.bottom, 10)
        }
    }

    private var hint: some View {
        HStack(spacing: 10) {
            Label("Missed runs are combined.", systemImage: "clock")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Button("Background settings", systemImage: "arrow.up.right") {
                model.go(.settings, section: .thisMac)
            }.buttonStyle(.plain).foregroundStyle(.brand)
        }.font(.system(size: 12))
    }

    private var schedules: some View {
        let all = jobs.filter { job in
            switch category {
            case .enabledSchedules: return job.enabled
            case .pausedSchedules: return !job.enabled
            case .latestFailures: return job.status.needsAttention
            default: return true
            }
        }
        let byJob = Dictionary(grouping: timeline, by: \.routineID)
        return ScrollViewReader { proxy in
            PageScroll {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if category != .main {
                        let title = category == .latestFailures ? "Needs attention" : category == .enabledSchedules ? "Active" : "Paused"
                        Button { category = .main } label: {
                            InfoTag(title, symbol: "xmark.circle", color: category == .latestFailures ? .coral : .brand)
                        }.buttonStyle(.plain).help("Show all schedules")
                        if all.isEmpty {
                            Text("No schedules match this filter.").foregroundStyle(.mutedInk)
                        }
                    }
                    ForEach([true, false], id: \.self) { enabled in
                        let items = all.filter { $0.enabled == enabled }
                        if !items.isEmpty {
                            HStack {
                                Text(enabled ? "Up next" : "Paused").font(.system(size: 15, weight: .semibold))
                                Text("\(items.count)").font(.system(size: 12)).foregroundStyle(.mutedInk)
                                Spacer()
                                if enabled {
                                    Text(TimeZone.current.identifier).font(.system(size: 12)).foregroundStyle(.mutedInk)
                                }
                            }
                            ForEach(items) { job in
                                row(job, records: byJob[job.id] ?? []).id(job.id)
                            }
                        }
                    }
                    hint
                }.padding(.bottom, 12)
            }
            .onChange(of: expanded, initial: true) { _, id in if let id { proxy.scrollTo(id) } }
        }
    }

    private func row(_ job: Routine, records: [RoutineRun]) -> some View {
        let active = job.status == .running || pending.contains(job.id)
        let opened = expanded == job.id
        let agentBlocked = job.action == .agent && !model.enabled(.agents)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    expanded = opened ? nil : job.id
                } label: {
                    HStack(spacing: 12) {
                        RoutineIcon(job.action)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(job.title).font(.system(size: 15, weight: .semibold)).lineLimit(opened ? nil : 1)
                                .multilineTextAlignment(.leading)
                            Text(job.nextLabel(model.now)).foregroundStyle(.mutedInk).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: opened ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.mutedInk)
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(opened ? "Hide details" : "Show schedule and latest result")
                Toggle("Run automatically", isOn: Binding(get: { job.enabled }, set: { on in
                    model.write { _ in try service.setEnabled(on, id: job.id) }
                }))
                .toggleStyle(.switch).controlSize(.small).labelsHidden()
                .accessibilityLabel("Run \(job.title) automatically").help(job.enabled ? "Pause schedule" : "Resume schedule")
                if active {
                    ProgressView().controlSize(.small).frame(width: 28, height: 28).accessibilityLabel("Running")
                } else {
                    IconButton("Run now", "play.fill") {
                        if job.action == .agent { runConfirmation = job } else { run(job) }
                    }.disabled(agentBlocked)
                }
                Menu {
                    CopyRecordLink(.routine, job.id)
                    OpenWorkspaceMap(.routine, job.id)
                    Button("Edit routine…", systemImage: "pencil") { editing = job }.disabled(active)
                    Button("Show history", systemImage: "clock") { showHistory(job) }
                    if job.action.readsFeeds && model.enabled(.library) {
                        Button("Show reading list", systemImage: "book") {
                            model.go(.routines, id: job.id, section: .readingQueue)
                        }
                    }
                    Divider()
                    Button("Delete routine…", systemImage: "trash", role: .destructive) { deleting = job }.disabled(active)
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 15)).frame(width: 28, height: 28)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Routine actions").accessibilityLabel("Actions for \(job.title)")
            }

            if agentBlocked {
                Label("Enable Agents in Settings to run this prompt.", systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12)).foregroundStyle(.amber)
            } else if job.status.needsAttention, !opened || records.isEmpty {
                Label(job.summary, systemImage: job.status.symbol).foregroundStyle(job.status.tint)
                    .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            }

            if opened {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 15) {
                        Fact(label: "Schedule", value: job.schedule.label, symbol: "repeat", color: .brand)
                        Divider().frame(height: 30)
                        Fact(label: "Time zone", value: job.timeZoneID, symbol: "globe")
                        if let last = records.first {
                            Divider().frame(height: 30)
                            Fact(label: "Last run", value: last.status.label, symbol: last.status.symbol, color: last.status.tint)
                        }
                    }.padding(.bottom, 6)
                    if job.action.readsFeeds {
                        RoutineSourceSummary(job: job)
                    }
                    if job.action == .agent {
                        let profile = job.profileID.flatMap { model.item(AgentProfile.self, id: $0) }
                        Label(profile?.name ?? "Missing connection", systemImage: "bubble.left.and.bubble.right")
                            .foregroundStyle(.mutedInk)
                        Text(job.prompt).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    } else if job.source.isEmpty {
                        Text(job.action.detail).foregroundStyle(.mutedInk)
                    }
                    if let last = records.first {
                        Divider().padding(.vertical, 3)
                        RoutineHistoryRow(run: last, title: nil)
                    }
                    HStack {
                        Button("Edit…") { editing = job }.disabled(active)
                        if job.action.readsFeeds && model.enabled(.library) {
                            Button("Reading list", systemImage: "book") {
                                model.go(.routines, id: job.id, section: .readingQueue)
                            }
                        }
                        Spacer()
                        Button("Show history", systemImage: "clock") { showHistory(job) }
                            .buttonStyle(.plain).foregroundStyle(.brand)
                    }.padding(.top, 4)
                }.padding(.leading, 2)
            } else {
                HStack(spacing: 8) {
                    InfoTag(job.schedule.label, symbol: "repeat", color: .mutedInk)
                    if job.action.readsFeeds && job.sources.count > 1 {
                        InfoTag("\(job.sources.count) sources", symbol: "square.stack", color: .tide)
                    }
                    if job.status != .ready {
                        InfoTag(job.status.label, symbol: job.status.symbol, color: job.status.tint)
                    }
                    Spacer()
                    if !records.isEmpty {
                        Button { showHistory(job) } label: {
                            RoutineRunStrip(runs: records).frame(height: 20).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Show recent runs")
                    }
                }
            }
        }.panel(padding: 16)
    }

    private func showHistory(_ job: Routine) {
        filterID = job.id
        failuresOnly = false
        history = true
    }

    private var historyPage: some View {
        let jobNames = Dictionary(uniqueKeysWithValues: jobs.map { ($0.id, $0.title) })
        let records = timeline.filter { (filterID == nil || $0.routineID == filterID) && (!failuresOnly || $0.status.needsAttention) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Routine", selection: $filterID) {
                    Text("All routines").tag(nil as UUID?)
                    ForEach(jobs) { item in Text(item.title).tag(Optional(item.id)) }
                }.labelsHidden().frame(maxWidth: 215)
                Spacer()
                Toggle("Needs attention", isOn: $failuresOnly).toggleStyle(.checkbox)
            }
            if records.isEmpty {
                EmptyPanel(failuresOnly ? "No issues" : "No runs yet", symbol: "clock",
                           message: failuresOnly ? "Clear the filter to see other runs." : "Run a routine manually or wait for the next scheduled time.").panel()
            } else {
                PageScroll {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(records) { run in
                            if records.first?.id != run.id { Divider() }
                            RoutineHistoryRow(run: run, title: jobNames[run.routineID] ?? "Routine")
                                .padding(.vertical, 14)
                        }
                    }.panel()
                }
            }
        }
    }

    private func run(_ job: Routine) {
        guard pending.insert(job.id).inserted else { return }
        Task {
            defer { pending.remove(job.id); model.reload() }
            do {
                let result = try await service.run(job.id)
                if result.status == .failed { model.toast("Routine failed. " + result.summary) }
                else { model.toast(result.summary) }
                if model.page == .routines { expanded = job.id }
            } catch { model.report(error) }
        }
    }
}

private struct RoutineHistoryRow: View {
    @EnvironmentObject private var model: Workspace
    let run: RoutineRun
    let title: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title { Text(title).font(.system(size: 14, weight: .semibold)) }
            HStack(spacing: 8) {
                InfoTag(run.status.label, symbol: run.status.symbol, color: run.status.tint, dense: true)
                InfoTag(run.scheduled ? "Scheduled" : "Manual", symbol: run.scheduled ? "clock" : "play",
                        color: .mutedInk, dense: true)
                Spacer(minLength: 4)
                Text(run.startedAt.formatted(date: .abbreviated, time: .shortened)).monospacedDigit()
            }.font(.system(size: 12)).foregroundStyle(.mutedInk)
            if run.summary != run.status.label {
                Text(run.summary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if let reports = run.sourceReports {
                RoutineFeedStats(reports: reports)
            }
            if let id = run.noteID {
                if model.item(Note.self, id: id) == nil {
                    Text("The saved note was removed.").foregroundStyle(.mutedInk)
                } else if model.enabled(.library) {
                    Button("Open note", systemImage: "doc.text") { model.go(.library, id: id) }
                        .buttonStyle(.plain).foregroundStyle(.brand)
                } else {
                    Text("Enable Library to read the note.").foregroundStyle(.mutedInk)
                }
            }
            if let id = run.agentRunID, model.enabled(.agents), model.item(AgentRun.self, id: id) != nil {
                Button("Open agent run", systemImage: "bubble.left.and.bubble.right") { model.go(.agents, id: id) }
                    .buttonStyle(.plain).foregroundStyle(.brand)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
