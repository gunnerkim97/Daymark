import DaymarkCore
import SwiftUI

struct FileClaimDetail: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.narrowPage) private var narrow
    let index: FileClaimIndex
    let entry: FileClaimIndex.Entry
    let target: FileClaimDestination
    let present: (FileClaimDialog.Kind) -> Void

    private var orderedConflicts: [FileClaimConflict] {
        guard case .dispute(let id, let path) = target else { return entry.conflicts }
        let match: (FileClaimConflict) -> Bool = { $0.ownerID == id && $0.held.utf8.elementsEqual(path.utf8) }
        return entry.conflicts.filter(match) + entry.conflicts.filter { !match($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            if let review = entry.review {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "clock")
                    Text(review).fontWeight(.semibold)
                    Text("No files expire automatically.").fixedSize(horizontal: false, vertical: true)
                }.foregroundStyle(.iris)
            }
            actions
            if entry.slot.held == nil && entry.slot.waiting == nil {
                Text(entry.canEdit ? "Tool access granted. No files requested yet." : "Tool access stopped when this run ended.")
                    .foregroundStyle(.mutedInk)
            } else {
                let layout = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) :
                    AnyLayout(HStackLayout(alignment: .top, spacing: 14))
                layout {
                    if let plan = entry.slot.waiting {
                        FileClaimPlanPanel(title: "Requested by \(entry.label)", plan: plan, color: .amber)
                    }
                    if !entry.conflicts.isEmpty {
                        FileClaimDisputes(index: index, conflicts: orderedConflicts) { owner in
                            model.showClaims(.worker(owner), board: index.board.id)
                        }
                    }
                }
                if let plan = entry.slot.held {
                    FileClaimPlanPanel(title: "Held by \(entry.label)", plan: plan, color: .tide)
                }
            }
        }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
            .background(.canvas, in: RoundedRectangle(cornerRadius: 12))
    }

    private var actions: some View {
        HStack(spacing: 9) {
            if entry.canEdit {
                Button(entry.slot.held == nil && entry.slot.waiting == nil ? "Claim files…" : "Edit plan…") { present(.plan) }
                if entry.ready {
                    Button("Retry…") { present(.review(.request(.retry))) }.buttonStyle(.borderedProminent)
                } else if entry.mayTransfer {
                    Button("Hand off…") { present(.review(.handoff)) }.buttonStyle(.borderedProminent)
                } else if entry.review != nil && entry.slot.held != nil {
                    Button("Confirm use…") { present(.review(.confirm)) }
                }
            }
            if entry.slot.held != nil {
                Button("Release…") { present(.review(.request(.release))) }
                    .help("Release held files and withdraw this worker’s request")
            } else if entry.slot.waiting != nil {
                Button("Withdraw…") { present(.review(.request(.withdraw))) }
            }
            Spacer(minLength: 0)
            if !narrow && entry.slot.hasGrant {
                InfoTag(entry.canEdit ? "CLI access" : "CLI inactive", symbol: "terminal", color: .mutedInk, dense: true)
            }
            Menu {
                if let run = entry.run, FileClaimWorker(run) == entry.slot.worker {
                    Button("Open run in Agents") { model.go(.agents, id: run.id) }
                    if model.enabled(.tasks), let task = run.taskID, model.item(WorkItem.self, id: task) != nil {
                        Button("See teammates in Status") { model.go(.agents, id: task, section: .workerStatus) }
                    }
                }
                if entry.canEdit && entry.slot.worker.provider == .external {
                    Button(entry.slot.hasGrant ? "Replace CLI pass…" : "Grant CLI access…") { present(.access) }
                }
                if entry.slot.hasGrant { Button("Revoke CLI access…") { present(.review(.revoke)) } }
                if entry.slot.waiting != nil && entry.slot.held != nil {
                    Button("Withdraw request only…") { present(.review(.request(.withdraw))) }
                }
                if entry.canEdit && entry.slot.held != nil && (entry.review == nil || entry.ready || entry.mayTransfer) {
                    Button("Confirm continued use…") { present(.review(.confirm)) }
                }
                Divider()
                Button("Remove worker…") { present(.review(.removeWorker)) }
            } label: {
                Image(systemName: "ellipsis.circle").frame(width: 22)
            }.menuStyle(.borderlessButton).fixedSize().help("More actions for \(entry.label)")
                .accessibilityLabel("More actions for \(entry.label)")
        }.controlSize(narrow ? .small : .regular)
    }
}

