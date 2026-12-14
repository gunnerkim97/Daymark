import SwiftUI
import DaymarkCore

struct WaitOverview: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.narrowPage) private var narrow
    @State private var loopIndex = 0
    let view: WaitAnalysis
    @Binding var panel: WaitPanel?
    private var board: WaitBoard { view.board }
    private var active: WaitState? {
        if case .waitState(let selected) = model.location.section { return selected }
        return nil
    }
    private var scope: WaitReportScope? {
        if case .waitFilter(let filter) = model.location.section { return filter }
        return nil
    }
    private var reports: Bool { scope != nil || model.location.section == .waitReports }
    private var listing: [WaitItem] {
        if let scope { return scope.items(view) }
        if reports { return board.items.filter { $0.report != nil || $0.acceptingReports || view.stale.contains($0.id) } }
        if let active { return view.rows(active) }
        return board.items
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if case .waitDelivery(let id) = model.location.section {
                Button("All deliveries", systemImage: "chevron.left") { open() }.buttonStyle(.link)
                if let row = board.item(id) {
                    WaitDetails(item: row, view: view, panel: $panel)
                } else {
                    Text("This delivery was removed.").foregroundStyle(.mutedInk)
                }
            } else {
                if reports { reportsHeader }
                else {
                    totals
                    if active == nil && !view.loops.isEmpty { loopPanel }
                }
                list
            }
        }
    }

    private func open(_ section: PageSection = .main) {
        model.go(.waits, id: board.id, section: section)
    }

    private var totals: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: narrow ? 2 : 4), spacing: 10) {
            ForEach([WaitState.loop, .ready, .later, .received], id: \.self) { state in
                Button {
                    open(active == state ? .main : .waitState(state))
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: state.symbol).foregroundStyle(state.ink).frame(width: 16)
                        Text(state.label).font(.callout.weight(.medium)).lineLimit(1)
                        Spacer(minLength: 1)
                        Text("\(view.rows(state).count)").font(.system(size: 17, weight: .semibold)).monospacedDigit()
                    }.frame(height: 25).panel(padding: 10)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(active == state ? state.ink : .clear, lineWidth: 1.4))
                }.buttonStyle(.plain)
            }
        }
    }

    private var reportsHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("All deliveries", systemImage: "chevron.left") { open() }.buttonStyle(.link)
            Text("Reports and receipts").font(.headline)
            Text("Review incoming reports, check outstanding tickets or replace a stale receipt. No worker can accept a delivery here.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private var loopPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(.coral)
                Text(view.loops.count == 1 ? "A handoff is stuck" : "\(view.loops.count) groups are stuck").font(.headline)
                Spacer()
                Button("Show all") { open(.waitState(.loop)) }.buttonStyle(.link)
            }
            Text("Each option below still needs another delivery in the group. Try an approved sample to see what could move.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if view.loops.count > 1 {
                Picker("Group", selection: $loopIndex) {
                    ForEach(view.loops.indices, id: \.self) { i in
                        let first = view.loops[i].first.flatMap(board.item)
                        Text("\(i + 1)   \(first?.title ?? "Group")").tag(i)
                    }
                }.onChange(of: board.revision) { loopIndex = 0 }
            }
            if !view.loops.isEmpty {
                let loop = view.loops[view.loops.indices.contains(loopIndex) ? loopIndex : 0]
                let counts = view.alternativeCounts()
                WaitLoop(view: view, ids: loop) { open(.waitDelivery($0)) }
                let ideas = loop.compactMap { id -> (WaitItem, Int)? in
                    let count = counts[id] ?? 0
                    guard count > 0, let item = board.item(id) else { return nil }
                    return (item, count)
                }
                if let best = ideas.max(by: { $0.1 < $1.1 }) {
                    Divider()
                    HStack(spacing: 9) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: best.0.title).fontWeight(.medium).lineLimit(1)
                            Text("Could free \(best.1) of \(board.items.count)").font(.callout).foregroundStyle(.mutedInk)
                        }
                        Spacer()
                        Button("Try an alternative", systemImage: "arrow.triangle.branch") {
                            panel = .trial(board, best.0)
                        }.help("Compare first. Saving requires your approval.")
                    }
                }
            }
        }.panel()
    }

    private var list: some View {
        let items = listing
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(active?.label ?? scope?.rawValue ?? (reports ? "Check these deliveries" : "All deliveries")).font(.headline)
                Text("\(items.count)").monospacedDigit().foregroundStyle(.mutedInk)
                Spacer()
                if reports {
                    Menu {
                        Button("All reports and receipts") { open(.waitReports) }
                        ForEach(WaitReportScope.allCases, id: \.self) { filter in
                            Button(filter.rawValue) { open(.waitFilter(filter)) }
                        }
                    } label: { Label("Filter", systemImage: "line.3.horizontal.decrease.circle") }.fixedSize()
                } else {
                    Menu {
                        Button("All deliveries") { open() }
                        ForEach(WaitState.allCases, id: \.self) { option in
                            Button(option.label) { open(.waitState(option)) }
                        }
                    } label: { Label("Filter", systemImage: "line.3.horizontal.decrease.circle") }
                        .fixedSize()
                }
                if active != nil || scope != nil { Button("Clear") { open(reports ? .waitReports : .main) }.buttonStyle(.link) }
            }
            if items.isEmpty {
                if let scope {
                    Text("No \(scope.rawValue.lowercased()) on this board.").foregroundStyle(.mutedInk)
                } else if board.items.isEmpty {
                    Text("Add each delivery first. Then choose the other deliveries it needs.")
                    Button("Add delivery") { panel = .edit(board, nil) }
                } else {
                    Text(reports ? "No open reports or stale receipts. Select a delivery to invite a report." : "No deliveries in this group.")
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ForEach(items) { item in
                    Divider()
                    if let state = view.states[item.id] {
                        Button { open(.waitDelivery(item.id)) } label: {
                            HStack(spacing: 9) {
                                Image(systemName: state.symbol).foregroundStyle(state.ink).frame(width: 19)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(verbatim: item.title).fontWeight(.medium).lineLimit(2)
                                    if !item.owner.isEmpty {
                                        Text(verbatim: item.owner).foregroundStyle(.mutedInk).font(.callout).lineLimit(1)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                if !narrow {
                                    let count = item.requirement.alternatives.count
                                    Text(count > 0 ? "\(count) \(count == 1 ? "option" : "options")" : "—")
                                        .font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                                        .frame(width: 73, alignment: .trailing)
                                }
                                VStack(alignment: .trailing, spacing: 4) {
                                    InfoTag(state.label, color: state.ink)
                                    if item.report != nil { InfoTag("New report", color: .brand, dense: true) }
                                    if view.stale.contains(item.id) { InfoTag("Stale receipt", color: .amber, dense: true) }
                                    if item.acceptingReports { InfoTag("Ticket open", color: .iris, dense: true) }
                                }.frame(width: 122, alignment: .trailing)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                                    .frame(width: 12)
                            }.contentShape(Rectangle()).padding(.vertical, 3)
                        }.buttonStyle(.plain).help("Inspect \(item.title)")
                    }
                }
            }
            Divider()
            Text("Possible later assumes everyone who can start finishes. A missing outside report stays unknown.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.panel()
    }
}

/// Only draw a directed ring when every step really needs the next one.
/// More involved AND / OR groups use a list so no arrows are invented.
private struct WaitLoop: View {
    let view: WaitAnalysis
    let ids: [UUID]
    let choose: (UUID) -> Void

    private var ring: [WaitItem]? {
        guard let first = ids.first, (2...4).contains(ids.count) else { return nil }
        var next = first
        var steps = [WaitItem]()
        for _ in ids.indices {
            guard let row = view.board.item(next), row.requirement.alternatives.count == 1,
                  let group = row.requirement.alternatives.first, group.count == 1, let other = group.first,
                  ids.contains(other), !steps.contains(where: { $0.id == next }) else { return nil }
            steps.append(row)
            next = other
        }
        return next == first ? steps : nil
    }

    var body: some View {
        if let ring {
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    ForEach(ring) { item in
                        if item.id != ring.first?.id {
                            Image(systemName: "arrow.right").font(.callout).foregroundStyle(.coral)
                        }
                        Button { choose(item.id) } label: {
                            VStack(spacing: 4) {
                                Text(verbatim: item.title).fontWeight(.semibold).lineLimit(2)
                                if !item.owner.isEmpty { Text(verbatim: item.owner).font(.caption).foregroundStyle(.mutedInk).lineLimit(1) }
                            }.padding(.horizontal, 4).frame(maxWidth: .infinity, minHeight: 64)
                                .background(Color.coral.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        }.buttonStyle(.plain).help("\(item.title) needs the next delivery")
                    }
                }
                GeometryReader { area in
                    let inset = (area.size.width + 20) / CGFloat(ring.count * 2) - 10
                    let end = area.size.width - inset
                    Path { p in
                        p.move(to: CGPoint(x: end, y: 0))
                        p.addLine(to: CGPoint(x: end, y: 6))
                        p.addQuadCurve(to: CGPoint(x: end - 9, y: 15), control: CGPoint(x: end, y: 15))
                        p.addLine(to: CGPoint(x: inset + 9, y: 15))
                        p.addQuadCurve(to: CGPoint(x: inset, y: 6), control: CGPoint(x: inset, y: 15))
                        p.addLine(to: CGPoint(x: inset, y: 1))
                        p.move(to: CGPoint(x: inset - 4, y: 5))
                        p.addLine(to: CGPoint(x: inset, y: 1))
                        p.addLine(to: CGPoint(x: inset + 4, y: 5))
                    }.stroke(Color.coral, style: .init(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                }.frame(height: 18).accessibilityHidden(true)
                Text("Each arrow points to a required input").font(.caption).foregroundStyle(.mutedInk)
            }
        } else {
            TagFlow {
                ForEach(ids, id: \.self) { id in
                    if let item = view.board.item(id) {
                        Button(item.title) { choose(id) }.controlSize(.small)
                    }
                }
            }
        }
    }
}
