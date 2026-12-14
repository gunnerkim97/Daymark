import DaymarkCore
import SwiftUI

extension ShapeStyle where Self == Color {
    static var planBInk: Color { Color.adaptive(0x106C6A, 0x6CDDD0) }
}

struct PlanBPrimary: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold)).lineLimit(1)
            .foregroundStyle(Color.white).padding(.horizontal, 13).frame(height: 31)
            .background(Color.adaptive(0x126D69, 0x116A63).opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.50),
                        in: RoundedRectangle(cornerRadius: 9))
    }
}

struct PlanBShelf {
    let plans: [PlanB]
    let next: PlanB?

    init(_ source: [PlanB], now: Date) {
        let planner = Planner()
        let today = planner.calendar.startOfDay(for: now)
        let minute = planner.minute(of: now)
        func pending(_ plan: PlanB) -> Bool {
            plan.confirmed == nil && (plan.day > today || (plan.day == today && minute < plan.end))
        }
        plans = source.sorted { left, right in
            if pending(left) != pending(right) { return pending(left) }
            if left.day != right.day { return pending(left) ? left.day < right.day : left.day > right.day }
            if left.decision != right.decision { return left.decision < right.decision }
            return left.id.uuidString < right.id.uuidString
        }
        next = plans.first(where: pending)
    }
}

struct PlanBProjection<Content: View>: View {
    @EnvironmentObject private var model: Workspace
    let plan: PlanB
    @ViewBuilder let content: (Result<PlanBReport, DaymarkError>) -> Content

    private struct Key: Equatable {
        let revision: UUID
        let records: Int
        let minute: Int
        let calendar: Calendar
        let overlay: Date?
        let busy: Int
        let chosen: Set<String>
    }

    var body: some View {
        if !model.canSuggestTasks {
            content(.failure(.init("Enable Tasks and Planner in Settings to compare schedules.")))
        } else if !model.calendarConnection.ready(for: plan.day) && plan.confirmed == nil {
            content(.failure(.init("Calendar availability is pending. " + model.calendarConnection.status)))
        } else {
            let clock = model.now, saved = plan, url = model.db.url
            let blocks = model.calendarConnection.blocks
            let key = Key(revision: plan.revision, records: model.revision, minute: Int(clock.timeIntervalSince1970 / 60),
                          calendar: .current, overlay: model.calendarConnection.lastRead,
                          busy: blocks.count, chosen: model.calendarConnection.chosen)
            WidgetProjection(key: key, compute: { () -> Result<PlanBReport, DaymarkError> in
                do {
                    let service = try PlanBService(database: Database(url: url))
                    return .success(try service.compare(saved, calendarBlocks: blocks,
                                                        planner: Planner(calendar: key.calendar), now: clock))
                } catch { return .failure(.init(error.localizedDescription)) }
            }) { value in content(value) }
        }
    }
}

enum PlanBPanel: Identifiable {
    case editor(PlanB?, draft: PlanB, task: UUID? = nil)
    case review(PlanB, PlanBReview.Action)
    case release(PlanB)
    case remove(PlanB)

    var id: String {
        switch self {
        case .editor: "editor"
        case .review: "review"
        case .release: "release"
        case .remove: "remove"
        }
    }
}