struct FileClaimPlanPanel: View {
    let title: String
    let plan: FileClaimPlan
    let color: Color
    var all = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(verbatim: title).fontWeight(.semibold).foregroundStyle(color).lineLimit(1).help(title)
                Spacer(minLength: 0)
                Text(plan.confirmedAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(.caption).foregroundStyle(.mutedInk).monospacedDigit().fixedSize().help(plan.confirmedAt.formatted())
            }
            Text(verbatim: plan.purpose).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            FileClaimPaths(paths: plan.paths, all: all)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct FileClaimPaths: View {
    let paths: [String]
    var all = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(paths.prefix(all ? paths.count : 3).enumerated()), id: \.offset) { _, path in
                FileClaimPathLabel(path: path)
            }
            if !all && paths.count > 3 {
                DisclosureGroup("More files (\(paths.count - 3))") {
                    ForEach(Array(paths.dropFirst(3).enumerated()), id: \.offset) { _, path in
                        FileClaimPathLabel(path: path)
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct FileClaimPathLabel: View {
    let path: String
    var body: some View {
        Text(verbatim: path).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 7).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
            .background(.paper, in: RoundedRectangle(cornerRadius: 5))
    }
}

struct FileClaimDisputes: View {
    let index: FileClaimIndex
    let conflicts: [FileClaimConflict]
    var all = false
    var openOwner: ((UUID) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(conflicts.prefix(all ? conflicts.count : 2).enumerated()), id: \.offset) { _, item in
                dispute(item)
            }
            if !all && conflicts.count > 2 {
                DisclosureGroup("More overlaps (\(conflicts.count - 2))") {
                    ForEach(Array(conflicts.dropFirst(2).enumerated()), id: \.offset) { _, item in
                        dispute(item)
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dispute(_ item: FileClaimConflict) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if let owner = index.entry(item.ownerID) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let openOwner {
                        Button { openOwner(owner.id) } label: {
                            HStack(spacing: 5) {
                                Text("Held by \(owner.label)").fontWeight(.semibold).lineLimit(1)
                                Image(systemName: "arrow.up.right").font(.caption)
                            }
                        }.buttonStyle(.plain).foregroundStyle(.tide).help("Open claims for \(owner.label)")
                    } else {
                        Text("Held by \(owner.label)").fontWeight(.semibold).foregroundStyle(.tide).lineLimit(1).help(owner.label)
                    }
                    Spacer(minLength: 0)
                    Text(owner.reference).font(.system(size: 11, design: .monospaced)).foregroundStyle(.mutedInk)
                }
                if let review = owner.review { InfoTag(review, color: .iris, dense: true) }
                if let plan = owner.slot.held {
                    Text(verbatim: plan.purpose).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            FileClaimPathLabel(path: item.held)
            if item.reason != .exact {
                InfoTag(item.reason.label, symbol: "exclamationmark.triangle", color: .amber)
                Text("Requested spelling").font(.callout).foregroundStyle(.mutedInk)
                FileClaimPathLabel(path: item.requested)
                if item.reason == .spelling {
                    DisclosureGroup("Compare Unicode values") {
                        codePoints("Held", item.held)
                        codePoints("Requested", item.requested)
                    }
                }
                Text("Correct the plan before a handoff.").font(.callout).foregroundStyle(.amber)
            }
        }
    }

    private func codePoints(_ title: String, _ path: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).fontWeight(.medium)
            Text(path.unicodeScalars.map { String(format: "%04X", $0.value) }.joined(separator: " "))
                .font(.system(size: 11, design: .monospaced)).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
