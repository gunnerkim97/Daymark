import SwiftUI
import DaymarkCore

struct WaitWidget: View {
    @EnvironmentObject private var model: Workspace
    var glance = false
    var reports = false

    var body: some View {
        if let board = model.waitBoard(reports: reports), let view = try? board.analysis() {
            if glance {
                if reports {
                    let chosen = WaitReportScope.allCases.first { !$0.items(view).isEmpty } ?? .incoming
                    let count = chosen.items(view).count
                    let subject = chosen == .incoming ? "new report" : chosen == .stale ? "stale receipt" : "open ticket"
                    GlanceRecord("\(count) \(subject)\(count == 1 ? "" : "s")", detail: board.title,
                                 symbol: "tray", color: .tide) {
                        model.go(.waits, id: board.id, section: .waitFilter(chosen))
                    }
                } else {
                    let loop = view.loops.first?.first
                    let item = loop.flatMap(board.item) ?? view.rows(.ready).first
                    GlanceRecord(item?.title ?? board.title, detail: loop != nil ? "In a loop" : item != nil ? "Ready now" : "Open deliveries",
                                 symbol: loop == nil ? "arrow.right.circle" : "arrow.triangle.2.circlepath",
                                 color: loop == nil ? .tide : .coral) {
                        model.go(.waits, id: board.id, section: item.map { .waitDelivery($0.id) } ?? .main)
                    }
                }
            } else {
                WaitWidgetBody(view: view, reports: reports)
            }
        } else {
            GlanceRecord("New board", detail: "Map a team handoff", symbol: "plus", color: .tide) {
                model.go(.waits, section: .waitNew)
            }
        }
    }
}

struct WaitWidgetBody: View {
    @EnvironmentObject private var model: Workspace
    let view: WaitAnalysis
    var reports: Bool
    private var board: WaitBoard { view.board }
    private var section: PageSection { reports ? .waitReports : .main }
    private var featured: [WaitItem] {
        if reports {
            return board.items.filter { $0.report != nil } +
                board.items.filter { $0.report == nil && (view.stale.contains($0.id) || $0.acceptingReports) }
        }
        return [WaitState.loop, .ready, .unknown, .outside, .behind, .later, .received].flatMap(view.rows)
    }

    var body: some View {
        GeometryReader { area in
            VStack(alignment: .leading, spacing: 8) {
                Button { open(section) } label: {
                    HStack {
                        Text(verbatim: board.title).fontWeight(.semibold).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                    }.frame(height: 23).contentShape(Rectangle())
                }.buttonStyle(.plain).help(board.title)
                Divider()
                HStack(alignment: .top, spacing: 22) {
                    VStack(spacing: 6) {
                        if reports {
                            report(.incoming, .brand)
                            report(.stale, .amber)
                            report(.outstanding, .iris)
                        } else {
                            forState(.loop)
                            forState(.ready)
                            forState(.later)
                        }
                    }
                    if area.size.width >= 410 {
                        VStack(spacing: 6) {
                            if reports {
                                rows(max(3, min(9, Int((area.size.height - 38) / 27))))
                                Spacer(minLength: 0)
                            } else {
                                forState(.outside)
                                forState(.unknown)
                                forState(.received)
                            }
                        }
                    }
                }
                if area.size.height > 139 && (!reports || area.size.width < 410) {
                    Divider()
                    rows(max(1, min(5, Int((area.size.height - 133) / 26))))
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func open(_ section: PageSection) { model.go(.waits, id: board.id, section: section) }
    private func report(_ scope: WaitReportScope, _ color: Color) -> some View {
        number(scope.rawValue, scope.items(view).count, color, .waitFilter(scope))
    }
    private func forState(_ state: WaitState) -> some View {
        number(state.label, view.rows(state).count, state.ink, .waitState(state))
    }

    private func number(_ label: String, _ count: Int, _ ink: Color, _ target: PageSection) -> some View {
        Button { open(target) } label: {
            HStack(spacing: 6) {
                Text(label).lineLimit(1).foregroundStyle(.mutedInk)
                Spacer(minLength: 3)
                Text("\(count)").monospacedDigit().fontWeight(.semibold).foregroundStyle(ink)
                    .frame(minWidth: 26, alignment: .trailing)
            }.frame(height: 21).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Open \(label)")
    }

    @ViewBuilder private func rows(_ count: Int) -> some View {
        if featured.isEmpty {
            Button(reports ? "Review tickets" : "Open board") { open(section) }
                .buttonStyle(.link).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ForEach(Array(featured.prefix(count))) { row in
                let state = view.states[row.id] ?? .unknown
                Button { open(.waitDelivery(row.id)) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: reports ? "tray" : state.symbol).frame(width: 14).foregroundStyle(state.ink)
                        Text(verbatim: row.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                    }.frame(height: 21).contentShape(Rectangle())
                }.buttonStyle(.plain).help(row.title)
            }
        }
    }
}
