import SwiftUI
import DaymarkCore

/// Hold the exact answers on screen until this comparison is closed. Refreshing
/// the workspace must never shift a selected passage into a different answer.
struct AnswerComparisonGroup: Identifiable {
    let id: UUID
    let title: String
    let runs: [AgentRun]
    var initialSelection: [UUID] = []
    var initialPassages: [UUID: AnswerComparison.Selection] = [:]

    static func groups(_ workers: [WorkerStatus], tasks: [UUID: String]) -> [Self] {
        var grouped = [UUID: [AgentRun]]()
        for worker in workers {
            let run = worker.source
            guard AnswerComparison.isCandidate(run) else { continue }
            let task = run.taskID.flatMap { tasks[$0] == nil ? nil : $0 }
            if let id = task ?? run.teamBatchID { grouped[id, default: []].append(run) }
        }
        return grouped.compactMap { id, runs in
            guard runs.count > 1 else { return nil }
            return Self(id: id, title: tasks[id] ?? runs[0].title, runs: runs)
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}

struct AnswerComparisonLink: View {
    @Environment(\.narrowPage) private var narrow
    let groups: [AnswerComparisonGroup]
    let open: (AnswerComparisonGroup) -> Void

    var body: some View {
        if let first = groups.first {
            if groups.count == 1 {
                if narrow {
                    IconButton("Compare answers", "rectangle.split.2x1") { open(first) }
                } else {
                    Button("Compare", systemImage: "rectangle.split.2x1") { open(first) }
                        .help("Compare completed answers for " + first.title)
                }
            } else {
                Menu {
                    ForEach(groups) { group in
                        Button(group.title + " (\(group.runs.count))") { open(group) }
                    }
                } label: {
                    if narrow {
                        Image(systemName: "rectangle.split.2x1")
                    } else {
                        Label("Compare", systemImage: "rectangle.split.2x1")
                    }
                }.fixedSize().accessibilityLabel("Compare completed answers")
                    .help("Choose a task or team assignment to compare")
            }
        }
    }
}

struct AnswerComparisonPage: View {
    @EnvironmentObject private var model: Workspace
    let group: AnswerComparisonGroup
    let origin: String
    let back: () -> Void
    @State private var selected: [UUID] = []
    @State private var passages: [UUID: AnswerComparison.Selection] = [:]
    @State private var report: AnswerComparison.Report?
    @State private var editing: AnswerComparison.Answer?
    @State private var choosing = false
    @State private var preparing = false
    @State private var issue: String?
    @State var find = ""
    @FocusState private var searching: Bool

    var body: some View {
        let stale = report?.answers.contains { model.item(AgentRun.self, id: $0.id) != $0.run } == true
        VStack(alignment: .leading, spacing: 12) {
            ModuleToolbar {
                Button(origin, systemImage: "chevron.left", action: back)
                Spacer(minLength: 2)
                if group.runs.count > 2 {
                    Button("Choose answers…", systemImage: "checklist") { choosing = true }
                }
                Button("Synthesize…", systemImage: "text.quote") { preparing = true }
                    .buttonStyle(.borderedProminent)
                    .help("Select one connection and review a request with these passages")
                    .disabled(report == nil || stale || !model.enabled(.agents))
            }
            if stale {
                Label("An original changed. Reopen the comparison or choose different answers.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.amber).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if let issue {
                Text(issue).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
            }
            if let report {
                GeometryReader { area in
                    let columns = area.size.width >= 930 && report.answers.count == 3 ? 3 : area.size.width >= 578 ? 2 : 1
                    let tracks = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: columns)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            heading(report)
                            finder
                            LazyVGrid(columns: tracks, alignment: .leading, spacing: 14) {
                                ForEach(report.answers) { answer in
                                    AnswerCard(answer: answer, find: find) { editing = answer }
                                }
                            }
                            if let previous = model.items(AgentRun.self).first(where: {
                                $0.comparison?.references == report.references
                            }) {
                                HStack(spacing: 10) {
                                    Button("Open previous synthesis", systemImage: "arrow.up.right") {
                                        model.go(.agents, id: previous.id)
                                    }.buttonStyle(.plain).foregroundStyle(.brand)
                                    AgentActivityLabel(status: previous.status)
                                    Text(previous.agent).lineLimit(1).foregroundStyle(.mutedInk)
                                }
                            }
                        }.frame(width: area.size.width, alignment: .leading).padding(.bottom, 12)
                    }
                }
            } else { Spacer() }
        }
        .onAppear {
            if selected.isEmpty {
                passages = group.initialPassages
                update(group.initialSelection.isEmpty ? Array(group.runs.prefix(2).map(\.id)) : group.initialSelection)
            }
        }
        .sheet(isPresented: $choosing) {
            AnswerComparisonPicker(runs: group.runs, selected: selected, apply: update)
        }
        .sheet(item: $editing) { answer in
            AnswerPassageEditor(answer: answer) { passage in
                passages[answer.id] = passage
                update(selected)
            }
        }
        .sheet(isPresented: $preparing) {
            if let report { AnswerComparisonEditor(report: report) }
        }
    }

