import SwiftUI
import DaymarkCore

private enum DaysPanel: Identifiable {
    case editor(TogetherPlan, TogetherPlan?, DaysTogetherEditor.Tab)
    case review(TogetherService.Review)
    case hours(Date, Range<Int>)
    case off(TogetherService.HoursReview)
    var id: String {
        switch self {
        case .editor: "editor"
        case .review: "review"
        case .hours: "hours"
        case .off: "off"
        }
    }
}

struct DaysTogetherPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var panel: DaysPanel?
    @State private var deletion: TogetherPlan?
    @State private var clearing: [TogetherPlan]?
    @State private var help = false

    private func create(first: Date? = nil) {
        let date = first ?? Planner().addingDays(1, to: model.now)
        let plan = TogetherPlan(first: date, followsHours: model.daysAvailable && model.weeklyHours != nil)
        panel = .editor(plan, nil, .dates)
    }

    var body: some View {
        let plans = model.daysPlans
        Group {
            if let id = model.selection {
                if let plan = plans.first(where: { $0.id == id }),
                   let board = TogetherBoard(plan: plan, schedule: model.daysSchedule([plan])) {
                    detail(board).id(plan.id)
                } else {
                    VStack(spacing: 12) {
                        EmptyPanel("Plan unavailable", symbol: "questionmark.folder",
                            message: "The plan has changed or was removed in another window.").frame(maxHeight: 134)
                        Button("View plans") { model.go(.days, section: .daysPlans) }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if plans.isEmpty { welcome }
            else { shelf(plans) }
        }
        .onChange(of: model.pageVisit, initial: true) { _, visit in
            let location = visit.location
            guard location.page == .days, location.id == nil else { return }
            if location.section == .daysNew {
                model.location.section = .daysPlans
                create(first: location.date)
            } else if location.section == .daysTrial {
                model.location.section = .daysPlans
                panel = .editor(.sixDays(after: model.now), nil, .marks)
            } else if location.section == .daysCompare {
                model.location.id = (plans.first { !$0.pins.isEmpty } ?? plans.first)?.id
            } else if location.section == .main, let first = plans.first {
                model.location.id = first.id
            }
        }
        .onChange(of: model.prefs.disabled) { panel = nil }
        .confirmationDialog("Remove this plan and its private schedules?", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }), presenting: deletion) { target in
                Button("Remove plan", role: .destructive) { remove(target) }
            } message: { _ in Text("Tasks, calendar events and Planner hours stay in place.") }
        .confirmationDialog("Remove all Days together plans?", isPresented: Binding(
            get: { clearing != nil }, set: { if !$0 { clearing = nil } }), presenting: clearing) { snapshot in
                Button("Remove all plans", role: .destructive) { clear(snapshot) }
            } message: { snapshot in
                Text("This removes all \(snapshot.count) plans, schedules, budgets, pins and sharing choices. Tasks, Planner hours and backup files stay unchanged.")
            }
        .sheet(item: $panel) { target in
            switch target {
            case let .editor(plan, original, tab): DaysTogetherEditor(plan, replacing: original, tab: tab)
            case .review(let review): DaysReviewSheet(review: review)
            case .off(let review): DaysOffSheet(review: review)
            case let .hours(day, fallback):
                WorkHoursSheet(original: model.workHours, date: day, fallback: fallback, exceptions: true)
            }
        }
    }

    private var welcome: some View {
        VStack(spacing: 16) {
            HStack(spacing: 7) {
                Image(systemName: "person.fill").foregroundStyle(.daysInk).font(.title2)
                ForEach(0..<4, id: \.self) { _ in
                    Image(systemName: "sun.max").font(.title3.weight(.medium)).foregroundStyle(.daysInk)
                        .frame(width: 35, height: 40)
                        .background(.daysInk.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
                }
                Image(systemName: "person.fill").foregroundStyle(.daysInk).font(.title2)
            }.accessibilityHidden(true)
            Text("When can everyone take a break?").font(.title2.weight(.semibold))
            Text("Mark working days and leave budgets for two to six people. Pin two options to compare the tasks, busy times and deadlines in the way.")
                .foregroundStyle(.mutedInk).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 384)
            HStack(spacing: 10) {
                Button("New plan", systemImage: "plus") { create() }.keyboardShortcut(.defaultAction)
                Button("Try six days") { panel = .editor(.sixDays(after: model.now), nil, .marks) }
                    .help("Try an editable Thursday to Tuesday exercise before saving")
            }
            Label("Private by default", systemImage: "lock").font(.caption).foregroundStyle(.mutedInk)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func shelf(_ plans: [TogetherPlan]) -> some View {
        VStack(spacing: 10) {
            ModuleToolbar {
                Text("Saved plans").font(.headline)
                Menu {
                    Button("Remove all plans…", role: .destructive) { clearing = plans }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("Manage plans").accessibilityLabel("Manage plans")
                Spacer()
                helpButton
                Button("New plan", systemImage: "plus") { create() }
            }
            PageScroll {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("Plan").frame(maxWidth: .infinity, alignment: .leading)
                        Text("People").frame(width: 54, alignment: .trailing)
                        Text("Days").frame(width: 48, alignment: .trailing)
                        Text("Pins").frame(width: 44, alignment: .trailing)
                        Color.clear.frame(width: 32, height: 1)
                    }.font(.caption).foregroundStyle(.mutedInk)
                    ForEach(plans) { plan in
                        Divider()
                        HStack {
                            Button { model.go(.days, id: plan.id) } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(verbatim: plan.title).fontWeight(.medium).lineLimit(1)
                                        Text(plan.first, format: .dateTime.year().month(.abbreviated).day())
                                            .font(.caption).foregroundStyle(.mutedInk)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                    Text("\(plan.people.count)").frame(width: 54, alignment: .trailing)
                                    Text("\(plan.length)").frame(width: 48, alignment: .trailing)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).help(plan.title)
                            Button { model.go(.days, id: plan.id, section: .daysCompare) } label: {
                                Text("\(plan.pins.count)").foregroundStyle(.daysInk)
                                    .frame(width: 44, height: 30, alignment: .trailing).contentShape(Rectangle())
                            }.buttonStyle(.plain).help("Compare pinned dates")
                            IconButton("Remove plan", "trash") { deletion = plan }.frame(width: 32)
                        }
                    }
                }.monospacedDigit().panel()
            }
        }
    }

    private func remove(_ plan: TogetherPlan) {
        guard model.write({ try TogetherService($0).remove(plan) }) else { return }
        model.go(.days, section: .daysPlans)
        model.toast("Plan removed") { [weak model] in
            model?.write { db in try TogetherService(db).save(plan, replacing: nil) }
        }
    }

    private func clear(_ snapshot: [TogetherPlan]) {
        do {
            let removal = try TogetherService(model.db).removeAll(snapshot)
            model.reload()
            model.toast("All plans removed") { [weak model] in
                model?.write { db in try TogetherService(db).undo(removal) }
            }
        } catch {
            model.reload()
            model.report(error)
        }
    }

    private var helpButton: some View {
        IconButton("Using Days together", "questionmark.circle") { help.toggle() }
            .popover(isPresented: $help) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Find time together").font(.headline)
                    Text("Mark work for a day that costs leave. Busy days stay protected. An unknown day needs an answer.")
                    Text("Click a cell to cycle or use F, W, B and U. Arrow keys move between cells. R restores the weekly pattern. Click a date or drag to choose a start.")
                    Text("Edits on this page save locally. A pin keeps the dates while work and leave costs update. Only a separate review can move tasks.")
                    Text("No invitations, leave requests or calendar edits. A full workspace backup includes these private plans.")
                        .foregroundStyle(.mutedInk)
                }.fixedSize(horizontal: false, vertical: true).frame(width: 295).padding(18)
            }
    }

    private func detail(_ board: TogetherBoard) -> some View {
        let plan = board.plan
        let target = model.location.date.flatMap { board.option($0) } ?? board.next
        let section = model.location.section
        return VStack(spacing: 8) {
            ModuleToolbar {
                IconButton("All plans", "list.bullet") { model.go(.days, section: .daysPlans) }
                Text(verbatim: plan.title).font(.headline).lineLimit(1).help(plan.title)
                    .frame(maxWidth: .infinity, alignment: .leading)
                helpButton
                Button("Edit", systemImage: "pencil") { panel = .editor(plan, plan, .dates) }
                IconButton("New plan", "plus") { create() }
            }
            if let span = target {
                HStack(spacing: 8) {
                    Picker("View", selection: Binding(get: { section == .daysCompare ? 2 : section == .daysImpact ? 1 : 0 }, set: {
                        model.location.section = $0 == 2 ? .daysCompare : $0 == 1 ? .daysImpact : .main
                    })) {
                        Text("Options").tag(0)
                        Text("Work").tag(1)
                        Text("Compare \(plan.pins.count)/2").tag(2)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer(minLength: 2)
                    scope(board, start: span.start)
                }.padding(.bottom, 3)
                PageScroll {
                    VStack(spacing: 12) {
                        switch section {
                        case .daysCompare:
                            DaysComparison(board: board, inspect: inspect)
                        case .daysImpact:
                            DaysImpact(board: board, span: span, review: { panel = .review($0) }, off: { panel = .off($0) }, hours: {
                                let context = board.schedule.context
                                panel = .hours($0, context.start..<context.end)
                            })
                        default:
                            DaysGrid(board: board, span: span, select: { model.location.date = $0 }) { draft in
                                model.location.date = span.start
                                model.changedDays(plan, to: draft, message: "Calendar updated")
                            }.panel(padding: 14)
                            DaysOptions(board: board, span: span, inspect: inspect)
                        }
                    }.padding(.bottom, 12)
                }.id(section == .daysCompare ? 2 : section == .daysImpact ? 1 : 0)
            }
        }
        .onChange(of: plan.calendarAnchors(start: target?.start ?? plan.first), initial: true) {
            model.loadDaysCalendar(for: plan, start: target?.start ?? plan.first)
        }
    }

    private func inspect(_ date: Date) {
        model.location.date = date
        model.location.section = .daysImpact
    }

    @ViewBuilder private func scope(_ board: TogetherBoard, start: Date) -> some View {
        if !board.schedule.checkWork {
            InfoTag("Leave only", symbol: "person.2", color: .amber, dense: true)
                .help("Enable Tasks and Planner for work checks.")
        } else if board.schedule.context.covered == nil {
            InfoTag("Daymark only", symbol: "calendar", color: .mutedInk, dense: true)
        } else if board.days.contains(where: { !$0.checked }) {
            Button("Check calendars") { model.loadDaysCalendar(for: board.plan, start: start) }
                .controlSize(.small).help(model.calendarConnection.status)
        } else {
            InfoTag("Calendars checked", symbol: "calendar", color: .daysInk, dense: true)
        }
    }
}
