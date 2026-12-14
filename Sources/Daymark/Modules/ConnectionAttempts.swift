import SwiftUI
import DaymarkCore

extension ConnectionReport.Filter {
    var label: String {
        switch self {
        case .all: "All runs"
        case .completed: "Completed"
        case .failed: "Failed"
        case .active: "Active"
        case .cancelled: "Cancelled"
        case .timed: "Timing sample"
        }
    }
}

extension ConnectionReport.Period {
    var label: String {
        switch self {
        case .week: "Last 7 days"
        case .month: "Last 30 days"
        case .all: "All time"
        }
    }
}

struct ConnectionAttempts: View {
    @EnvironmentObject private var model: Workspace
    let group: ConnectionReport.Group
    let selection: ConnectionSelection
    let role: AgentRole?
    let period: ConnectionReport.Period
    let length: ConnectionReport.Length
    let back: () -> Void
    let index: [UUID: AgentRun]
    let task: WorkItem?
    let showID: Bool
    @Binding var runID: UUID?
    @State private var draft: Draft?
    @State private var filter: ConnectionReport.Filter
    @State private var selectedModel: String?

    private struct Draft: Identifiable {
        let id = UUID()
        let request: AgentRequest
    }

    init(group: ConnectionReport.Group, selection: ConnectionSelection, role: AgentRole?,
         period: ConnectionReport.Period, length: ConnectionReport.Length, index: [UUID: AgentRun], task: WorkItem? = nil,
         showID: Bool = false, runID: Binding<UUID?>, back: @escaping () -> Void) {
        self.group = group
        self.selection = selection
        self.role = role
        self.period = period
        self.length = length
        self.back = back
        self.index = index
        self.task = task
        self.showID = showID
        _runID = runID
        _filter = State(initialValue: selection.filter)
        _selectedModel = State(initialValue: selection.model)
    }

    var body: some View {
        Group {
            if let runID, let run = model.item(AgentRun.self, id: runID) {
                AgentDetail(run: run, back: { self.runID = nil }) { draft = Draft(request: $0) }
            } else {
                attempts
            }
        }
        .sheet(item: $draft) { item in AgentComposer(draft: item.request, offersBriefing: true) }
    }

    private var attempts: some View {
        let rows = group.attempts.filter { $0.matches(filter) && (selectedModel == nil || $0.model == selectedModel) }
        return VStack(alignment: .leading, spacing: 12) {
            ModuleToolbar {
                Button("History", systemImage: "chevron.left", action: back).keyboardShortcut("[")
                Spacer(minLength: 6)
                InfoTag(period.label, symbol: "calendar", color: .mutedInk)
                if let role { InfoTag(role.label, symbol: role.symbol, color: .iris) }
            }
            PageScroll {
                LazyVStack(alignment: .leading, spacing: 12) {
                    header
                    if let task { InfoTag(task.title, symbol: "checklist", color: .brand).help(task.title) }
                    HStack(spacing: 6) {
                        Text(rows.count == 1 ? "1 run" : "\(rows.count) runs").font(.system(size: 15, weight: .semibold))
                        Spacer(minLength: 4)
                        if filter == .timed { InfoTag(length.label, color: .iris, dense: true) }
                        Picker("Filter runs", selection: $filter) {
                            ForEach(ConnectionReport.Filter.allCases, id: \.self) { value in
                                Text(value.label).tag(value)
                            }
                        }.fixedSize().labelsHidden()
                    }.padding(.horizontal, 3)
                    if let selectedModel {
                        HStack {
                            InfoTag(ConnectionFormat.model(selectedModel), symbol: "cpu", color: .tide)
                            Button("Clear model") { self.selectedModel = nil }
                                .buttonStyle(.plain).foregroundStyle(.brand).fixedSize()
                        }
                    }
                    if rows.isEmpty {
                        VStack(spacing: 9) {
                            Text("No runs match this filter.").foregroundStyle(.mutedInk)
                            Button("All runs") { selectedModel = nil; filter = .all }
                        }.padding().frame(maxWidth: .infinity)
                    } else {
                        ForEach(rows) { row in
                            if let run = index[row.id] { attempt(row, run) }
                        }
                    }
                }.padding(.bottom, 14)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                ConnectionIdentity(group: group, showID: showID)
                Spacer(minLength: 4)
                if let profile = model.item(AgentProfile.self, id: group.id) {
                    Button(selectedModel != nil && selectedModel != profile.model ? "Use current model…" : "New run…", systemImage: "plus") {
                        guard model.enabled(.agents), model.item(AgentProfile.self, id: profile.id) == profile else { return }
                        draft = Draft(request: AgentRequest(prompt: "", profileID: profile.id, role: role ?? .assistant))
                    }.help("Draft a request using the current connection. No task or notes will be attached.")
                }
            }
            if let profile = model.item(AgentProfile.self, id: group.id) {
                HStack(spacing: 7) {
                    Text("Current model").foregroundStyle(.mutedInk).font(.callout)
                    InfoTag(profile.modelLabel, symbol: "cpu", color: .tide, dense: true)
                }
            }
        }.panel(padding: 15)
    }

    private func attempt(_ attempt: ConnectionReport.Attempt, _ run: AgentRun) -> some View {
        Button {
            guard model.enabled(.agents), model.item(AgentRun.self, id: attempt.id) != nil else { return }
            runID = attempt.id
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: attempt.status.symbol).foregroundStyle(attempt.status.tint)
                    Text(run.title).font(.system(size: 14, weight: .medium)).lineLimit(1).help(run.title)
                    Spacer(minLength: 3)
                    Text(attempt.createdAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                }
                TagFlow {
                    InfoTag(attempt.status.label, color: attempt.status.tint, dense: true)
                    InfoTag(attempt.role.label, symbol: attempt.role.symbol, color: .iris, dense: true)
                    InfoTag(ConnectionFormat.model(attempt.model), symbol: "cpu", color: .mutedInk, dense: true)
                    if let seconds = attempt.seconds {
                        InfoTag(ConnectionFormat.duration(seconds), symbol: "timer", color: .tide, dense: true)
                    }
                    if let count = attempt.outputTokens {
                        InfoTag("\(count.formatted()) output tokens", color: .mutedInk, dense: true)
                    }
                }
                if attempt.status == .failed {
                    Text(run.summary).font(.system(size: 12)).foregroundStyle(.coral)
                        .lineLimit(2).multilineTextAlignment(.leading)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 14).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Open this run")
    }
}