struct PlanBPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var panel: PlanBPanel?

    private var shelf: PlanBShelf { .init(model.items(PlanB.self), now: model.now) }

    var body: some View {
        Group {
            if let id = model.selection {
                if let plan = model.item(PlanB.self, id: id) {
                    PlanBDetail(plan: plan) { panel = $0 }.id(plan.id)
                } else {
                    VStack(spacing: 14) {
                        EmptyPanel("Comparison unavailable", symbol: "calendar.badge.exclamationmark",
                                   message: "It may have been removed in another window.").frame(maxHeight: 135)
                        Button("All comparisons") { model.go(.planB, section: .planBList) }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if shelf.plans.isEmpty {
                welcome
            } else {
                PlanBList(plans: shelf.plans, create: { create() }, example: { create(example: true) })
            }
        }
        .onChange(of: model.pageVisit, initial: true) { _, visit in
            let route = visit.location
            guard route.page == .planB, route.id == nil else { return }
            if route.section == .planBNew {
                model.location.section = .planBList
                if model.canSuggestTasks { create() }
            } else if route.section == .main, let plan = shelf.next {
                model.location.id = plan.id
            }
        }
        .onChange(of: model.prefs.disabled) { panel = nil }
        .sheet(item: $panel) { target in
            switch target {
            case let .editor(original, draft, job): PlanBEditor(original: original, draft: draft, selected: job)
            case let .review(plan, action): PlanBReviewSheet(plan: plan, action: action)
            case .release(let plan): PlanBRemoveSheet(plan: plan, release: true)
            case .remove(let plan): PlanBRemoveSheet(plan: plan, release: false)
            }
        }
    }

    private func create(example: Bool = false) {
        let planner = Planner()
        let day = (1...14).map { planner.addingDays($0, to: model.now) }
            .first { model.weeklyHours?.hours(on: $0).working != false } ?? planner.addingDays(1, to: model.now)
        var draft = example ? PlanB.morning(day: day) : PlanB(day: day)
        if !example { draft.jobs = [.init("", finishBy: draft.end)] }
        panel = .editor(nil, draft: draft)
    }

    private var welcome: some View {
        VStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    InfoTag("Example", symbol: "clock", color: .planBInk)
                    Spacer()
                    Text("Decide at 09:45").fontWeight(.medium).monospacedDigit().foregroundStyle(.mutedInk)
                }
                HStack(spacing: 5) {
                    ForEach([540,570,600,630], id: \.self) { time in
                        Text(Display.time(time)).font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                            .frame(maxWidth: .infinity)
                    }
                }
                ForEach([600,630], id: \.self) { event in
                    HStack(spacing: 5) {
                        sample("Artwork", .planBInk)
                        sample("Busy", .mutedInk)
                        sample(event == 600 ? "Call" : "Captions", event == 600 ? .iris : .brand)
                        sample(event == 630 ? "Call" : "Captions", event == 630 ? .iris : .brand)
                    }.accessibilityElement(children: .combine)
                }
            }.panel().frame(maxWidth: 410)
            VStack(spacing: 8) {
                Text("What can you start either way?").font(.system(size: 19, weight: .semibold))
                Text("Compare two or three possible event times. Find a first step that leaves room to finish everything.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 375)
            }.multilineTextAlignment(.center)
            if model.canSuggestTasks {
                HStack(spacing: 10) {
                    Button("Try the call example") { create(example: true) }
                    Button("New comparison", systemImage: "plus") { create() }
                        .buttonStyle(PlanBPrimary()).keyboardShortcut(.defaultAction)
                }
                Label("Drafts stay private until you reserve tasks.", systemImage: "lock")
                    .font(.callout).foregroundStyle(.mutedInk)
            } else {
                Button("Enable Tasks and Planner in Settings") { model.go(.settings, section: .modules) }
            }
        }.padding(.vertical, 12).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sample(_ label: String, _ color: Color) -> some View {
        Text(label).font(.callout.weight(.medium)).lineLimit(1).foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
    }
}

private struct PlanBList: View {
    @EnvironmentObject private var model: Workspace
    let plans: [PlanB]
    let create: () -> Void
    let example: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            ModuleToolbar {
                Text("Saved comparisons").font(.headline)
                Spacer(minLength: 0)
                if model.canSuggestTasks {
                    Button("Try example", action: example)
                    Button("New comparison", systemImage: "plus", action: create)
                        .buttonStyle(PlanBPrimary()).keyboardShortcut(.defaultAction)
                }
            }
            PageScroll {
                LazyVStack(alignment: .leading, spacing: 0) {
                    row("Event", date: "Day", time: "Decide", count: "Tasks", state: nil).foregroundStyle(.mutedInk).padding(.bottom, 10)
                    ForEach(plans) { plan in
                        Divider()
                        Button { model.go(.planB, id: plan.id) } label: {
                            row(plan.title, date: plan.day.formatted(.dateTime.month(.abbreviated).day().year()),
                                time: Display.time(plan.decision), count: plan.jobs.count.formatted(),
                                state: plan.followUpDue(now: model.now) ? "Check in" : plan.confirmed != nil ? "Confirmed" : plan.booked ? "Reserved" : "Open")
                            .frame(minHeight: 61).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Review \(plan.title)")
                    }
                }.panel()
            }
        }
    }

    private func row(_ title: String, date: String, time: String, count: String, state: String?) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).fontWeight(state == nil ? .regular : .semibold).lineLimit(1)
                if let state { InfoTag(state, color: state == "Open" ? .mutedInk : .planBInk, dense: true) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(date).lineLimit(1).frame(width: 106, alignment: .trailing)
            Text(time).frame(width: 55, alignment: .trailing)
            Text(count).frame(width: 46, alignment: .trailing)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                .opacity(state == nil ? 0 : 1).frame(width: 12)
        }.monospacedDigit()
    }
}
