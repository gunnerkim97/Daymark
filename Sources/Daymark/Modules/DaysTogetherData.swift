import DaymarkCore
import SwiftUI

extension ShapeStyle where Self == Color {
    static var daysInk: Color { Color.adaptive(0x006B73, 0x71D6DB) }
}

enum DaysText {
    static func dates(_ first: Date, _ last: Date) -> String {
        first == last ? date(first) : (first..<last).formatted(.interval.month(.abbreviated).day())
    }
    static func date(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day()) }
    static func time(_ day: Date?, _ minute: Int?) -> String {
        guard let day else { return "Unscheduled" }
        guard let minute else { return date(day) }
        return date(day) + "  " + Display.time(minute)
    }
}

extension TogetherOption {
    var dates: String { DaysText.dates(start, last) }
    var color: Color {
        switch state {
        case .clear: .good
        case .review: .daysInk
        case .unknown, .unchecked: .amber
        case .past: .mutedInk
        case .over, .fixed: .coral
        }
    }
}

extension TogetherMark {
    var label: String { rawValue.capitalized }
    var next: TogetherMark {
        switch self {
        case .unknown: .free
        case .free: .work
        case .work: .busy
        case .busy: .unknown
        }
    }
    var symbol: String {
        switch self {
        case .free: "sun.max"
        case .work: "briefcase"
        case .busy: "lock"
        case .unknown: "questionmark"
        }
    }
    var color: Color {
        switch self {
        case .free: .daysInk
        case .work: .iris
        case .busy: .coral
        case .unknown: .mutedInk
        }
    }
}

extension TogetherPlan {
    var daysWindow: [Date] {
        guard (1...31).contains(count) else { return [] }
        let reach = TogetherMoves.reach + 1
        let planner = Planner()
        return (-reach..<(count + reach)).map { planner.addingDays($0, to: first) }
    }

    /// CalendarIntegration caches two requested months with a seven-day
    /// margin. Choose inner anchors so a short February between January
    /// and March can never leave the middle of the search unchecked.
    func calendarAnchors(start: Date) -> [Date] {
        let planner = Planner()
        let reach = TogetherMoves.reach + 1
        let left = min(first, planner.addingDays(-reach, to: start))
        let right = max(planner.addingDays(count - 1, to: first), planner.addingDays(length - 1 + reach, to: start))
        return [planner.addingDays(7, to: left), planner.addingDays(-6, to: right)]
    }

    var pinDates: [Date] { pins.map(\.start) }
}

extension Workspace {
    var daysPlans: [TogetherPlan] { items(TogetherPlan.self) }
    var daysAvailable: Bool { enabled(.days) && canSuggestTasks }

    func daysContext(_ plans: [TogetherPlan]) -> TogetherContext {
        guard daysAvailable else { return .init() }
        let defaults = UserDefaults.standard
        func setting(_ key: String, _ fallback: Int) -> Int {
            isPreview ? fallback : defaults.object(forKey: key) as? Int ?? fallback
        }
        let hours = PlannerPreference.hours(start: setting(PlannerPreference.start, 540), end: setting(PlannerPreference.end, 1020))
        let gap = max(0, min(1440, setting(PlannerPreference.gap, 0)))
        let calendar = calendarConnection
        guard calendar.enabled, !calendar.chosen.isEmpty else {
            return .init(start: hours.lowerBound, end: hours.upperBound, gap: gap)
        }
        let range = Set(plans.flatMap(\.daysWindow))
        let coverage = range.filter { calendar.ready(for: $0) }
        let blocks = calendar.blocks.filter { $0.day.map(range.contains) == true }
        return .init(covered: coverage, busy: blocks, start: hours.lowerBound, end: hours.upperBound, gap: gap)
    }

    func daysSchedule(_ plans: [TogetherPlan]) -> TogetherSchedule {
        guard daysAvailable else { return .init(now: now, checkWork: false) }
        return .init(now: now, tasks: tasks, projects: items(Project.self), sessions: items(FocusSession.self),
                     dispatch: items(DispatchPlan.self), hours: weeklyHours, context: daysContext(plans))
    }

    func changedDays(_ plan: TogetherPlan, to draft: TogetherPlan, message: String) {
        do {
            let saved = try TogetherService(db).save(draft, replacing: plan)
            reload()
            toast(message) { [weak self] in
                self?.write { db in try TogetherService(db).save(plan, replacing: saved) }
            }
        } catch { report(error) }
    }

    func pinDays(_ plan: TogetherPlan, start: Date) {
        var edited = plan
        let existing = plan.pinDates.contains(start)
        if existing { edited.pins.removeAll { $0.start == start } }
        else { edited.pins.append(.init(start: start)) }
        changedDays(plan, to: edited, message: existing ? "Break unpinned" : "Pinned for comparison")
    }

    func loadDaysCalendar(for plan: TogetherPlan, start: Date) {
        guard daysAvailable, calendarConnection.enabled, !calendarConnection.chosen.isEmpty else { return }
        for anchor in plan.calendarAnchors(start: start) { calendarConnection.load(around: anchor) }
    }

    func openNextDays() {
        guard enabled(.days) else { return }
        let plans = daysPlans
        guard let match = DaysWidgetProjection(plans, schedule: daysSchedule(plans)).next else {
            go(.days)
            return
        }
        go(.days, id: match.plan.id, date: match.span.start)
    }
}

struct DaysPinButton: View {
    @EnvironmentObject private var model: Workspace
    let plan: TogetherPlan
    let start: Date

    var body: some View {
        let pinned = plan.pinDates.contains(start)
        let full = !pinned && plan.pins.count >= 2
        let action = full ? "Unpin an option first" : pinned ? "Unpin" : "Pin to compare"
        Button { model.pinDays(plan, start: start) } label: {
            Image(systemName: pinned ? "pin.fill" : "pin")
                .foregroundStyle(pinned ? Color.daysInk : .mutedInk)
                .frame(width: 27, height: 27).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(full).opacity(full ? 0.44 : 1)
            .help(action).accessibilityLabel(action + " " + DaysText.date(start))
    }
}
