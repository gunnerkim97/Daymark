import DaymarkCore
import SwiftUI

extension FileClaimAction {
    var title: String {
        switch self {
        case .handoff: "Hand off files"
        case .confirm: "Confirm continued use"
        case .revoke: "Revoke CLI access"
        case .removeWorker: "Remove worker"
        case .request(.release): "Release files"
        case .request(.withdraw): "Withdraw request"
        case .request(.retry): "Retry request"
        case .request(.submit): "Submit plan"
        }
    }

    var effect: String {
        switch self {
        case .handoff:
            "Transfer every overlap and grant the full request. Other workers keep their remaining files."
        case .confirm:
            "Record that the worker still needs these files. This resets the 12-hour review clock without changing the plan."
        case .revoke:
            "Disable this worker’s CLI pass immediately. Existing claims and waiting requests stay in place."
        case .removeWorker:
            "Release every held file, withdraw the waiting request and revoke CLI access for this repository. The agent run stays in Agents."
        case .request(.release):
            "Release all files and withdraw any waiting request. Existing CLI access stays active. Other requests still need an explicit retry."
        case .request(.withdraw):
            "Remove only the waiting request. Keep any held files and CLI access."
        case .request(.retry), .request(.submit):
            "Claim the entire request and release any previously held files omitted from it."
        }
    }
}

struct FileClaimReview: View {
    let index: FileClaimIndex
    let entry: FileClaimIndex.Entry
    let action: FileClaimAction

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                if case .handoff = action { InfoTag("New owner", color: .tide) }
                Text(verbatim: entry.label).fontWeight(.semibold).lineLimit(1).help(entry.label)
                Text(entry.reference).font(.system(.callout, design: .monospaced)).foregroundStyle(.mutedInk)
                Spacer()
                if let review = entry.review { InfoTag(review, color: .iris) }
            }
            Text(action.effect).fixedSize(horizontal: false, vertical: true)
            if case .handoff = action, let plan = entry.slot.waiting {
                transferTotals(plan)
                Label("Check with every worker first. Daymark cannot stop an edit.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
            }
            if entry.slot.held != nil || entry.slot.waiting != nil {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if case .handoff = action, let plan = entry.slot.waiting {
                            let extra = plan.paths.filter { !entry.conflicts.map(\.held).contains($0) }
                            FileClaimDisputes(index: index, conflicts: entry.conflicts, all: true)
                            if !extra.isEmpty {
                                Text("Also included in the plan").fontWeight(.semibold)
                                FileClaimPaths(paths: extra, all: true)
                            }
                            FileClaimReleases(plan: plan, held: entry.slot.held)
                        } else {
                            if let plan = entry.slot.waiting {
                                if case .request(.retry) = action { FileClaimReleases(plan: plan, held: entry.slot.held) }
                                FileClaimPlanPanel(title: "Requested by \(entry.label)", plan: plan, color: .amber, all: true)
                            }
                            if let plan = entry.slot.held {
                                FileClaimPlanPanel(title: "Held by \(entry.label)", plan: plan, color: .tide, all: true)
                            }
                        }
                    }
                }.frame(height: 210)
            }
        }
    }

    private func transferTotals(_ plan: FileClaimPlan) -> some View {
        let owners = Set(entry.conflicts.map(\.ownerID)).count
        let count = entry.conflicts.count
        let lost = FileClaimReleases.omitted(plan: plan, held: entry.slot.held).count
        return VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: plan.purpose).lineLimit(2).help(plan.purpose)
            TagFlow(gap: 6) {
                InfoTag(count == 1 ? "1 file moving" : "\(count) files moving", color: .tide)
                InfoTag(owners == 1 ? "1 owner" : "\(owners) owners", color: .tide)
                if lost > 0 { InfoTag("\(lost) released", color: .coral) }
            }
        }
    }
}

struct FileClaimReleases: View {
    let plan: FileClaimPlan
    let held: FileClaimPlan?

    static func omitted(plan: FileClaimPlan, held: FileClaimPlan?) -> [String] {
        let keeping = Set(plan.paths.map { Array($0.utf8) })
        return (held?.paths ?? []).filter { !keeping.contains(Array($0.utf8)) }
    }

    var body: some View {
        let lost = Self.omitted(plan: plan, held: held)
        if !lost.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("To release (\(lost.count))").fontWeight(.semibold).foregroundStyle(.coral)
                FileClaimPaths(paths: lost, all: true)
            }
        }
    }
}
