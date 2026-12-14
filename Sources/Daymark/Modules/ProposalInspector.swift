import DaymarkCore
import SwiftUI

struct ProposalInspector: View {
    @EnvironmentObject private var model: Workspace
    let value: ChangeProposal
    let confirm: (ProposalDecision) -> Void
    @State private var selected: Set<String>
    @State private var review: ProposalReview?
    @State private var problem: String?

    init(value: ChangeProposal, confirm: @escaping (ProposalDecision) -> Void) {
        self.value = value
        self.confirm = confirm
        _selected = State(initialValue: value.state == .pending ? Set(value.rows.map(\.key)) : value.selected)
    }

    var body: some View {
        Group {
            if let problem {
                VStack {
                    ProposalBanner(message: problem)
                    Button("Reload") { model.reload() }
                }.panel()
            } else if let review, review.proposal == value {
                content(review)
            } else {
                ProgressView("Checking changes…").controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: model.revision) {
            let id = value.id
            let tasks = model.tasks
            let service = ProposalService(database: model.db)
            do {
                let current = try await Task.detached(priority: .userInitiated) {
                    try service.review(id, taskSnapshot: tasks)
                }.value
                guard !Task.isCancelled else { return }
                guard current.proposal == value else { model.reload(); return }
                problem = nil
                review = current
            } catch {
                guard !Task.isCancelled else { return }
                problem = error.localizedDescription
            }
        }
    }

    private var pending: Bool { value.state == .pending }

    private func content(_ review: ProposalReview) -> some View {
        let choices = pending ? selected : value.selected
        let issues = pending ? review.issues(for: choices) : [:]
        let warnings = pending ? review.warnings(for: choices) : [:]
        return VStack(spacing: 11) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 11) {
                        introduction
                        if pending {
                            let days = issues.isEmpty ? review.impact(for: choices) : []
                            selectionTools(review, days: days) { key in proxy.scrollTo(key, anchor: .top) }
                        }
                        ForEach(value.rows) { row in
                            let included = choices.contains(row.key)
                            let locked = review.conflicts[row.key] ?? issues[row.key]
                            change(row, included: included, locked: locked, warnings: warnings[row.key] ?? [],
                                   canInclude: locked != nil && review.readyKeys().contains(row.key))
                                .id(row.key)
                        }
                    }.padding(1)
                }
                footer(review, issues: issues, warnings: warnings.count) {
                    let affected = issues.isEmpty ? Set(warnings.keys) : Set(issues.keys)
                    if let first = value.rows.first(where: { affected.contains($0.key) }) {
                        proxy.scrollTo(first.key, anchor: .top)
                    }
                }
            }
        }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(verbatim: value.title).font(.system(size: 19, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Spacer(minLength: 0)
                if !pending { InfoTag(value.statusText, color: value.state.color).fixedSize() }
            }
            ProposalIdentity(value: value)
            Text(verbatim: value.reason)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if let date = value.decidedAt {
                Label("\(value.state.title) on \(date.formatted(date: .abbreviated, time: .shortened))",
                      systemImage: "clock.arrow.circlepath").font(.callout).foregroundStyle(.mutedInk)
            }
        }.padding(.horizontal, 2)
    }

    private func selectionTools(_ review: ProposalReview, days: [ProposalDayImpact],
                                jump: @escaping (String) -> Void) -> some View {
        HStack(spacing: 9) {
            Text("\(selected.count) of \(value.rows.count) selected").font(.callout.weight(.semibold)).monospacedDigit()
            if !days.isEmpty {
                ProposalImpactButton(value: value, days: days, jump: jump)
            }
            Spacer(minLength: 0)
            if !review.conflicts.isEmpty && selected != review.readyKeys() {
                Button("Select ready") { selected = review.readyKeys() }
                    .disabled(selected == review.readyKeys())
                    .help("Select every change that can be applied now")
            }
            Button("All") { selected = review.allKeys }.disabled(selected == review.allKeys)
            Button("None") { selected.removeAll() }.disabled(selected.isEmpty)
        }.buttonStyle(.link).padding(.horizontal, 2).padding(.vertical, 2)
    }

    private func change(_ row: ChangeProposal.Row, included: Bool, locked: String?,
                        warnings: [String], canInclude: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if pending {
                    Toggle("Include \(row.title)", isOn: Binding(get: { included }, set: { on in
                        if on { selected.insert(row.key) }
                        else { selected.remove(row.key) }
                    })).labelsHidden().toggleStyle(.checkbox).help("Choose this change")
                }
                InfoTag("\(value.number(row.key)). \(row.operation.title)", symbol: row.operation.symbol,
                        color: row.operation.color)
                if !pending && value.state != .declined {
                    InfoTag(included ? value.state.title : "Skipped", color: included ? value.state.color : .mutedInk,
                            dense: true)
                }
                Spacer(minLength: 0)
                source(row, changed: locked != nil)
            }
            Text(verbatim: row.before?.title ?? row.title).font(.system(size: 14.5, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if !row.reason.isEmpty {
                Text(verbatim: row.reason).foregroundStyle(.mutedInk)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            ProposalDiff(value: value, row: row)
            if let locked {
                ProposalBanner(message: locked)
                if canInclude {
                    Button("Include required changes", systemImage: "link.badge.plus") {
                        includeRequired(row)
                    }.help("Include all changes needed by this selection")
                }
            }
            ForEach(warnings, id: \.self) { warning in ProposalBanner(message: warning, blocking: false) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).panel(padding: 15)
        .overlay {
            if locked != nil && included {
                RoundedRectangle(cornerRadius: 17).strokeBorder(Color.coral.opacity(0.7)).allowsHitTesting(false)
            }
        }
    }

    /// Walk backwards through the validated, topologically ordered rows.
    /// Only include ancestors of this change. Unrelated choices stay intact.
    private func includeRequired(_ row: ChangeProposal.Row) {
        var required = Set(row.requires)
        for prior in value.rows.reversed() where required.contains(prior.key) { required.formUnion(prior.requires) }
        selected.formUnion(required)
    }

    @ViewBuilder private func source(_ row: ChangeProposal.Row, changed: Bool) -> some View {
        let title = pending && !changed ? "Open original" : "Open current"
        let id = row.recordID
        switch row.operation {
        case .createProject:
            if model.projects.contains(where: { $0.id == id }) {
                open(title) { model.go(.projects, id: id) }
            }
        case .createTask, .editTask:
            if let task = model.tasks.first(where: { $0.id == id }) {
                open(title) { model.editTask(task) }
            }
        case .appendNote:
            if model.items(Note.self).contains(where: { $0.id == id }) {
                open(title) { model.go(.library, id: id) }
            }
        }
    }

    private func open(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(verbatim: title)
                Image(systemName: "arrow.up.right").imageScale(.small)
            }
        }.buttonStyle(.link).font(.callout)
    }

    private func footer(_ review: ProposalReview, issues: [String: String], warnings: Int,
                        jump: @escaping () -> Void) -> some View {
        VStack(spacing: 11) {
            Divider()
            HStack(spacing: 10) {
                if pending {
                    Button("Decline…") { confirm(ProposalDecision(review, .decline)) }.fixedSize()
                    Spacer(minLength: 0)
                    if !issues.isEmpty || warnings > 0 {
                        let text = issues.isEmpty ? "\(warnings) to check" : "\(issues.count) blocked"
                        Button(action: jump) {
                            Label(text, systemImage: "exclamationmark.circle")
                                .font(.callout.weight(.medium)).foregroundStyle(issues.isEmpty ? Color.amber : .coral)
                        }.buttonStyle(.plain).help("Jump to the first affected change")
                    }
                    Button(selected.count == 1 ? "Review 1 change…" : "Review \(selected.count) changes…") { confirm(ProposalDecision(review, .apply, selected)) }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                        .disabled(selected.isEmpty || !issues.isEmpty).fixedSize()
                        .help("Check the final selection before applying changes")
                } else {
                    Button("Remove receipt…") { confirm(ProposalDecision(review, .remove)) }
                    Spacer(minLength: 0)
                    if value.state == .applied {
                        Button("Undo group…", systemImage: "arrow.uturn.backward") { confirm(ProposalDecision(review, .undo)) }
                            .help("Undo all approved changes together if the records are still unchanged")
                    }
                }
            }
        }
    }
}
