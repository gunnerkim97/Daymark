import SwiftUI
import DaymarkCore

extension Workspace {
    var trials: [BlindTrial] { enabled(.trials) ? items(BlindTrial.self) : [] }
    var trialService: TrialService { TrialService(db) }

    func nextTrial(results: Bool) -> BlindTrial? {
        if results {
            let shown = trials.filter { $0.phase == .revealed }
            return shown.max { ($0.revealedAt ?? .distantPast) < ($1.revealedAt ?? .distantPast) }
        }
        return trials.first { $0.phase == .grading } ?? trials.first { $0.phase == .draft }
    }

    func openTrial(results: Bool) { go(.trials, id: nextTrial(results: results)?.id) }

    func openTrial(_ report: TrialReport, filter: TrialFilter) {
        go(.trials, id: report.trial.id, section: .trialCases(filter))
    }

    func saveTrial(_ plan: TrialPlan, replacing original: BlindTrial?) throws {
        let saved = try trialService.save(plan, replacing: original)
        reload()
        go(.trials, id: saved.id)
        if let original {
            toast("Draft updated") { [weak self] in
                self?.write { db in try TrialService(db).save(original.plan, replacing: saved) }
            }
        }
    }
}

extension TrialOutcome {
    var tint: Color {
        switch self {
        case .ready: .brand
        case .graded, .win: .good
        case .loss, .rejected, .failed: .coral
        case .identified, .changed, .missing: .amber
        case .tie, .abstained: .mutedInk
        }
    }
    var singular: String {
        switch self {
        case .win: "Win"
        case .loss: "Loss"
        case .tie: "Tie"
        default: label
        }
    }
}

struct TrialData<Content: View>: View {
    @EnvironmentObject private var model: Workspace
    let trial: BlindTrial
    @ViewBuilder var content: (TrialReport) -> Content
    private struct Key: Equatable {
        let revision: UUID
        let workspace: Int
        let agents: Bool
    }
    var body: some View {
        let service = model.trialService
        let key = Key(revision: trial.revision, workspace: model.revision, agents: model.enabled(.agents))
        if model.enabled(.trials) {
            WidgetProjection(key: key, compute: { try? service.report(trial) }) { report in
                if let report { content(report) }
                else { Button("Refresh trial") { model.reload() } }
            }
        }
    }
}

private enum TrialPanel: Identifiable {
    case editor(TrialPlan, BlindTrial?, Int?)
    case grade(BlindTrial, UUID)
    case detail(TrialReport, TrialRow)
    case share(TrialReport)
    case exchange(TrialReport)
    case load

    var id: String {
        switch self {
        case .editor: "setup"
        case .grade: "review"
        case .detail: "result"
        case .share: "sharing"
        case .load: "import"
        case .exchange: "export"
        }
    }
}

