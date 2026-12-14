import DaymarkCore
import SwiftUI

struct FileClaimEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    private let dialog: FileClaimDialog
    @State private var name: String
    @State private var sharesCounts: Bool
    @State private var deleting = false
    @State private var worker: FileClaimWorker?
    @State private var purpose: String
    @State private var paths: String
    @State private var access: Bool
    @State private var proposal: FileClaimPlan?
    @State private var pass: String?
    @State private var problem: String?
    @State private var drafts = [UUID: (purpose: String, paths: String)]()
    @State private var updatedBoard: FileClaimBoard?
    @State private var replacement: FileClaimBoard?
    private var snapshot: FileClaimBoard? { updatedBoard ?? dialog.board }

    init(dialog: FileClaimDialog) {
        self.dialog = dialog
        _name = State(initialValue: dialog.board?.name ?? "")
        _sharesCounts = State(initialValue: dialog.board?.sharesCounts ?? false)
        _worker = State(initialValue: dialog.worker)
        let slot = dialog.worker.flatMap { dialog.board?.slot($0.id) }
        let existing = slot?.waiting ?? slot?.held
        _purpose = State(initialValue: existing?.purpose ?? "")
        _paths = State(initialValue: existing?.paths.joined(separator: "\n") ?? "")
        if case .access = dialog.kind { _access = State(initialValue: true) }
        else { _access = State(initialValue: false) }
    }

    private var service: FileClaimService { FileClaimService(database: model.db) }

    private var headline: String {
        if pass != nil { return "CLI pass issued" }
        if deleting { return "Delete repository?" }
        if access { return "Allow a cooperating CLI" }
        if proposal != nil { return "Review file plan" }
        switch dialog.kind {
        case .repository: return dialog.board == nil ? "Add repository" : "Repository settings"
        case .plan: return "Claim files"
        case .access: return "CLI access"
        case .review(let action): return action.title
        }
    }

    private var button: String {
        if pass != nil { return "Done" }
        if deleting { return "Delete repository" }
        if access { return "Issue pass" }
        if proposal != nil { return "Submit plan" }
        switch dialog.kind {
        case .repository: return dialog.board == nil ? "Add repository" : "Save"
        case .plan: return "Review plan"
        case .access: return "Issue pass"
        case .review(let action): return action.title
        }
    }

    private var canGoBack: Bool {
        if deleting || proposal != nil { return true }
        if case .plan = dialog.kind { return access }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(headline).font(.system(size: 18, weight: .semibold)).fixedSize()
                Spacer(minLength: 8)
                if let board = snapshot {
                    Text(verbatim: board.name).font(.callout).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.mutedInk).help(board.name)
                }
            }
            Divider()
            if let board = snapshot, let worker, let pass {
                receipt(board, worker, pass)
            } else if case .repository = dialog.kind {
                repository
            } else if let board = snapshot {
                let runs = model.items(AgentRun.self)
                let index = FileClaimIndex(board: board, runs: runs, now: model.now)
                if let worker, let proposal {
                    review(index, worker: worker, plan: proposal)
                } else if let worker, case .review(let action) = dialog.kind, let entry = index.entry(worker.id) {
                    FileClaimReview(index: index, entry: entry, action: action)
                } else if let worker, access {
                    consent(index, worker)
                } else {
                    planForm(index, runs)
                }
            }
            if let problem {
                Text(problem).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack(spacing: 10) {
                if pass == nil {
                    if let replacement {
                        Button("Review latest") { resume(replacement) }
                    } else if canGoBack {
                        Button("Back") { deleting = false; access = false; proposal = nil; problem = nil }
                    } else if case .repository = dialog.kind, let board = dialog.board, board.slots.isEmpty {
                        Button("Delete…") { deleting = true; problem = nil }.foregroundStyle(.coral)
                    }
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                } else {
                    if case .plan = dialog.kind, let current = snapshot.flatMap({ model.item(FileClaimBoard.self, id: $0.id) }) {
                        Button("Continue plan") { resume(current) }
                    }
                    Spacer()
                }
                Button(button) { submit() }.buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: [.command])
                    .disabled(replacement != nil || (workerRequired && worker == nil))
            }
        }
        .foregroundStyle(.ink).padding(20).frame(width: 510)
        .background(.canvas)
        .interactiveDismissDisabled(pass != nil)
    }

    private var workerRequired: Bool {
        if case .repository = dialog.kind { return false }
        return true
    }

    @ViewBuilder private var repository: some View {
        if deleting {
            Text("The empty repository and its local settings will be removed. Your files and agent runs stay unchanged.")
                .fixedSize(horizontal: false, vertical: true)
        } else {
            let used = !(dialog.board?.slots.isEmpty ?? true)
            VStack(alignment: .leading, spacing: 6) {
                Text("Repository name").fontWeight(.medium)
                TextField("Short project name", text: $name).textFieldStyle(.roundedBorder).disabled(used)
                Text(used ? "Remove all workers before renaming or deleting this repository." :
                        "Use the same name for every branch. Daymark does not read your files or connect to a remote.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Include in CLI and MCP counts", isOn: $sharesCounts)
                Text("Any client with read access can see totals for repositories, files, owners, blocked requests, retries and reviews. Names, paths and plans stay private.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }.panel(padding: 13)
        }
    }

    private func planForm(_ index: FileClaimIndex, _ runs: [AgentRun]) -> some View {
        let active = runs.filter(FileClaimWorker.eligible).sorted { $0.createdAt > $1.createdAt }
        return VStack(alignment: .leading, spacing: 11) {
            if let worker, dialog.worker != nil {
                identifier(index, worker)
            } else {
                Picker("Worker", selection: Binding(get: { worker?.id }, set: { id in
                    if let previous = worker { drafts[previous.id] = (purpose, paths) }
                    let run = active.first { $0.id == id }
                    worker = run.map(FileClaimWorker.init)
                    let slot = run.flatMap { index.board.slot($0.id) }
                    let plan = slot?.waiting ?? slot?.held
                    let draft = id.flatMap { drafts[$0] }
                    purpose = draft?.purpose ?? plan?.purpose ?? ""
                    paths = draft?.paths ?? plan?.paths.joined(separator: "\n") ?? ""
                    problem = nil
                })) {
                    Text("Choose an active run").tag(nil as UUID?)
                    ForEach(active) { run in
                        Text("\(run.teamMemberName ?? run.agent)  \(run.id.uuidString.prefix(8))  \(run.title)")
                            .lineLimit(1).tag(Optional(run.id))
                    }
                }.lineLimit(1).truncationMode(.middle)
            }
            if let worker, worker.provider == .external {
                HStack {
                    Text("Let this run submit its own plans.").font(.callout).foregroundStyle(.mutedInk)
                    Spacer()
                    Button(index.board.slot(worker.id)?.hasGrant == true ? "Replace CLI pass…" : "Grant CLI access…") {
                        access = true; problem = nil
                    }
                }
            }
            Text("Intended change").fontWeight(.medium)
            TextField("One line describing this edit", text: $purpose).textFieldStyle(.roundedBorder).disabled(worker == nil)
            Text("Relative paths").fontWeight(.medium)
            TextEditor(text: $paths).disabled(worker == nil).font(.system(.body, design: .monospaced)).autocorrectionDisabled()
                .scrollContentBackground(.hidden).padding(6).frame(height: 105)
                .background(.paper, in: RoundedRectangle(cornerRadius: 8)).accessibilityLabel("Relative paths")
            Text("One exact file per line, up to 64. List the full plan. If accepted, it replaces this run’s previous claims. No wildcards or absolute paths.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func identifier(_ index: FileClaimIndex, _ worker: FileClaimWorker) -> some View {
        let run = model.item(AgentRun.self, id: worker.id)
        let label = index.entry(worker.id)?.label ?? run?.teamMemberName ?? run?.agent ?? "Former worker"
        return HStack(spacing: 8) {
            Text(verbatim: label).lineLimit(1).fontWeight(.semibold).help(label)
            Spacer(minLength: 0)
            Text(worker.id.uuidString).font(.system(size: 11, design: .monospaced)).foregroundStyle(.mutedInk).fixedSize()
        }
    }

    private func review(_ index: FileClaimIndex, worker: FileClaimWorker, plan: FileClaimPlan) -> some View {
        let conflicts = index.conflicts(plan, for: worker.id)
        let prior = index.board.slot(worker.id)
        return VStack(alignment: .leading, spacing: 10) {
            identifier(index, worker)
            if conflicts.isEmpty {
                InfoTag("All files available", symbol: "checkmark.circle", color: .good)
                Text("This becomes the full plan. Any held files omitted below will be released.")
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                InfoTag("Request will wait", symbol: "clock", color: .amber)
                Text("No new files will be claimed. Existing claims stay in place.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            if prior?.waiting != nil { Text("The previous waiting request will be replaced.").foregroundStyle(.amber) }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if conflicts.contains(where: { $0.reason == .spelling }) {
                        Button("Preview exact owner spellings") {
                            do {
                                let next = try index.usingOwnerSpellings(plan, for: worker.id)
                                paths = next.paths.joined(separator: "\n")
                                proposal = next
                            } catch { problem = error.localizedDescription }
                        }.help("Replace case and Unicode variants in this preview. No files move.")
                    }
                    if conflicts.isEmpty { FileClaimReleases(plan: plan, held: prior?.held) }
                    FileClaimPlanPanel(title: "New request", plan: plan, color: .brand, all: true)
                    if !conflicts.isEmpty { FileClaimDisputes(index: index, conflicts: conflicts, all: true) }
                    if let held = prior?.held {
                        FileClaimPlanPanel(title: "Currently held", plan: held, color: .tide, all: true)
                    }
                }
            }.frame(height: 215)
        }
    }

    private func consent(_ index: FileClaimIndex, _ worker: FileClaimWorker) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            identifier(index, worker)
            Text("Anyone with the pass and both IDs can read this run’s plans, including paths and intended changes. They can replace, retry, withdraw or release them here until you revoke access or the run ends.")
                .fixedSize(horizontal: false, vertical: true)
            Text("They can test for overlaps. They cannot read other plans, transfer files or change repository settings.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.mutedInk)
            if index.board.slot(worker.id)?.hasGrant == true {
                Text("The previous pass will stop working immediately.").foregroundStyle(.amber)
            }
            Text("Only share this pass with a trusted local worker. Granting access starts no processes and changes no client settings.")
                .fixedSize(horizontal: false, vertical: true).fontWeight(.medium)
        }
    }

    private func receipt(_ board: FileClaimBoard, _ worker: FileClaimWorker, _ pass: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Give these values only to the named worker. The pass appears once. Keep it out of prompts, command arguments and shared shell profiles.")
                .fixedSize(horizontal: false, vertical: true)
            value("Repository ID", board.id.uuidString)
            value("Run ID", worker.id.uuidString)
            value("DAYMARK_CLAIM_PASS", pass)
            Text("Pass the secret privately in the client’s environment. Start with daymarkctl claim status to get a revision before editing.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func value(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.callout).foregroundStyle(.mutedInk)
            Text(verbatim: text).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
        }
    }

    private func submit() {
        if pass != nil { dismiss(); return }
        problem = nil
        do {
            switch dialog.kind {
            case .repository:
                if deleting, let board = dialog.board {
                    try service.delete(board)
                    finish(board: nil)
                } else {
                    let saved = try service.save(dialog.board, name: name, sharesCounts: sharesCounts)
                    finish(board: saved.id)
                }
            default:
                guard let board = snapshot, let worker else { throw DaymarkError("Choose an active run.") }
                if access {
                    pass = try service.authorize(on: board, for: worker)
                    model.reload()
                } else if case .review(let action) = dialog.kind {
                    let saved = try service.apply(action, on: board, to: worker)
                    finish(board: saved.id, run: saved.slot(worker.id)?.id)
                } else if let proposal {
                    let request = FileClaimRequest.submit(purpose: proposal.purpose, paths: proposal.paths)
                    let saved = try service.apply(.request(request), on: board, to: worker)
                    finish(board: saved.id, run: worker.id)
                } else {
                    proposal = try FileClaimPlan(purpose: purpose, paths: FileClaimPlan.lines(paths))
                }
            }
        } catch {
            model.reload()
            problem = error.localizedDescription
            if case .plan = dialog.kind, let old = snapshot, let worker,
               let current = model.item(FileClaimBoard.self, id: old.id), current.revision != old.revision,
               worker.matches(model.item(AgentRun.self, id: worker.id)) {
                replacement = current
                problem = "Another client changed this repository. Review the latest claims with your draft intact."
            }
        }
    }

    private func resume(_ board: FileClaimBoard) {
        updatedBoard = board
        replacement = nil
        proposal = nil
        pass = nil
        access = false
        problem = nil
    }

    private func finish(board: UUID?, run: UUID? = nil) {
        model.reload()
        dismiss()
        model.showClaims(run.map(FileClaimDestination.worker) ?? .all, board: board)
    }
}
