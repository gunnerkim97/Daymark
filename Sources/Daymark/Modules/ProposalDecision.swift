import DaymarkCore
import SwiftUI

struct ProposalDecision: Identifiable, Sendable {
    enum Action: Sendable { case apply, decline, remove, undo }
    let id = UUID()
    let action: Action
    let review: ProposalReview
    let included: Set<String>
    var value: ChangeProposal { review.proposal }
    var affected: [ChangeProposal.Row] { value.rows.filter { included.contains($0.key) } }

    init(_ review: ProposalReview, _ action: Action, _ selection: Set<String> = []) {
        self.review = review
        self.action = action
        included = action == .undo ? review.proposal.selected : selection
    }

    var title: String {
        switch action {
        case .apply: return included.count == 1 ? "Apply this change?" : "Apply \(included.count) changes?"
        case .undo: return included.count == 1 ? "Undo this change?" : "Undo \(included.count) changes together?"
        case .decline: return "Decline this proposal?"
        case .remove: return "Remove this receipt?"
        }
    }

    var message: String {
        switch action {
        case .apply:
            let remaining = value.rows.count - included.count
            let suffix = remaining == 0 ? "" :
                remaining == 1 ? " The skipped change stays in History only." : " The \(remaining) skipped changes stay in History only."
            return "Daymark will save the selection in one step. You can undo the group in History while the records stay unchanged." + suffix
        case .undo:
            return "Daymark will restore edited records and remove items created by this group. If anything has changed or links to a new item, nothing will be undone."
        case .decline:
            return "No tasks, notes or projects will change. The draft will stay in History until you remove it. This decision is final."
        case .remove:
            return "This permanently removes the local receipt and its undo option. The underlying work and prior backups stay intact. The same draft can be submitted again."
        }
    }

    var button: String {
        switch action {
        case .apply: return included.count == 1 ? "Apply 1 change" : "Apply \(included.count) changes"
        case .undo: return "Undo group"
        case .decline: return "Decline proposal"
        case .remove: return "Remove receipt"
        }
    }

    var completion: String {
        switch action {
        case .apply: return included.count == 1 ? "Applied 1 change" : "Applied \(included.count) changes"
        case .undo: return "Undid the group"
        case .decline: return "Proposal declined"
        case .remove: return "Receipt removed"
        }
    }

    fileprivate func commit(using service: ProposalService) throws -> ChangeProposal? {
        switch action {
        case .apply: return try service.apply(review, selected: included)
        case .undo: try service.undo(review)
        case .decline: try service.decline(review)
        case .remove: try service.remove(review); return nil
        }
        return try service.review(value.id).proposal
    }
}

struct ProposalDecisionSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let request: ProposalDecision
    let completion: (ChangeProposal?) -> Void
    @State private var saving = false
    @State private var problem: String?

    var body: some View {
        let value = request.value
        let active = model.enabled(.proposals) && value.missingModule(in: model) == nil
        let details = !request.affected.isEmpty
        VStack(alignment: .leading, spacing: 14) {
            Text(request.title).font(.title2.bold())
            if active {
                if details {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            summary(value)
                            let warnings = request.action == .apply ? request.review.warnings(for: request.included) : [:]
                            ForEach(request.affected) { row in
                                selected(row, warnings: warnings[row.key] ?? [])
                            }
                        }.padding(1)
                    }
                    .frame(height: problem == nil ? 336 : 265)
                } else {
                    summary(value)
                }
                if let problem { ProposalBanner(message: problem) }
            } else {
                ProposalBanner(message: "A required module is off. Close this sheet and review your settings.")
            }
            Divider()
            HStack(spacing: 10) {
                if saving { ProgressView().controlSize(.small) }
                Spacer()
                Button(problem == nil ? "Cancel" : "Close") { dismiss() }
                    .keyboardShortcut(.cancelAction).disabled(saving)
                // Deliberately no default action or Return shortcut on any decision.
                if problem == nil && active {
                    if request.action == .apply {
                        Button(request.button, action: commit).buttonStyle(.borderedProminent).disabled(saving)
                    } else {
                        Button(request.button, role: request.action == .undo ? nil : .destructive, action: commit)
                            .buttonStyle(.borderedProminent).tint(.coral).disabled(saving)
                            .accessibilityHint(request.message)
                    }
                }
            }
        }
        .padding(22).frame(width: 520)
        .interactiveDismissDisabled(saving)
    }

    private func summary(_ value: ChangeProposal) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(verbatim: value.title).font(.headline).fixedSize(horizontal: false, vertical: true)
            ProposalIdentity(value: value)
            Text(request.message).fixedSize(horizontal: false, vertical: true)
            ProposalCounts(rows: request.affected.isEmpty ? value.rows : request.affected)
        }
    }

    private func selected(_ row: ChangeProposal.Row, warnings: [String]) -> some View {
        let undo = request.action == .undo
        let label = undo ? (row.isCreation ? "Remove" : "Restore") : row.operation.title
        return VStack(alignment: .leading, spacing: 9) {
            InfoTag("\(request.value.number(row.key)). \(label)", symbol: row.operation.symbol,
                    color: undo && row.isCreation ? .coral : row.operation.color)
            Text(verbatim: undo ? row.title : row.before?.title ?? row.title)
                .font(.headline).fixedSize(horizontal: false, vertical: true)
            ProposalDiff(value: request.value, row: row, reversing: undo)
            ForEach(warnings, id: \.self) { warning in ProposalBanner(message: warning, blocking: false) }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 13)
    }

    private func commit() {
        guard !saving, model.enabled(.proposals), request.value.missingModule(in: model) == nil else { return }
        saving = true
        let service = ProposalService(database: model.db)
        let frozen = request
        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) { try frozen.commit(using: service) }.value
                model.reload()
                completion(result)
                dismiss()
                model.toast(frozen.completion)
            } catch {
                model.reload()
                problem = error.localizedDescription
                saving = false
            }
        }
    }
}