struct TrialsPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var panel: TrialPanel?
    @State private var removing: BlindTrial?
    @State private var starting: TrialReport?
    @State private var revealing: TrialReport?
    private var filter: TrialFilter? {
        if case .trialCases(let filter) = model.location.section { return filter }
        return nil
    }

    var body: some View {
        Group {
            if let id = model.selection {
                if let trial = model.trials.first(where: { $0.id == id }) {
                    TrialData(trial: trial) { report in detail(report) }
                } else {
                    VStack {
                        EmptyPanel("Trial unavailable", symbol: "questionmark.folder",
                                   message: "The trial may have been removed.").frame(maxHeight: 144)
                        Button("All trials") { model.go(.trials) }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if model.trials.isEmpty { welcome }
            else { list }
        }
        .onChange(of: model.pageVisit, initial: true) { _, visit in
            let route = visit.location
            guard route.page == .trials else { return }
            switch route.section {
            case .trialImport:
                model.location.section = .main
                panel = .load
            case .trialNew:
                model.location.section = .main
                panel = .editor(.init(), nil, nil)
            case .trialCase(let id):
                model.location.section = .main
                if let trial = model.trials.first(where: { $0.id == route.id }),
                   let report = try? model.trialService.report(trial),
                   let row = report.rows.first(where: { $0.id == id }) {
                    open(row, report)
                }
            default: break
            }
        }
        .onChange(of: model.prefs.disabled) { panel = nil }
        .sheet(item: $panel) { modal in
            switch modal {
            case let .editor(plan, original, index): TrialEditor(plan, replacing: original, index: index)
            case let .grade(trial, id): TrialGradingSheet(trial, caseID: id)
            case let .detail(report, row): TrialCaseSheet(report: report, row: row)
            case .load: TrialImportSheet()
            case .exchange(let report): TrialExportSheet(report: report)
            case .share(let report): TrialShareSheet(report: report)
            }
        }
        .confirmationDialog("Freeze this trial for blind review?", isPresented: isSet($starting), presenting: starting) { report in
            Button("Freeze and start") { freeze(report.trial) }
        } message: { _ in
            Text("Cases, candidates and checks will lock. Missing and failed pairs stay visible. To change the setup, finish review and make a new draft. No models will run.")
        }
        .confirmationDialog("Reveal both candidates?", isPresented: isSet($revealing), presenting: revealing) { report in
            Button("Reveal and lock grades") {
                do {
                    let trial = try model.trialService.reveal(report)
                    model.reload()
                    model.go(.trials, id: trial.id)
                } catch { model.reload(); model.report(error) }
            }
        } message: { _ in
            Text("This ends blind review. You can inspect each grade and start a separate trial. Unavailable cases stay excluded. Playbooks remain unchanged.")
        }
        .confirmationDialog("Delete this private trial?", isPresented: isSet($removing), presenting: removing) { trial in
            Button("Delete trial", role: .destructive) { remove(trial) }
        } message: { _ in
            Text("This removes the trial, supplied answers, grades and sharing permission. Original runs, playbooks, backups and exported files stay in place.")
        }
    }

    private func isSet<T>(_ value: Binding<T?>) -> Binding<Bool> {
        .init(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    private var welcome: some View {
        VStack(spacing: 16) {
            HStack(spacing: 8) {
                forLabel("A")
                Image(systemName: "shuffle").foregroundStyle(.mutedInk)
                forLabel("B")
            }.accessibilityHidden(true)
            Text("Did the change help?").font(.title2.weight(.semibold))
            Text("Give two prompts or models the same cases. Paste each answer or choose a completed run, then check the work before revealing the names.")
                .multilineTextAlignment(.center).foregroundStyle(.mutedInk)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 365)
            actions
            Label("Local review with no model calls", systemImage: "lock").font(.caption).foregroundStyle(.mutedInk)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func forLabel(_ label: String) -> some View {
        Text(label).font(.title3.weight(.semibold)).frame(width: 38, height: 44)
            .background(.iris.opacity(0.10), in: RoundedRectangle(cornerRadius: 8)).foregroundStyle(.iris)
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button("Import pairs…", systemImage: "square.and.arrow.down") { panel = .load }
            Button("New trial", systemImage: "plus") { panel = .editor(.init(), nil, nil) }
                .keyboardShortcut(.defaultAction)
        }
    }

    private var list: some View {
        VStack(spacing: 10) {
            ModuleToolbar {
                Text("Private trials").font(.headline)
                Spacer()
                actions
            }
            PageScroll {
                LazyVStack(spacing: 10) {
                    ForEach(model.trials) { trial in
                        HStack(spacing: 10) {
                            Button {
                                model.go(.trials, id: trial.id)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(verbatim: trial.plan.title).fontWeight(.medium).lineLimit(2).multilineTextAlignment(.leading)
                                        if let date = trial.revealedAt ?? trial.updatedAt {
                                            Text(date, format: .dateTime.year().month().day().hour().minute())
                                                .font(.caption).monospacedDigit().foregroundStyle(.mutedInk)
                                        }
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                    InfoTag(trial.phase.label, color: trial.phase == .revealed ? .good : .iris)
                                        .frame(width: 100, alignment: .leading)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).help("Open trial")
                            Button { model.go(.trials, id: trial.id, section: .trialCases(.all)) } label: {
                                CountWithUnit(trial.plan.cases.count, "case", "cases", largest: TrialPlan.caseLimit)
                                    .foregroundStyle(.brand).frame(height: 28)
                            }.buttonStyle(.plain).help("See all cases")
                            IconButton("Delete trial", "trash") { removing = trial }
                        }.panel(padding: 14)
                    }
                }
            }
        }
    }

    private func detail(_ report: TrialReport) -> some View {
        let trial = report.trial
        return VStack(spacing: 10) {
            ModuleToolbar {
                IconButton(filter == nil ? "All trials" : "Trial overview", "chevron.left") {
                    model.go(.trials, id: filter == nil ? nil : trial.id)
                }
                Text(verbatim: trial.plan.title).lineLimit(1).font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading).help(trial.plan.title)
                menu(report)
                primary(report)
            }
            PageScroll {
                VStack(alignment: .leading, spacing: 13) {
                    if filter == nil {
                        if trial.phase == .revealed { TrialResults(report: report) }
                        else { TrialProgress(report: report) }
                    }
                    TrialCases(report: report, filter: filter ?? .all) { open($0, report) }
                }
            }.id(filter)
        }
    }

    private func menu(_ report: TrialReport) -> some View {
        let trial = report.trial
        return Menu {
            if trial.phase == .draft {
                Button("Edit draft…") { panel = .editor(trial.plan, trial, nil) }
            }
            if trial.phase != .grading {
                Button("Export JSON…") { panel = .exchange(report) }
            }
            if trial.phase == .revealed {
                if let filter, filter != .all, let subset = report.retest(filter) {
                    Button("Retest these cases…") { panel = .editor(subset, nil, nil) }
                }
                if let all = report.retest(.all) {
                    Button("Repeat with blank answers…") { panel = .editor(all, nil, nil) }
                }
                if let copy = report.retest(.all, includingSupplied: true) {
                    Button("Copy supplied answers…") { panel = .editor(copy, nil, nil) }
                }
            }
            Divider()
            Button("Delete trial…", role: .destructive) { removing = trial }
        } label: {
            Image(systemName: "ellipsis.circle")
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Trial actions").help("Trial actions")
    }

    @ViewBuilder private func primary(_ report: TrialReport) -> some View {
        let trial = report.trial
        switch trial.phase {
        case .draft:
            if report.cases(.outcome(.ready)).isEmpty || !report.cases(.outcome(.changed)).isEmpty {
                Button("Edit draft") { panel = .editor(trial.plan, trial, nil) }.keyboardShortcut(.defaultAction)
            } else {
                Button("Start review…") { starting = report }.keyboardShortcut(.defaultAction)
            }
        case .grading:
            if let row = report.cases(.outcome(.ready)).first {
                Button("Review next") { open(row, report) }.keyboardShortcut(.defaultAction)
            } else {
                Button("Reveal results…") { revealing = report }.keyboardShortcut(.defaultAction)
            }
        case .revealed:
            Button(trial.approved == nil ? "Share counts…" : "Manage access…") { panel = .share(report) }
                .disabled(trial.approved == nil && !report.cases(.outcome(.changed)).isEmpty)
        }
    }

    private func open(_ row: TrialRow, _ report: TrialReport) {
        let trial = report.trial
        switch trial.phase {
        case .draft: panel = .editor(trial.plan, trial, row.index)
        case .grading where !row.outcome.incomplete: panel = .grade(trial, row.id)
        default: panel = .detail(report, row)
        }
    }

    private func freeze(_ draft: BlindTrial) {
        do {
            let trial = try model.trialService.start(draft)
            model.reload()
            model.go(.trials, id: trial.id)
            if let row = try model.trialService.report(trial).cases(.outcome(.ready)).first {
                panel = .grade(trial, row.id)
            }
        } catch { model.reload(); model.report(error) }
    }

    private func remove(_ trial: BlindTrial) {
        do {
            let receipt = try model.trialService.remove(trial)
            model.reload()
            model.go(.trials)
            model.toast("Trial deleted") { [weak model] in
                model?.write { db in try TrialService(db).undo(receipt) }
            }
        } catch { model.reload(); model.report(error) }
    }
}