    private var finder: some View {
        let active = !find.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 8) {
            Button { searching = true } label: {
                Image(systemName: "magnifyingglass").foregroundStyle(.mutedInk)
            }.buttonStyle(.plain).keyboardShortcut("f", modifiers: .command)
                .accessibilityLabel("Find in passages")
            TextField("Find a word, date or number in the passages", text: $find)
                .textFieldStyle(.plain).focused($searching)
                .onExitCommand { find = ""; searching = false }
            if active {
                Button { find = ""; searching = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.mutedInk)
                }.buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }.padding(.vertical, 9).padding(.horizontal, 11)
            .background(.paper, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(searching ? Color.brand : .line,
                                                                      lineWidth: searching ? 2 : 1)
                .allowsHitTesting(false))
    }

    private func heading(_ report: AnswerComparison.Report) -> some View {
        let usage = report.usage
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text(group.title).font(.system(size: 18, weight: .semibold)).lineLimit(2)
                    .help(group.title).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                InfoTag("Local comparison", symbol: "lock", color: .good).fixedSize()
            }
            TagFlow(gap: 8) {
                InfoTag("\(usage.runs) answers", symbol: "rectangle.split.2x1", color: .brand)
                InfoTag("\(usage.metered) of \(usage.runs) metered", symbol: "gauge.with.dots.needle.50percent", color: .mutedInk)
                if usage.metered > 0 {
                    InfoTag("\(usage.totalTokens.formatted()) tokens", color: .mutedInk)
                }
                if usage.priced > 0 {
                    InfoTag("\(usage.estimatedCostUSD.agentDollars) estimated for \(usage.priced) of \(usage.runs)", color: .mutedInk)
                }
            }.help("Usage covers the original runs. Missing measurements are excluded.")
        }
    }

    private func update(_ ids: [UUID]) {
        do {
            let runs = ids.compactMap { id in group.runs.first { $0.id == id } }
            guard runs.count == ids.count else { throw DaymarkError("Reopen the comparison to refresh its answers.") }
            report = try AnswerComparison.compare(runs, passages: passages)
            selected = ids
            issue = nil
        } catch {
            report = nil
            issue = error.localizedDescription
        }
    }
}

struct AnswerLetter: View {
    let label: String
    var color: Color {
        switch label {
        case "A": return .tide
        case "B": return .iris
        case "C": return .brand
        default: return .amber
        }
    }
    var body: some View {
        Text(label).font(.system(size: 15, weight: .bold)).foregroundStyle(color)
            .frame(width: 30, height: 30).background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
            .accessibilityLabel("Source " + label)
    }
}

private struct AnswerCard: View {
    @EnvironmentObject private var model: Workspace
    let answer: AnswerComparison.Answer
    let find: String
    let edit: () -> Void

