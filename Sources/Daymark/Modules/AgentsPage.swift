import SwiftUI
import DaymarkCore

private enum AgentTab: String, CaseIterable {
    case runs = "Runs", status = "Status", team = "Team", usage = "Usage", connections = "Connections"
}

private enum AgentFilter: String, CaseIterable {
    case all = "All runs", active = "In progress", blocked = "Needs you", complete = "Complete", failed = "Failed", cancelled = "Cancelled"
    func includes(_ status: AgentStatus) -> Bool {
        switch self {
        case .all: return true
        case .active: return !status.isTerminal && status != .blocked
        case .blocked: return status == .blocked
        case .complete: return status == .completed
        case .failed: return status == .failed
        case .cancelled: return status == .cancelled
        }
    }
}

extension AgentStatus {
    var tint: Color {
        switch self {
        case .running: return .brand
        case .blocked: return .amber
        case .awaitingWorker: return .tide
        case .cancelled, .queued: return .mutedInk
        case .completed: return .good
        case .failed: return .coral
        }
    }
    var symbol: String {
        switch self {
        case .running: return "waveform"
        case .blocked: return "hand.raised.fill"
        case .awaitingWorker: return "arrowshape.turn.up.left"
        case .queued: return "clock"
        case .cancelled: return "stop.circle"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        }
    }
    var sortOrder: Int { self == .blocked ? 0 : isTerminal ? 2 : 1 }
}

extension AgentRun {
    static func attentionOrder(_ lhs: AgentRun, _ rhs: AgentRun) -> Bool {
        if lhs.status.sortOrder != rhs.status.sortOrder { return lhs.status.sortOrder < rhs.status.sortOrder }
        return lhs.updatedAt > rhs.updatedAt
    }

    @MainActor func taskTitle(in model: Workspace) -> String? {
        guard model.enabled(.tasks), let taskID else { return nil }
        return model.item(WorkItem.self, id: taskID)?.title
    }
}

struct AgentActivityLabel: View {
    let status: AgentStatus
    var body: some View {
        InfoTag(status.label, symbol: status.symbol, color: status.tint).fixedSize()
    }
}

struct AgentsWidget: View {
    @EnvironmentObject private var model: Workspace

    private func sharedTask(_ active: [AgentRun]) -> WorkItem? {
        guard active.count >= 2, model.enabled(.tasks), let id = active.first?.taskID,
              active.allSatisfy({ $0.taskID == id }) else { return nil }
        return model.dependencies.items[id]
    }

    var body: some View {
        let runs = model.items(AgentRun.self).sorted(by: AgentRun.attentionOrder)
        let active = runs.filter { !$0.status.isTerminal }
        let blocked = active.filter { $0.status == .blocked }
        let profiles = model.items(AgentProfile.self)
        if runs.isEmpty {
            Button { model.go(.agents, section: profiles.isEmpty ? .connections : .main) } label: {
                VStack(spacing: 10) {
                    Image(systemName: "bubble.left.and.text.bubble.right")
                        .font(.system(size: 24, weight: .medium)).foregroundStyle(.iris)
                    Text(profiles.isEmpty ? "Choose a model" : "Start a run")
                        .font(.system(size: 15, weight: .semibold))
                    Text(profiles.isEmpty ? "Use your own local server, API key or coding tool." : "Ask for a plan, a review or a first draft.")
                        .foregroundStyle(.mutedInk).lineLimit(3)
                        .multilineTextAlignment(.center).frame(maxWidth: 230)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            }.buttonStyle(.plain)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Button { model.go(.agents, section: .activeAgents) } label: {
                        Label("\(active.count - blocked.count) in progress", systemImage: "waveform").foregroundStyle(.iris)
                    }.buttonStyle(.plain)
                    Spacer()
                    Button { model.go(.agents, section: .waitingAgents) } label: {
                        Text(blocked.count == 1 ? "1 needs you" : "\(blocked.count) need you")
                            .foregroundStyle(blocked.isEmpty ? Color.mutedInk : .amber)
                    }.buttonStyle(.plain)
                }.font(.system(size: 12, weight: .medium)).monospacedDigit()
                let shared = sharedTask(active)
                if let shared {
                    Button { model.editTask(shared) } label: {
                        HStack(spacing: 6) {
                            Label(shared.title, systemImage: "link").font(.system(size: 13, weight: .semibold))
                                .lineLimit(2).multilineTextAlignment(.leading)
                            Spacer(minLength: 2)
                            if active.count > 2 { InfoTag("\(active.count) runs", color: .iris, dense: true) }
                        }.frame(minHeight: 31).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Open \(shared.title)")
                }
                ForEach(runs.prefix(shared == nil ? 3 : 2)) { run in
                    Button { model.go(.agents, id: run.id) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: run.status.symbol).foregroundStyle(run.status.tint).frame(width: 16)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    InfoTag(run.teamMemberName ?? run.agent, color: .iris, dense: true)
                                        .frame(maxWidth: 96, alignment: .leading)
                                    if shared != nil {
                                        Text(run.provider == .external ? run.title : run.role.label)
                                            .font(.system(size: 12)).foregroundStyle(.mutedInk).lineLimit(1)
                                    } else {
                                        Text(run.taskTitle(in: model) ?? run.title).fontWeight(.medium).lineLimit(1)
                                    }
                                }
                                Text(run.summary).font(.system(size: 12)).foregroundStyle(.mutedInk)
                                    .lineLimit(2).multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                        }.frame(height: 54).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .help("\(run.teamMemberName ?? run.agent)\n\(run.status.label)\n\(run.summary)")
                        .accessibilityLabel("\(run.teamMemberName ?? run.agent), \(run.status.label), \(run.title), \(run.summary)")
                }
                Spacer(minLength: 0)
            }
        }
    }
}

