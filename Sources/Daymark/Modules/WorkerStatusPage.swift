import SwiftUI
import DaymarkCore

struct WorkerStatusPage: View {
    @EnvironmentObject private var model: Workspace
    let runs: [AgentRun]
    @Binding var taskID: UUID?
    @State private var filter = Filter.all
    @State private var selected: WorkerStatus?
    @State private var comparison: AnswerComparisonGroup?
    @State private var search = ""
    private enum Filter: String, CaseIterable {
        case all = "All", working = "In progress", waiting = "Needs you", finished = "Finished"
        func include(_ status: AgentStatus) -> Bool {
            switch self {
            case .all: return true
            case .working: return !status.isTerminal && status != .blocked
            case .waiting: return status == .blocked
            case .finished: return status.isTerminal
            }
        }
    }

    var body: some View {
        if let comparison {
            AnswerComparisonPage(group: comparison, origin: "Status") { self.comparison = nil }
        } else { status }
    }

    private var status: some View {
        let workers = WorkerStatus.list(runs, summaries: model.items(WorkerSummary.self))
        let enabled = model.enabled(.tasks)
        let named = enabled ? Set(workers.compactMap(\.source.taskID)) : []
        let titles = enabled ? Dictionary(uniqueKeysWithValues: model.tasks.filter { named.contains($0.id) }.map { ($0.id, $0.title) }) : [:]
        let matchingTask = workers.filter { !enabled || taskID == nil || $0.source.taskID == taskID }
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = matchingTask.filter { worker in
            let run = worker.source
            guard filter.include(run.status) else { return false }
            if term.isEmpty { return true }
            return [run.agent, run.teamMemberName ?? "", run.model, run.title, run.summary,
                    run.taskID.flatMap { titles[$0] } ?? ""].contains { $0.localizedStandardContains(term) }
        }
        return VStack(alignment: .leading, spacing: 12) {
            if workers.isEmpty {
                EmptyPanel("No agent activity yet", symbol: "waveform",
                           message: "Start a run or connect a coding session. Each worker’s progress appears here.")
                    .frame(height: 195).panel()
                Spacer()
            } else {
                HStack(spacing: 10) {
                    if enabled && (!titles.isEmpty || taskID != nil) {
                        Menu {
                            Button("All tasks") { taskID = nil }
                            Divider()
                            ForEach(titles.keys.sorted { (titles[$0] ?? "") < (titles[$1] ?? "") }, id: \.self) { id in
                                Button(titles[id] ?? "Task") { taskID = id }
                            }
                        } label: {
                            Label(taskID.map { titles[$0] ?? "Task unavailable" } ?? "All tasks", systemImage: "checklist")
                                .lineLimit(1)
                        }.frame(minWidth: 125, maxWidth: taskID == nil ? 128 : 244, alignment: .leading)
                    }
                    TextField("Find a worker or task", text: $search).textFieldStyle(.roundedBorder)
                        .frame(minWidth: 90, maxWidth: 255)
                    Spacer(minLength: 3)
                    AnswerComparisonLink(groups: AnswerComparisonGroup.groups(visible, tasks: titles)) { comparison = $0 }
                    Picker("State", selection: $filter) {
                        ForEach(Filter.allCases, id: \.self) { choice in Text(choice.rawValue).tag(choice) }
                    }.labelsHidden().fixedSize()
                }
                if visible.isEmpty {
                    VStack(spacing: 12) {
                        EmptyPanel("No matching workers", symbol: "magnifyingglass", message: "Check the selected task or state.")
                        Button("Clear filters") { taskID = nil; search = ""; filter = .all }
                    }.frame(maxWidth: .infinity).frame(height: 199).panel()
                    Spacer()
                } else {
                    PageScroll {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 372), spacing: 15, alignment: .top)], alignment: .leading, spacing: 15) {
                            ForEach(visible) { worker in
                                WorkerCard(worker: worker, task: worker.source.taskID.flatMap { titles[$0] }) {
                                    selected = worker
                                }
                            }
                        }.padding(.bottom, 12)
                    }
                }
            }
        }
        .sheet(item: $selected) { worker in WorkerSummaryEditor(worker: worker) }
    }
}

