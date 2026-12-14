import SwiftUI
import DaymarkCore

/// Keep the status item small. Detailed names and messages belong inside
/// the popover, and a running timer always keeps its regular display.
struct AgentMenuReport {
    let waiting: [WorkerStatus]
    let working: [WorkerStatus]
    let recent: [WorkerStatus]
    var active: Int { waiting.count + working.count }
    var menuCount: Int { waiting.isEmpty ? working.count : waiting.count }
    var menuSymbol: String { waiting.isEmpty ? "waveform" : "hand.raised" }
    var hint: String { waiting.isEmpty ? "\(working.count) working" : "\(waiting.count) need your attention" }
    static let empty = Self(runs: [], summaries: [])

    init(runs: [AgentRun], summaries: [WorkerSummary]) {
        let rows = WorkerStatus.list(runs, summaries: summaries)
        func newest(_ lhs: WorkerStatus, _ rhs: WorkerStatus) -> Bool {
            let a = lhs.source, b = rhs.source
            return a.updatedAt == b.updatedAt ? a.id.uuidString < b.id.uuidString : a.updatedAt > b.updatedAt
        }
        waiting = rows.filter { $0.source.status == .blocked }.sorted(by: newest)
        working = rows.filter { $0.source.status == .running || $0.source.status == .queued }.sorted(by: newest)
        recent = Array(rows.filter { $0.source.status.isTerminal }.sorted(by: newest).prefix(8))
    }
}

extension Workspace {
    var menuAgents: AgentMenuReport {
        guard enabled(.agents), let runs = stamp(AgentRun.self), let summaries = stamp(WorkerSummary.self) else {
            menuAgentCache = nil
            return .empty
        }
        if let cache = menuAgentCache, cache.runs == runs, cache.summaries == summaries { return cache.value }
        let value = AgentMenuReport(runs: items(AgentRun.self), summaries: items(WorkerSummary.self))
        menuAgentCache = (runs, summaries, value)
        return value
    }

    func openMenuAgent(_ id: UUID) {
        guard enabled(.agents), item(AgentRun.self, id: id) != nil else {
            toast("This run is no longer available")
            return
        }
        go(.agents, id: id)
    }
}

struct AgentMenu: View {
    @EnvironmentObject private var model: Workspace
    let report: AgentMenuReport
    let perform: (TodayAction) -> Void
    @State private var filter: Scope = .active
    private enum Scope: String, CaseIterable {
        case active = "Live", waiting = "Needs you", recent = "Recent"
    }
    private var rows: [WorkerStatus] {
        switch filter {
        case .active: return report.waiting + report.working
        case .waiting: return report.waiting
        case .recent: return report.recent
        }
    }
    private var placeholder: String {
        switch filter {
        case .active: return "No active workers"
        case .waiting: return "No requests for you"
        case .recent: return "No finished runs"
        }
    }
    private var taskTitles: [UUID: String] {
        guard model.enabled(.tasks) else { return [:] }
        let ids = Set(rows.compactMap(\.source.taskID))
        guard !ids.isEmpty else { return [:] }
        return Dictionary(uniqueKeysWithValues: model.tasks.compactMap { ids.contains($0.id) ? ($0.id, $0.title) : nil })
    }
    var body: some View {
        let titles = taskTitles
        let visible = rows
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                ForEach(Scope.allCases, id: \.self) { scope in
                    let label = scope == .waiting ? "Needs you  \(report.waiting.count)" :
                        (scope == .active ? "Live  \(report.active)" : "Recent")
                    let selected = scope == filter
                    Button {
                        filter = scope
                    } label: {
                        Text(label).font(.system(size: 12, weight: .medium)).monospacedDigit()
                            .foregroundStyle(selected ? Color.brand : Color.mutedInk)
                            .padding(.horizontal, 10).frame(height: 27)
                            .background(selected ? Color.brand.opacity(0.11) : .clear, in: Capsule())
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                    if scope != .recent { Spacer(minLength: 0) }
                }
            }
            if filter != .recent, model.enabled(.questions), !report.waiting.isEmpty, !model.items(WorkerQuestion.self).isEmpty {
                let index = model.questionIndex
                if !index.waiting.isEmpty {
                    Button { perform(.show(.questions)) } label: {
                        HStack {
                            Image(systemName: ModuleID.questions.symbol)
                            Text(index.waiting.count == 1 ? "1 open question" : "\(index.waiting.count) open questions")
                            Spacer()
                            InfoTag(index.recipients == 1 ? "1 worker" : "\(index.recipients) workers", color: .tide, dense: true)
                            Image(systemName: "chevron.right").imageScale(.small)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(.tide).help("Review waiting questions")
                }
            }
            if visible.isEmpty {
                VStack(spacing: 11) {
                    Image(systemName: "waveform").foregroundStyle(.mutedInk).font(.title2)
                    Text(placeholder).font(.headline)
                    if filter != .recent && !report.recent.isEmpty {
                        Button("See recent runs") { filter = .recent }
                    }
                }.frame(maxWidth: .infinity, minHeight: 133).panel(padding: 12)
            } else {
                ScrollView {
                    LazyVStack(spacing: 9) {
                        ForEach(visible) { worker in
                            AgentMenuRow(worker: worker, task: worker.source.taskID.flatMap { titles[$0] }, perform: perform)
                        }
                    }.padding(1)
                }.frame(height: min(316, CGFloat(visible.count) * 154 - 4))
                    .id(filter)
            }
            HStack {
                Button("Worker status", systemImage: "arrow.up.right") {
                    perform(.status(nil))
                }.buttonStyle(.plain).foregroundStyle(.brand)
                Spacer()
                if filter == .recent {
                    Text("Last \(visible.count) finished").font(.caption).foregroundStyle(.mutedInk)
                }
            }
        }
    }
}

private struct AgentMenuRow: View {
    let worker: WorkerStatus
    let task: String?
    let perform: (TodayAction) -> Void
    private var run: AgentRun { worker.source }
    private var name: String { run.teamMemberName ?? run.agent }
    private var detail: String {
        if let short = worker.text, !short.isEmpty { return short }
        return run.summary.isEmpty ? run.title : run.summary
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { perform(.run(run.id)) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 7) {
                        Image(systemName: run.status.symbol).foregroundStyle(run.status.tint)
                        Text(name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle).help(name)
                        Spacer(minLength: 2)
                        InfoTag(run.status.label, color: run.status.tint, dense: true).fixedSize()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                    }
                    Text(verbatim: detail).lineLimit(2).multilineTextAlignment(.leading).help(detail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 5) {
                        InfoTag(run.role.rawValue.capitalized, color: .iris, dense: true)
                        if worker.text != nil { InfoTag("Summary", symbol: "sparkles", color: .tide, dense: true) }
                        Spacer(minLength: 3)
                        Text(run.updatedAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))
                            .font(.caption).foregroundStyle(.mutedInk).lineLimit(1)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("Open run")
            if let task, let id = run.taskID {
                Button { perform(.status(id)) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "link")
                        Text(task).lineLimit(1)
                        Spacer(minLength: 0)
                    }.font(.callout).foregroundStyle(.brand).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Worker status for " + task)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 13)
    }
}