struct AgentsPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var tab: AgentTab = .runs
    @State private var filter: AgentFilter = .all
    @State private var search = ""
    @State private var composing = false
    @State private var draft = AgentRequest(prompt: "")
    @State private var connection: AgentProfile?
    @State private var detailID: UUID?
    @State private var grouped = true
    @State private var statusTask: UUID?

    private var profiles: [AgentProfile] { model.items(AgentProfile.self) }
    private var runs: [AgentRun] { model.items(AgentRun.self).sorted(by: AgentRun.attentionOrder) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let detailID, let run = model.item(AgentRun.self, id: detailID) {
                AgentDetail(run: run, back: closeDetails, retry: startComposing)
                    .id(run.id)
            } else {
                ModuleToolbar {
                    Picker("Agents", selection: $tab) {
                        ForEach(AgentTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 428)
                    Spacer(minLength: 0)
                    if tab == .team || tab == .status {
                        EmptyView()
                    } else if tab == .connections || profiles.isEmpty {
                        AgentProviderMenu { connection = AgentProfile(provider: $0) }
                    } else {
                        Button("New run", systemImage: "plus") { startComposing(AgentRequest(prompt: "")) }
                            .buttonStyle(.borderedProminent)
                    }
                }
                switch tab {
                case .status: WorkerStatusPage(runs: runs, taskID: $statusTask)
                case .team: TeamPage()
                case .connections: AgentConnections(profiles: profiles, edit: { connection = $0 })
                case .usage: MeterUsage(runs: runs)
                case .runs:
                    if runs.isEmpty {
                        AgentGettingStarted(profiles: profiles, compose: startComposing, connect: { connection = $0 })
                    } else { activity }
                }
            }
        }
        .onChange(of: tab) { old, new in
            guard model.page == .agents, detailID == nil else { return }
            if old == .status && new != .status && model.location.section == .workerStatus {
                let section: PageSection = switch new {
                case .usage: .agentUsage
                case .team: .agentTeam
                case .connections: .connections
                default: .main
                }
                model.location = Location(page: .agents, section: section)
            }
        }
        .sheet(item: $connection) { profile in AgentConnectionEditor(profile: profile) { _ in } }
        .sheet(isPresented: $composing) { AgentComposer(draft: draft, offersBriefing: true) }
        .onChange(of: model.location, initial: true) { _, destination in
            detailID = nil
            switch destination.section {
            case .workerStatus:
                tab = .status
                statusTask = model.enabled(.tasks) ? destination.id : nil
                return
            case .agentTeam: tab = .team
            case .agentUsage, .agentUsageModel: tab = .usage
            case .activeAgents: tab = .runs; filter = .active; search = ""
            case .waitingAgents: tab = .runs; filter = .blocked; search = ""
            case .connections: tab = .connections
            default:
                if destination.id == nil { tab = .runs; filter = .all }
            }
            guard let id = destination.id else { return }
            if model.item(AgentRun.self, id: id) != nil { detailID = id }
            else if runs.contains(where: { $0.teamBatchID == id }) { tab = .team }
            else if model.enabled(.tasks), model.item(WorkItem.self, id: id) != nil {
                startComposing(AgentRequest(prompt: "", role: .planner, taskID: id))
            } else if model.enabled(.library), model.item(Note.self, id: id) != nil {
                startComposing(AgentRequest(prompt: "", role: .researcher, noteIDs: [id]))
            }
        }
    }

    private func startComposing(_ request: AgentRequest) {
        draft = request
        composing = true
    }

    private func closeDetails() {
        let batch = tab == .team ? runs.first(where: { $0.id == detailID })?.teamBatchID : nil
        detailID = nil
        if tab == .status { model.go(.agents, id: statusTask, section: .workerStatus) }
        else { model.go(.agents, id: batch) }
    }

    private var activity: some View {
        let matching = runs.filter { run in
            filter.includes(run.status) && (search.isEmpty ||
                [run.agent, run.teamMemberName ?? "", run.title, run.model, run.taskTitle(in: model) ?? "", run.summary]
                    .contains { $0.localizedStandardContains(search) })
        }
        return VStack(spacing: 14) {
            HStack(spacing: 10) {
                TextField("Find a task or agent", text: $search)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 300)
                Spacer(minLength: 0)
                Picker("Status", selection: $filter) {
                    ForEach(AgentFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().fixedSize()
                Toggle(isOn: $grouped) {
                    Label("Group by task", systemImage: "rectangle.3.group")
                }.labelStyle(.iconOnly).toggleStyle(.button).help("Group by task")
            }
            if matching.isEmpty {
                EmptyPanel("No matching runs", symbol: "magnifyingglass", message: "Change the status or search for a different task.")
            } else {
                PageScroll {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if grouped {
                            let groups = AgentGroup.groups(matching)
                            let largest = groups.lazy.map { $0.runs.count }.max() ?? 0
                            ForEach(groups) { group in
                                AgentGroupPanel(group: group, largest: largest)
                            }
                        } else {
                            ForEach(matching) { run in AgentRunRow(run: run).panel(padding: 15) }
                        }
                    }.padding(.bottom, 10)
                }
            }
        }
    }
}