    var body: some View {
        let run = answer.run
        let name = run.teamMemberName ?? run.agent
        let mark = AnswerLetter(label: answer.reference.label)
        let available = model.item(AgentRun.self, id: run.id)
        let changed = available != run
        let matches = answer.matches(find)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                mark
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).lineLimit(1).truncationMode(.middle)
                        .font(.system(size: 15, weight: .semibold)).help(name)
                    Text(run.role.label).font(.callout).foregroundStyle(.mutedInk)
                }
                Spacer(minLength: 0)
                IconButton("Open original run for " + name, "arrow.up.right") { model.go(.agents, id: run.id) }
                    .disabled(available == nil)
            }
            TagFlow {
                if run.agent != name || (run.provider != .external && name != run.provider.label) {
                    InfoTag(run.agent == name ? run.provider.label : run.agent, symbol: run.provider.teamIcon, color: mark.color, dense: true)
                }
                if !run.model.isEmpty {
                    InfoTag(run.model, symbol: "cpu", color: .mutedInk, dense: true).truncationMode(.middle)
                }
                if let tokens = run.usage.totalTokens {
                    InfoTag("\(tokens.formatted()) tokens", color: .mutedInk, dense: true)
                } else {
                    InfoTag("Unmetered", color: .mutedInk, dense: true)
                }
                if let cost = run.usage.estimatedCostUSD {
                    InfoTag("\(cost.agentDollars) est.", color: .mutedInk, dense: true)
                }
            }
            Divider()
            HStack(spacing: 6) {
                Text(answer.isExcerpt ? "Passage" : "Full answer")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(mark.color)
                if !find.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    InfoTag(matches.count == 1 ? "1 hit" : "\(matches.count) hits",
                            color: matches.isEmpty ? .mutedInk : .amber, dense: true)
                        .accessibilityLabel("\(matches.count) matches in source " + answer.reference.label)
                }
                Spacer(minLength: 0)
                Button("Choose passage…", action: edit).buttonStyle(.plain).foregroundStyle(.brand).font(.callout)
                    .accessibilityLabel("Choose a passage from " + name)
            }
            if answer.isExcerpt {
                let ref = answer.reference
                Text("Characters \((ref.start + 1).formatted())–\((ref.start + ref.count).formatted()) of \(run.output.count.formatted())")
                    .font(.callout.monospacedDigit()).foregroundStyle(.mutedInk)
            }
            if changed {
                Label(available == nil ? "Original removed" : "Original changed", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.amber)
            }
            highlighted(matches).textSelection(.enabled).font(.system(size: 14)).lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }.panel(padding: 16)
    }

    private func highlighted(_ matches: [Range<String.Index>]) -> Text {
        guard !matches.isEmpty else { return Text(verbatim: answer.text) }
        var value = AttributedString(answer.text)
        for range in matches {
            guard let target = Range(range, in: value) else { continue }
            value[target].backgroundColor = Color.amber.opacity(0.24)
            value[target].foregroundColor = Color.ink
        }
        return Text(value)
    }
}

struct AnswerComparisonPicker: View {
    @Environment(\.dismiss) private var dismiss
    let runs: [AgentRun]
    @State var selected: [UUID]
    let apply: ([UUID]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Choose answers").font(.title2.bold())
                Spacer()
                InfoTag("\(selected.count) selected")
            }
            Text("Select two to four answers. The order you choose determines their source labels.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(runs) { run in
                        let index = selected.firstIndex(of: run.id)
                        Button {
                            if let current = selected.firstIndex(of: run.id) { selected.remove(at: current) }
                            else if selected.count < AnswerComparison.maximumAnswers { selected.append(run.id) }
                        } label: {
                            HStack(spacing: 12) {
                                if let index { AnswerLetter(label: ["A", "B", "C", "D"][index]) }
                                else { Image(systemName: "circle").foregroundStyle(.mutedInk).frame(width: 30) }
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Text(run.teamMemberName ?? run.agent).fontWeight(.semibold).lineLimit(1)
                                        InfoTag(run.role.label, color: .mutedInk, dense: true)
                                    }
                                    Text(verbatim: String(run.output.prefix(220))).lineLimit(2).multilineTextAlignment(.leading)
                                    Text(run.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.callout).foregroundStyle(.mutedInk)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }.padding(10).background(index == nil ? Color.clear : .brand.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .disabled(index == nil && selected.count >= AnswerComparison.maximumAnswers)
                            .accessibilityAddTraits(index != nil ? .isSelected : [])
                    }
                }
            }.frame(height: 310).panel(padding: 10)
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Compare") {
                    guard (2...AnswerComparison.maximumAnswers).contains(selected.count) else { return }
                    apply(selected)
                    dismiss()
                }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(selected.count < 2)
            }
        }.padding(22).frame(width: 518)
    }
}
