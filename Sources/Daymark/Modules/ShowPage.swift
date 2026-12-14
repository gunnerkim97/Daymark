import SwiftUI
import DaymarkCore

private enum ShowSheet: Identifiable {
    case editor(ShowOrder?, cue: UUID? = nil, paste: Bool = false, copy: Bool = false)
    case start(ShowOrder)
    case trial(ShowSchedule, UUID?)
    case recovery(ShowRecovery)
    var id: String {
        switch self {
        case .editor: return "editor"
        case .start: return "start"
        case .trial: return "trial"
        case .recovery: return "recovery"
        }
    }
}

struct ShowPage: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.narrowPage) private var narrow
    @State private var sheet: ShowSheet?
    @State private var picked: UUID?
    @State private var deleting: ShowOrder?
    @State private var stopping: ShowLive?

    private var order: ShowOrder? {
        if let id = model.selection { return model.item(ShowOrder.self, id: id) }
        return model.featuredShow
    }
    private var historyID: UUID? {
        if case let .showHistory(id) = model.location.section { return id }
        return nil
    }

    var body: some View {
        Group {
            if let order {
                let live = model.liveShow.flatMap { $0.orderID == order.id ? $0 : nil }
                VStack(alignment: .leading, spacing: 12) {
                    toolbar(order, live: live)
                    if let historyID {
                        ShowHistory(order: order, id: historyID).id(historyID)
                    } else {
                        ScrollViewReader { scroll in
                            PageScroll {
                                if let live {
                                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                                        operatorBody(live, scroll: scroll)
                                    }
                                } else { planBody(order, scroll: scroll) }
                            }
                            .onChange(of: model.location, initial: true) {
                                if case let .showCue(id) = model.location.section {
                                    picked = id
                                    center(id, scroll)
                                } else {
                                    picked = nil
                                    scroll.scrollTo("showTop", anchor: .top)
                                }
                            }
                            .onChange(of: live?.current.id) {
                                picked = nil
                                scroll.scrollTo("showTop", anchor: .top)
                            }
                        }
                    }
                }
            } else if model.selection != nil {
                VStack(spacing: 12) {
                    EmptyPanel("Running order unavailable", symbol: "questionmark.folder",
                               message: "It may have been deleted in another window.").fixedSize(horizontal: false, vertical: true)
                    Button("View running orders") { model.go(.show) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                empty
            }
        }
        .onChange(of: model.location, initial: true) {
            if model.location.section == .newShow {
                model.location.section = .main
                sheet = .editor(nil)
            } else if model.page == .show, model.selection == nil, let order {
                // Keep the page on this running order when a minute tick
                // changes which upcoming event is featured on the dashboard.
                model.location.id = order.id
            }
        }
        .sheet(item: $sheet) { value in
            switch value {
            case let .editor(original, cue, paste, copy):
                ShowEditor(original: original, selected: cue, paste: paste, copy: copy)
            case let .trial(schedule, cue):
                ShowDelayTrial(schedule: schedule, cue: cue)
            case let .start(order):
                ShowStart(order: order)
            case let .recovery(preview):
                ShowCutReview(preview: preview)
            }
        }
        .confirmationDialog("Delete this running order?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { item in
            Button("Delete order and history", role: .destructive) {
                do {
                    try model.editShow("Running order removed") { try $0.remove(item) }
                    model.go(.show)
                } catch { model.reload(); model.report(error) }
            }
        } message: { item in
            Text("Remove “\(item.plan.title)” and its \(item.history.count) recorded runs from this workspace.")
        }
        .confirmationDialog("End this run early?", isPresented: Binding(
            get: { stopping != nil }, set: { if !$0 { stopping = nil } }
        ), presenting: stopping) { live in
            Button("End and save run", role: .destructive) {
                do { try model.advanceShow(live, stop: true) }
                catch { model.reload(); model.report(error) }
            }
        } message: { _ in
            Text("The current cue ends now. Later cues stay unmeasured. Your plan stays intact.")
        }
    }

    private var empty: some View {
        VStack(spacing: 18) {
            EmptyPanel("Plan a talk, class or live event", symbol: ModuleID.show.symbol,
                       message: "Give each cue a duration. Protect a start time and review exactly what can be cut if you run late.")
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Paste a list…", systemImage: "doc.on.clipboard") { sheet = .editor(nil, paste: true) }
                Button("New running order…", systemImage: "plus") { sheet = .editor(nil) }
                    .buttonStyle(.borderedProminent)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private func toolbar(_ order: ShowOrder, live: ShowLive?) -> some View {
        ModuleToolbar {
            orderMenu(order)
            Spacer(minLength: 0)
            if historyID != nil {
                Button(live == nil ? "Plan" : "Return to live", systemImage: "arrow.left") {
                    model.go(.show, id: order.id)
                }
            } else if let live {
                Button("Float timer", systemImage: "macwindow.on.rectangle") {
                    model.presentShowPanel?()
                }.keyboardShortcut("o", modifiers: [.command, .shift])
                    .help("Keep this cue above other windows (⇧⌘O)")
                Menu("Run") {
                    historyMenu(order)
                    Button("End early…", role: .destructive) { stopping = live }
                }.fixedSize()
            } else {
                if let latest = order.history.first {
                    if !narrow {
                        Button("History", systemImage: "clock.arrow.circlepath") {
                            model.go(.show, id: order.id, section: .showHistory(latest.id))
                        }
                    }
                }
                Menu("Order") {
                    if !order.needsReview {
                        Button("Edit cues…") { sheet = .editor(order) }
                            .keyboardShortcut("e", modifiers: .command)
                    }
                    Button("Duplicate…") { sheet = .editor(order, copy: true) }
                    if narrow { historyMenu(order) }
                    Divider()
                    Button("Delete order…", role: .destructive) { deleting = order }
                }.fixedSize()
                if order.needsReview {
                    Button("Review draft…") { sheet = .editor(order) }.buttonStyle(.borderedProminent)
                } else if let other = model.liveShow {
                    Button("Return to live", systemImage: "play.fill") { model.go(.show, id: other.orderID) }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Start…", systemImage: "play.fill") { sheet = .start(order) }
                        .buttonStyle(.borderedProminent)
                }
            }
            IconButton("New running order", "plus") { sheet = .editor(nil) }
        }
    }

    private func orderMenu(_ order: ShowOrder) -> some View {
        Menu {
            ForEach(model.items(ShowOrder.self)) { item in
                Button {
                    model.go(.show, id: item.id)
                } label: {
                    let label = String(item.plan.title.prefix(70)) + "   " + ShowText.date(item.plan.day) + " " + ShowText.minute(item.plan.minute)
                    if model.liveShow?.orderID == item.id { Label(label, systemImage: "play.fill") }
                    else if item.needsReview { Label(label, systemImage: "doc.text.magnifyingglass") }
                    else if item.id == order.id { Label(label, systemImage: "checkmark") }
                    else { Text(label) }
                }
            }
            Divider()
            Button("New running order…") { sheet = .editor(nil) }
            Button("Paste a list…") { sheet = .editor(nil, paste: true) }
        } label: {
            HStack(spacing: 6) {
                Text(order.plan.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.mutedInk)
            }
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .frame(maxWidth: narrow ? 212 : 410, alignment: .leading)
        .help("Switch running orders\n" + order.plan.title)
    }

    @ViewBuilder private func historyMenu(_ order: ShowOrder) -> some View {
        if let latest = order.history.first {
            Button("Run history") { model.go(.show, id: order.id, section: .showHistory(latest.id)) }
        }
    }

    private func center(_ id: UUID, _ scroll: ScrollViewProxy) {
        Task { @MainActor in
            await Task.yield()
            guard picked == id else { return }
            scroll.scrollTo(id, anchor: .center)
        }
    }

    private func select(_ scroll: ScrollViewProxy) -> (UUID) -> Void {
        { id in
            picked = picked == id ? nil : id
            if picked != nil { center(id, scroll) }
        }
    }

    private func operatorBody(_ live: ShowLive, scroll: ScrollViewProxy) -> some View {
        let timeline = ShowTimeline(live: live, at: model.showNow)
        return VStack(alignment: .leading, spacing: 14) {
            ShowOperator(live: live, timeline: timeline, choose: select(scroll),
                         recover: { sheet = .recovery($0) }).id("showTop")
            ShowRunningOrder(timeline: timeline, start: live.run.schedule.start, selected: picked,
                             choose: select(scroll), edit: nil)
        }.padding(.bottom, 8)
    }

    @ViewBuilder private func planBody(_ order: ShowOrder, scroll: ScrollViewProxy) -> some View {
        if let schedule = try? order.plan.schedule() {
            let timeline = ShowTimeline(plan: schedule)
            VStack(alignment: .leading, spacing: 14) {
                ShowOverview(order: order, schedule: schedule, timeline: timeline, choose: select(scroll)) {
                    sheet = .trial(schedule, picked)
                }.id("showTop")
                ShowRunningOrder(timeline: timeline, start: schedule.start, selected: picked,
                                 choose: select(scroll), edit: { sheet = .editor(order, cue: $0) })
            }.padding(.bottom, 8)
        } else {
            VStack(spacing: 12) {
                EmptyPanel("Check the schedule", symbol: "clock.badge.exclamationmark",
                           message: "A local time may be unavailable in this time zone. Review the order to continue.")
                Button("Edit running order…") { sheet = .editor(order) }
            }.padding(20).panel()
        }
    }
}