private struct AgentGroup: Identifiable {
    let id: UUID?
    var runs: [AgentRun]

    static func groups(_ runs: [AgentRun]) -> [Self] {
        var positions = [UUID?: Int]()
        var result = [Self]()
        for run in runs {
            if let index = positions[run.taskID] {
                result[index].runs.append(run)
            } else {
                positions[run.taskID] = result.count
                result.append(Self(id: run.taskID, runs: [run]))
            }
        }
        return result
    }
}

private struct AgentGroupPanel: View {
    @EnvironmentObject private var model: Workspace
    let group: AgentGroup
    let largest: Int
    @State private var expanded = false
    var body: some View {
        let task = group.id.flatMap { model.item(WorkItem.self, id: $0) }
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if let task, model.enabled(.tasks) {
                    Button { model.editTask(task) } label: {
                        Label(task.title, systemImage: "link").lineLimit(1)
                        if task.isDone { InfoTag("Done", color: .good, dense: true) }
                    }.buttonStyle(.plain).help("Open task")
                } else {
                    Text(group.id == nil ? "Independent runs" : "Linked task unavailable")
                }
                Spacer(minLength: 6)
                if let task, model.enabled(.tasks) {
                    Button("Status", systemImage: "waveform") {
                        model.go(.agents, id: task.id, section: .workerStatus)
                    }.buttonStyle(.plain).foregroundStyle(.brand).fixedSize().font(.callout)
                }
                CountWithUnit(group.runs.count, "run", "runs", largest: largest)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
            }.font(.system(size: 15, weight: .semibold))
            ForEach(group.runs.prefix(expanded ? group.runs.count : 5)) { run in
                Divider()
                AgentRunRow(run: run, parentTitle: model.enabled(.tasks) ? task?.title : nil)
            }
            if group.runs.count > 5 {
                Button(expanded ? "Show fewer" : "Show all \(group.runs.count) runs") { expanded.toggle() }
                    .buttonStyle(.plain).foregroundStyle(.brand)
            }
        }.panel()
    }
}