private struct WorkerCard: View {
    @EnvironmentObject private var model: Workspace
    let worker: WorkerStatus
    let task: String?
    let summarize: () -> Void
    @State private var expanded = false
    private var run: AgentRun { worker.source }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: run.status.symbol)
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(run.status.tint)
                    .frame(width: 34, height: 34).background(run.status.tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(run.teamMemberName ?? run.agent).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        .help(run.teamMemberName ?? run.agent)
                    Text(run.role.rawValue.capitalized).font(.callout).foregroundStyle(.mutedInk)
                }
                Spacer(minLength: 2)
                InfoTag(run.status.label, color: run.status.tint).fixedSize()
            }
            Button {
                if task != nil, let id = run.taskID, let value = model.item(WorkItem.self, id: id) {
                    model.editTask(value)
                } else { model.go(.agents, id: run.id) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: task == nil ? "text.alignleft" : "link")
                    Text(task ?? run.title).fontWeight(.medium).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right").font(.caption)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(.brand).help(task.map { "Open task " + $0 } ?? run.title)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Latest update").font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text(run.updatedAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))).font(.caption).foregroundStyle(.mutedInk)
                        .help(run.updatedAt.formatted())
                }
                Text(run.summary.isEmpty ? "Waiting for a progress report." : run.summary)
                    .font(.system(size: 14)).lineSpacing(2).lineLimit(expanded ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .frame(maxWidth: .infinity, minHeight: 37, alignment: .topLeading)
            }.padding(12).background(.wash, in: RoundedRectangle(cornerRadius: 11))
            if run.acceptsQuestions == true, model.enabled(.questions),
               let question = model.items(WorkerQuestion.self).first(where: { $0.runID == run.id && $0.sequence == run.sequence }) {
                let status = question.state(for: run)
                Button {
                    model.go(.questions, id: question.id, section: status == .waiting ? .questionFromWorker : .questions(status.shelf))
                } label: {
                    HStack {
                        Label(status == .waiting ? "Review question" : "View question", systemImage: ModuleID.questions.symbol)
                        Spacer()
                        InfoTag(status.label, color: status.color, dense: true)
                        Image(systemName: "chevron.right").imageScale(.small)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(.tide)
            }
            if model.enabled(.claims) { FileClaimWorkerLink(run: run) }
            if let report = worker.report { result(report) }
            TagFlow(gap: 7) {
                if run.teamMemberName != nil || run.agent != run.provider.label {
                    InfoTag(run.provider.label, color: .tide, dense: true)
                }
                if !run.model.isEmpty {
                    InfoTag(run.model, symbol: "cpu", color: .mutedInk, dense: true)
                        .truncationMode(.middle).help(run.model)
                } else {
                    InfoTag("Model unknown", symbol: "cpu", color: .mutedInk, dense: true)
                        .help("This run has no model identifier.")
                }
            }
            Divider()
            HStack(spacing: 9) {
                if let activity = run.activity, activity.count > 1 {
                    Button {
                        expanded.toggle()
                    } label: {
                        Label("\(activity.count) updates", systemImage: expanded ? "chevron.up" : "chevron.down")
                    }.buttonStyle(.plain).foregroundStyle(.brand)
                }
                Spacer(minLength: 3)
                Button("Open run") { model.go(.agents, id: run.id) }
                    .buttonStyle(.plain).foregroundStyle(.brand).fixedSize()
                Button("Summarize…", systemImage: "text.quote", action: summarize)
                    .disabled(worker.report?.status.isTerminal == false)
                    .help("Review the updates and select a model before sending")
            }
            if expanded, let activity = run.activity {
                ForEach(Array(activity.reversed().enumerated()), id: \.offset) { _, entry in
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text(entry.date.formatted(date: .omitted, time: .standard))
                            .font(.caption.monospacedDigit()).foregroundStyle(.mutedInk)
                        Image(systemName: entry.status.symbol).foregroundStyle(entry.status.tint)
                            .accessibilityLabel(entry.status.label)
                        Text(entry.summary).font(.callout).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
            }
        }.panel()
    }

    private func result(_ report: AgentRun) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { model.go(.agents, id: report.id) } label: {
                HStack(spacing: 6) {
                    Text(worker.current ? "Model summary" : "Earlier summary").font(.system(size: 12, weight: .semibold))
                    Text(report.agent).lineLimit(1).font(.caption)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right").font(.caption)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(.iris)
            if let text = worker.text {
                Text(text).lineLimit(6).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            } else if worker.current {
                InfoTag(report.status.label, symbol: report.status.symbol, color: report.status.tint, dense: true)
            } else {
                Text("The worker has reported new activity.").font(.callout).foregroundStyle(.mutedInk)
            }
        }.padding(12).background(.iris.opacity(0.075), in: RoundedRectangle(cornerRadius: 11))
    }
}
