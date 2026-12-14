import DaymarkCore
import SwiftUI

extension ChangeProposal.Operation {
    var symbol: String {
        switch self {
        case .createProject: return "folder.badge.plus"
        case .createTask: return "plus.circle"
        case .editTask: return "pencil"
        case .appendNote: return "text.append"
        }
    }
    var color: Color {
        switch self {
        case .createProject: return .iris
        case .createTask: return .good
        case .editTask: return .brand
        case .appendNote: return .tide
        }
    }
}

extension ChangeProposal.State {
    var title: String {
        switch self {
        case .pending: return "Pending"
        case .applied: return "Applied"
        case .declined: return "Declined"
        case .undone: return "Undone"
        }
    }
    var color: Color {
        switch self {
        case .pending: return .brand
        case .applied: return .good
        case .declined: return .mutedInk
        case .undone: return .amber
        }
    }
}

extension ChangeProposal {
    @MainActor func missingModule(in model: Workspace) -> ModuleID? {
        for row in rows {
            if row.after != nil && !model.enabled(.tasks) { return .tasks }
            if (row.operation == .createProject || row.before?.projectID != nil || row.after?.projectID != nil)
                && !model.enabled(.projects) { return .projects }
            if row.operation == .appendNote && !model.enabled(.library) { return .library }
        }
        return nil
    }

    var statusText: String {
        if state == .applied && isPartial { return "Applied \(applied.count) of \(rows.count)" }
        return state.title
    }
    var countText: String { rows.count == 1 ? "1 change" : "\(rows.count) changes" }
    var primarySymbol: String {
        if let kind = rows.first?.operation, rows.allSatisfy({ $0.operation == kind }) { return kind.symbol }
        return "square.stack.3d.up"
    }
    var primaryColor: Color {
        if let kind = rows.first?.operation, rows.allSatisfy({ $0.operation == kind }) { return kind.color }
        return .iris
    }

    func number(_ id: String) -> Int { (rows.firstIndex { $0.key == id } ?? 0) + 1 }
}

/// Group by affected kind instead of using a single run-on summary.
struct ProposalCounts: View {
    let rows: [ChangeProposal.Row]
    var body: some View {
        TagFlow(gap: 5) {
            let tasks = rows.filter { $0.after != nil }.count
            let projects = rows.filter { $0.operation == .createProject }.count
            let notes = rows.filter { $0.operation == .appendNote }.count
            if tasks > 0 { InfoTag(tasks == 1 ? "1 task" : "\(tasks) tasks", symbol: "checklist", dense: true) }
            if projects > 0 {
                InfoTag(projects == 1 ? "1 project" : "\(projects) projects", symbol: "folder", color: .iris, dense: true)
            }
            if notes > 0 { InfoTag(notes == 1 ? "1 note" : "\(notes) notes", symbol: "doc.text", color: .tide, dense: true) }
        }
    }
}

struct ProposalIdentity: View {
    let value: ChangeProposal
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "person").imageScale(.small)
            Text(verbatim: value.author).lineLimit(1).truncationMode(.middle).help(value.author)
            InfoTag("Unverified", color: .mutedInk, dense: true).fixedSize()
                .help("The submitter supplied this name. Daymark cannot verify it.")
            Spacer(minLength: 8)
            Text(value.createdAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                .monospacedDigit().fixedSize()
        }.font(.callout).foregroundStyle(.mutedInk)
    }
}

struct ProposalBanner: View {
    let message: String
    var blocking = true
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: blocking ? "exclamationmark.circle" : "exclamationmark.triangle")
            Text(verbatim: message).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout.weight(.medium))
        .foregroundStyle(blocking ? Color.coral : .amber)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((blocking ? Color.coral : .amber).opacity(0.085), in: RoundedRectangle(cornerRadius: 8))
    }
}