private struct AgentRunRow: View {
    @EnvironmentObject private var model: Workspace
    let run: AgentRun
    var parentTitle: String? = nil
    @State private var hover = false

    var body: some View {
        Button { model.go(.agents, id: run.id) } label: {
            HStack(spacing: 13) {
                VStack(alignment: .leading, spacing: 6) {
                    let repeatTitle = parentTitle == run.title
                    if !repeatTitle { Text(run.title).fontWeight(.semibold).lineLimit(1) }
                    Text(run.summary).font(.system(size: 13, weight: repeatTitle ? .medium : .regular))
                        .foregroundStyle(repeatTitle ? Color.ink : Color.mutedInk).lineLimit(2)
                        .multilineTextAlignment(.leading)
                    TagFlow {
                        if let name = run.teamMemberName { InfoTag(name, symbol: "person.fill", dense: true) }
                        if run.provider != .external {
                            InfoTag(run.role.label, symbol: run.role.symbol, color: .iris, dense: true)
                        }
                        InfoTag(run.agent, symbol: run.provider.isLocal ? "desktopcomputer" :
                                    run.provider.isCLI || run.provider == .external ? "terminal" : "cloud", color: .mutedInk, dense: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 7) {
                    AgentActivityLabel(status: run.status)
                    Text("Updated " + run.updatedAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))
                        .font(.system(size: 12)).foregroundStyle(.mutedInk).lineLimit(1)
                        .help(run.updatedAt.formatted(date: .long, time: .standard))
                }.fixedSize()
                Image(systemName: "chevron.right").font(.caption.weight(.medium))
                    .foregroundStyle(hover ? Color.brand : .mutedInk)
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }
    }
}

private struct AgentGettingStarted: View {
    let profiles: [AgentProfile]
    let compose: (AgentRequest) -> Void
    let connect: (AgentProfile) -> Void

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 18) {
                if profiles.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Where should your requests go?").font(.system(size: 18, weight: .semibold))
                        Text("Choose a connection, then select which tasks and notes to share for each run.")
                            .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 12) {
                            setup(.local)
                            setup(.tool)
                            setup(.api)
                        }
                    }.panel()
                }
                VStack(alignment: .leading, spacing: 14) {
                    Text(profiles.isEmpty ? "Try a request" : "What would you like to do?")
                        .font(.system(size: 15, weight: .semibold))
                    ForEach([AgentRole.planner, .researcher, .reviewer, .writer], id: \.self) { role in
                        Divider()
                        Button {
                            compose(AgentRequest(prompt: role.example, role: role))
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: role.symbol).frame(width: 22).font(.system(size: 16)).foregroundStyle(.iris)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(role.label).fontWeight(.medium)
                                    Text(role.example).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.panel()
            }.padding(.bottom, 8)
        }
    }

    private func setup(_ category: AgentProviderGroup) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(category.title, systemImage: category.symbol)
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(category.tint)
                .frame(height: 27).padding(.leading, 6)
            ForEach(category.providers, id: \.self) { provider in
                Button {
                    connect(AgentProfile(provider: provider))
                } label: {
                    HStack(spacing: 4) {
                        Text(provider == .compatible ? "Custom API" : provider.label)
                            .font(.system(size: 12.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.88)
                        Spacer(minLength: 0)
                        Image(systemName: "plus").font(.system(size: 10, weight: .medium)).foregroundStyle(category.tint)
                    }.padding(.horizontal, 6).frame(height: 26).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Connect " + provider.label)
            }
        }.padding(9).frame(maxWidth: .infinity, alignment: .leading)
            .background(category.tint.opacity(0.065), in: RoundedRectangle(cornerRadius: 11))
    }
}
