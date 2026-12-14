import SwiftUI
import DaymarkCore

struct WaitDetails: View {
    @EnvironmentObject private var model: Workspace
    let item: WaitItem
    let view: WaitAnalysis
    @Binding var panel: WaitPanel?
    private var board: WaitBoard { view.board }
    private var rule: WaitRequirement { item.requirement }
    private var state: WaitState { view.states[item.id] ?? .unknown }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let report = item.report { review(report) }
            if let receipt = item.receipt { arrival(receipt) }
            inputs
            let users = board.items.filter { $0.requirement.alternatives.contains { $0.contains(item.id) } }
            if !users.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Used by").font(.headline)
                    ForEach(users) { row in link(row) }
                }.panel()
            }
            access
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                InfoTag(state.label, symbol: state.symbol, color: state.ink)
                if view.stale.contains(item.id) { InfoTag("Stale receipt", color: .amber) }
                Spacer()
                Button("Edit") { panel = .edit(board, item) }
                IconButton("Remove delivery", "trash") { confirm(.remove(item.id), "Remove delivery") }
            }
            Text(verbatim: item.title).font(.system(size: 19, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            if !item.owner.isEmpty {
                Label(item.owner, systemImage: "person").foregroundStyle(.mutedInk)
            }
            Text(explanation).fixedSize(horizontal: false, vertical: true)
            if let id = rule.run, let run = model.waitLinks.first(where: { $0.id == id }) {
                Button { model.go(.agents, id: id) } label: {
                    Label(run.title, systemImage: "arrow.up.right.square").lineLimit(2)
                }.buttonStyle(.link).help("Open linked run")
            }
            if !rule.alternatives.isEmpty && !view.current.contains(item.id) &&
                rule.alternatives.count < WaitBoard.routeLimit && board.items.count < WaitBoard.limit {
                Button("Try an alternative", systemImage: "arrow.triangle.branch") {
                    panel = .trial(board, item)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private var explanation: String {
        switch state {
        case .loop: "Every option here needs another member of a closed group. Test a sample or edit the requirements."
        case .behind: "At least one input in every option is held up by a closed group."
        case .outside: "Someone outside this board needs to supply this item. Record it when it arrives."
        case .unknown: "An outside report is missing. This could become possible after it arrives."
        case .ready: "The stated inputs are available. Record the delivery only after you receive it."
        case .later: "This could start in round \(view.rounds[item.id] ?? 2) if each earlier delivery succeeds."
        case .received: "The recorded inputs still match. A new version can invalidate later receipts."
        }
    }

    private func confirm(_ change: WaitChange, _ title: String) {
        panel = .review(board, item, change, title)
    }

    private func review(_ report: WaitReport) -> some View {
        let allowed = view.receivable(report, for: item.id)
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                InfoTag("New report", symbol: "tray", color: .brand)
                Spacer()
                Text(report.date.formatted(date: .abbreviated, time: .shortened)).font(.callout).foregroundStyle(.mutedInk)
            }
            Text(report.signal == .waiting ? "The ticket holder is waiting." : "The ticket holder reports a delivery.")
                .font(.headline)
            if report.signal == .delivered {
                if !allowed { Text("An input changed. Ask for a fresh report.").foregroundStyle(.amber) }
                else { Text("Check the work yourself before accepting this report.") }
                bindings(report.inputs)
            }
            HStack {
                Button("Dismiss report") { confirm(.dismiss(item.id), "Dismiss report") }
                if allowed {
                    Button("Review delivery") { confirm(.accept(item.id), "Accept delivery") }.buttonStyle(.borderedProminent)
                }
            }
        }.panel()
    }

    private func arrival(_ receipt: WaitReceipt) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Receipt").font(.headline)
                Spacer()
                Text(receipt.date.formatted(date: .abbreviated, time: .standard)).font(.callout).monospacedDigit()
            }
            if view.stale.contains(item.id) {
                Text("An input changed or was withdrawn. This version cannot unlock work.")
                    .foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
            }
            bindings(receipt.inputs)
            Button("Withdraw receipt") { confirm(.withdraw(item.id), "Withdraw receipt") }.controlSize(.small)
        }.panel()
    }

    private func bindings(_ inputs: [WaitBinding]) -> some View {
        ForEach(inputs, id: \.id) { evidence in
            if let row = board.item(evidence.id) {
                let matches = row.receipt?.version == evidence.version && view.current.contains(row.id)
                HStack {
                    Text(verbatim: row.title).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    Text(String(evidence.version.uuidString.prefix(8))).font(.system(.callout, design: .monospaced))
                        .foregroundStyle(.mutedInk).help(evidence.version.uuidString)
                    InfoTag(matches ? "Current" : "Changed", color: matches ? .tide : .amber, dense: true)
                }
            }
        }
    }

    private var inputs: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(rule.alternatives.isEmpty ? "Delivery" : "What it needs").font(.headline)
            if rule.alternatives.isEmpty {
                Text(rule.outside ? "Record the outside item when it arrives." : "No other delivery is required.")
                    .font(.callout).foregroundStyle(.mutedInk)
                record([])
            } else {
                Text("All inputs in any one option are enough. Choose the option actually used.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                ForEach(rule.alternatives.indices, id: \.self) { index in
                    let group = rule.alternatives[index]
                    let count = group.filter(view.current.contains).count
                    Divider()
                    HStack {
                        Text("Option \(index + 1)").fontWeight(.medium)
                        Spacer()
                        Text("\(count) of \(group.count) received").font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                    }
                    ForEach(group, id: \.self) { id in
                        if let row = board.item(id) { link(row) }
                    }
                    if count == group.count { record(group) }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func record(_ group: [UUID]) -> some View {
        let label = item.receipt == nil ? "Record delivery" : "Record new version"
        return Button(label, systemImage: "checkmark.circle") { confirm(.record(item.id, using: group), label) }
            .buttonStyle(.borderedProminent)
    }

    private func link(_ row: WaitItem) -> some View {
        let state = view.states[row.id] ?? .unknown
        return Button {
            model.go(.waits, id: board.id, section: .waitDelivery(row.id))
        } label: {
            HStack {
                Text(verbatim: row.title).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                InfoTag(state.label, color: state.ink, dense: true)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help("Inspect \(row.title)")
    }

    private var access: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("One-use report", systemImage: "ticket").font(.headline)
            Text("Invite an update about this delivery. A report never accepts the work or sends a message.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if item.report != nil {
                Text("Review the current report before issuing a ticket.").font(.callout)
            } else {
                HStack {
                    Button(item.acceptingReports ? "Replace ticket…" : "Issue ticket…") { panel = .permit(board, item) }
                    if item.acceptingReports { Button("Revoke") { confirm(.revoke(item.id), "Revoke ticket") } }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }
}
