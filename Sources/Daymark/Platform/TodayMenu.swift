import AppKit
import SwiftUI
import DaymarkCore

enum TodayAction {
    case show(ModuleID), edit(WorkItem), capture, search, day, inbox, preferences, miniFocus
    case run(UUID), status(UUID?)
}

/// The item lives only while the user has opted in or a timer is running.
/// Avoid retaining a SwiftUI view tree while the popover is closed.
@MainActor
final class TodayMenu: NSObject, NSPopoverDelegate {
    private var item: NSStatusItem?
    private var popover: NSPopover?
    private weak var model: Workspace?
    var perform: ((TodayAction) -> Void)?
    private var lastImage: String?

    func update(_ model: Workspace) {
        self.model = model
        let focus = model.currentSession
        let agents = model.prefs.showAgentMenuBar == true && model.enabled(.agents) ? model.menuAgents : .empty
        let showAgents = agents.active > 0 && focus == nil
        guard model.prefs.showMenuBar == true || focus != nil || showAgents || popover?.isShown == true else {
            if let item {
                NSStatusBar.system.removeStatusItem(item)
                self.item = nil
                lastImage = nil
            }
            return
        }
        if item == nil {
            item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item?.button?.target = self
            item?.button?.action = #selector(toggle)
            item?.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            item?.button?.toolTip = "Daymark Today"
        }
        guard let button = item?.button else { return }
        let icon = focus.map { $0.paused ? "pause.circle" : ($0.isBreak ? "cup.and.saucer" : "timer") }
            ?? (showAgents ? agents.menuSymbol : "checkmark.square")
        let hint = showAgents ? "Daymark, " + agents.hint : "Daymark Today"
        if button.toolTip != hint { button.toolTip = hint }
        if lastImage != icon {
            let image = NSImage(systemSymbolName: icon, accessibilityDescription: "Daymark Today")
            image?.isTemplate = true
            button.image = image
            button.imagePosition = focus == nil && !showAgents ? .imageOnly : .imageLeading
            lastImage = icon
        }
        let title = focus.map { session -> String in
            let seconds = session.remaining()
            return String(format: " %02d:%02d", seconds / 60, seconds % 60)
        } ?? (showAgents ? " \(agents.menuCount)" : "")
        if button.title != title { button.title = title }
    }

    @objc private func toggle() {
        guard let model, let button = item?.button else { return }
        if let popover, popover.isShown { popover.performClose(nil); return }
        model.tick()
        let showWorkers = model.prefs.showAgentMenuBar == true && model.enabled(.agents) &&
            model.currentSession == nil && model.menuAgents.active > 0
        let view = TodayPopover(agentsFirst: showWorkers) { [weak self] action in
            self?.popover?.performClose(nil)
            self?.perform?(action)
        }.environmentObject(model)
        let content = NSHostingController(rootView: view)
        content.sizingOptions = [.preferredContentSize]
        let popover = NSPopover()
        popover.delegate = self
        popover.behavior = .transient
        popover.contentViewController = content
        popover.contentSize = content.view.fittingSize
        self.popover = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover, closed === popover else { return }
        popover = nil
    }
}

struct TodayPopover: View {
    @EnvironmentObject var model: Workspace
    let perform: (TodayAction) -> Void
    @State private var agents: Bool
    init(agentsFirst: Bool = false, perform: @escaping (TodayAction) -> Void) {
        self.perform = perform
        _agents = State(initialValue: agentsFirst)
    }
    private var workers: Bool { model.enabled(.agents) && agents }
    private var showWork: Bool { model.enabled(.tasks) }
    private var showTimer: Bool { model.enabled(.focus) || model.currentSession != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                DaymarkSymbol(size: 25)
                VStack(alignment: .leading, spacing: 2) {
                    Text(workers ? "Agents" : "Today").font(.system(size: 17, weight: .semibold))
                    Text(model.now, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                        .font(.system(size: 12)).foregroundStyle(.mutedInk)
                }
                Spacer()
                IconButton("Search Daymark", "magnifyingglass") { perform(.search) }
                IconButton("Settings", "gearshape") { perform(.preferences) }
                if showWork {
                    Button("Add task", systemImage: "plus") { perform(.capture) }
                        .buttonStyle(.borderedProminent).keyboardShortcut("n")
                }
            }
            if model.enabled(.agents) {
                Picker("Menu view", selection: $agents) {
                    Text("Today").tag(false)
                    Text("Agents").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 316)
            }
            if workers {
                AgentMenu(report: model.menuAgents, perform: perform)
            } else if showTimer, let session = model.currentSession {
                timer(session)
            }
            if showWork && !workers {
                tasks(TodayAgenda(tasks: model.tasks, now: model.now))
                if let notice = model.notice, notice.undo != nil {
                    HStack {
                        Text(notice.message).lineLimit(2)
                        Spacer()
                        Button("Undo") { model.undoNotice() }.keyboardShortcut("z")
                    }.font(.system(size: 12)).foregroundStyle(.good)
                }
            }
            if let problem = model.errorText {
                Text(problem).foregroundStyle(.coral).font(.system(size: 12)).lineLimit(3)
            }
            HStack {
                Button("Open Daymark", systemImage: "arrow.up.forward.app") { perform(.show(.dashboard)) }
                    .buttonStyle(.plain).foregroundStyle(.brand)
                Spacer()
                if showTimer && model.currentSession == nil {
                    Button("Focus", systemImage: "timer") { model.startFocus(task: nil, minutes: model.prefs.focusMinutes) }
                        .help("Start an open focus session for \(model.prefs.focusMinutes) minutes")
                }
                if model.enabled(.planner) {
                    IconButton("Today in Planner", "calendar") { perform(.show(.planner)) }
                }
            }
        }
        .font(.system(size: 13)).foregroundStyle(.ink).tint(.brand)
        .padding(17).frame(width: 350).background(.canvas)
    }

    private func tasks(_ report: TodayAgenda) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if report.planned > 0 {
                Button { perform(.day) } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("\(report.completed) of \(report.planned) planned tasks").fontWeight(.medium)
                            Spacer()
                            Text(report.remainingMinutes == 0 ? "Done" : Display.minutes(report.remainingMinutes) + " left")
                                .foregroundStyle(.mutedInk).monospacedDigit()
                        }
                        ProgressView(value: Double(report.completed), total: Double(report.planned)).tint(.good)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help("See tasks planned for today")
            }
            if report.agenda.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle").foregroundStyle(.good).font(.title2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(report.planned > 0 ? "All caught up" : "Your day is open").fontWeight(.medium)
                        if report.unscheduled > 0 {
                            Button("Review inbox (\(report.unscheduled))") { perform(.inbox) }
                                .buttonStyle(.plain).foregroundStyle(.brand)
                        } else {
                            Text("No open tasks for today.").foregroundStyle(.mutedInk)
                        }
                    }
                }
            } else {
                let entries = Array(report.agenda.prefix(model.currentSession == nil ? 4 : 3))
                ForEach(entries) { entry in
                    if report.planned > 0 || entry.id != entries.first?.id { Divider() }
                    agendaRow(entry)
                }
                if report.agenda.count > entries.count {
                    Button("See all tasks", systemImage: "chevron.right") { perform(.show(.tasks)) }
                        .buttonStyle(.plain).foregroundStyle(.brand)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 14)
    }

    private func agendaRow(_ entry: TodayAgenda.Entry) -> some View {
        let task = entry.task
        return HStack(spacing: 8) {
            Button { model.toggle(task) } label: {
                Image(systemName: "circle").foregroundStyle(.mutedInk).font(.system(size: 17))
                    .frame(width: 21, height: 30).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Complete \(task.title)").help("Complete task")
            Button { perform(.edit(task)) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: task.title).fontWeight(.medium).lineLimit(2).multilineTextAlignment(.leading)
                    HStack(spacing: 7) {
                        timing(entry)
                        if entry.overlaps { Image(systemName: "exclamationmark.triangle").foregroundStyle(.amber).help("Overlapping time blocks") }
                        Text(Display.minutes(task.duration)).foregroundStyle(.mutedInk).monospacedDigit()
                    }.font(.system(size: 12))
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help(task.title)
            if showTimer && model.currentSession == nil {
                let minutes = min(task.duration, model.prefs.focusMinutes)
                IconButton("Focus for \(minutes) min on \(task.title)", "play.circle") {
                    model.startFocus(task: task, minutes: minutes)
                }
            }
        }
    }

    @ViewBuilder private func timing(_ entry: TodayAgenda.Entry) -> some View {
        switch entry.timing {
        case .now: InfoTag("Now", symbol: "clock", color: .good, dense: true)
        case .next: InfoTag(Display.time(entry.start ?? 0), symbol: "clock", dense: true)
        case .due: InfoTag("Due today", symbol: "flag", color: .coral, dense: true)
        case .earlier: InfoTag("Earlier  \(Display.time(entry.start ?? 0))", symbol: "clock", color: .amber, dense: true)
        case .flexible: InfoTag("Any time", color: .tide, dense: true)
        }
    }

    private func timer(_ session: FocusSession) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { perform(.show(.focus)) } label: {
                Text(verbatim: session.title).lineLimit(1).fontWeight(.medium)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!model.enabled(.focus))
            HStack(spacing: 8) {
                TimelineView(.periodic(from: .now, by: session.paused ? 60 : 1)) { context in
                    let seconds = session.remaining(at: context.date)
                    Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                        .font(.system(size: 24, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.iris)
                }
                Spacer()
                if model.enabled(.focus) {
                    IconButton("Open Mini Focus", "pip.enter") { perform(.miniFocus) }
                }
                Button(session.paused ? "Resume" : "Pause") {
                    model.changeFocus(session) { if $0.paused { $0.resume() } else { $0.pause() } }
                }.buttonStyle(.borderedProminent)
                Button("Finish") { model.changeFocus(session) { $0.finish() } }
            }
        }.panel(padding: 13)
    }
}
