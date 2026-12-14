import DaymarkCore
import SwiftUI

extension ShapeStyle where Self == Color {
    static var dispatchInk: Color { Color.adaptive(0x13649A, 0x75C0F5) }
}

struct ErrandShelf: Sendable {
    let rows: [DispatchPlan]
    let next: DispatchPlan?
    let nextIsPast: Bool

    init(_ plans: [DispatchPlan], now: Date, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let minute = Planner(calendar: calendar).minute(of: now)
        func past(_ plan: DispatchPlan) -> Bool {
            plan.day < today || (plan.day == today && (plan.booking?.route.finish ?? plan.due ?? 1440) <= minute)
        }
        rows = plans.sorted { a, b in
            let old = past(a)
            if old != past(b) { return !old }
            if a.day != b.day { return old ? a.day > b.day : a.day < b.day }
            if a.leave != b.leave { return old ? a.leave > b.leave : a.leave < b.leave }
            return a.id.uuidString < b.id.uuidString
        }
        next = rows.first { !past($0) && $0.booking?.next != nil } ?? rows.first
        nextIsPast = next.map(past) ?? false
    }
}

struct DispatchPlanWidget: View {
    @EnvironmentObject private var model: Workspace
    var glance = false
    var list = false
    private struct Key: Equatable {
        let stamp: UUID?
        let tasks: UUID?
        let minute: Int
        let calendar: Calendar
        let lastRead: Date?
        let busyCount: Int
    }
    private struct Snapshot: Sendable {
        let shelf: ErrandShelf
        let current: Bool
    }

    var body: some View {
        let clock = model.now
        let plans = model.items(DispatchPlan.self)
        let available = !list && model.enabled(.tasks) && model.enabled(.planner)
        let tasks = available ? model.tasks : []
        let index = available ? model.dependencies.items : [:]
        let busy = available ? model.calendarConnection.blocks : []
        let key = Key(stamp: model.stamp(DispatchPlan.self), tasks: available ? model.stamp(WorkItem.self) : nil,
                      minute: Int(clock.timeIntervalSince1970 / 60), calendar: .current,
                      lastRead: available ? model.calendarConnection.lastRead : nil, busyCount: busy.count)
        WidgetProjection(key: key, compute: {
            let shelf = ErrandShelf(plans, now: clock, calendar: key.calendar)
            guard available, !shelf.nextIsPast, let plan = shelf.next, let booking = plan.booking,
                  booking.matches(day: plan.day, tasks: index, calendar: key.calendar) else {
                return Snapshot(shelf: shelf, current: false)
            }
            let conflict = plan.hasNewConflict(tasks: tasks, calendarBlocks: busy, planner: Planner(calendar: key.calendar))
            return Snapshot(shelf: shelf, current: !conflict)
        }) { snapshot in
            let shelf = snapshot.shelf
            if let plan = shelf.next {
                if list { trips(shelf.rows) }
                else if !shelf.nextIsPast, let booking = plan.booking, let visit = booking.next, let stop = plan.stop(visit.id) {
                    let stable = snapshot.current && model.calendarConnection.ready(for: plan.day)
                    if glance {
                        let today = key.calendar.isDate(plan.day, inSameDayAs: clock)
                        let date = plan.day.formatted(.dateTime.month(.abbreviated).day())
                        let lead = today ? "Leave" : "Leave \(date)"
                        GlanceRecord(stop.place,
                                     detail: stable ? "\(lead) at \(Display.time(visit.depart))" : "Check Planner blocks",
                                     symbol: "location", color: stable ? .dispatchInk : .amber) {
                            open(plan, visit.id)
                        }
                    } else {
                        upcoming(plan, booking, visit, stop, stable: stable)
                    }
                } else if glance {
                    let detail = shelf.nextIsPast ? "Past trip" : plan.booking == nil ? "Review trip" : "All stops visited"
                    GlanceRecord(plan.title, detail: detail,
                                 symbol: ModuleID.dispatch.symbol, color: .dispatchInk) { open(plan) }
                } else {
                    preview(plan, past: shelf.nextIsPast)
                }
            } else {
                VStack(spacing: 7) {
                    if !glance {
                        EmptyPanel("Plan a route", symbol: ModuleID.dispatch.symbol,
                                   message: "Find a stop order that fits opening times and your return deadline.")
                    }
                    Button("New trip", systemImage: "plus") { model.go(.dispatch, section: .dispatchNew) }
                        .buttonStyle(.bordered).frame(maxWidth: .infinity).help("Plan your first trip")
                }
            }
        }
    }

    private func open(_ plan: DispatchPlan, _ id: UUID? = nil) {
        model.go(.dispatch, id: plan.id, section: id.map(PageSection.dispatchVisit) ?? .main)
    }

    private func date(_ plan: DispatchPlan) -> some View {
        Text(plan.day, format: .dateTime.month(.abbreviated).day())
            .font(.callout).foregroundStyle(.mutedInk).monospacedDigit().lineLimit(1).fixedSize()
    }

    private func preview(_ plan: DispatchPlan, past: Bool) -> some View {
        let count = plan.booking?.route.visits.count ?? plan.stops.count
        let label = past ? "Past trip" : plan.booking == nil ? "Draft" : "All visited"
        return VStack(alignment: .leading, spacing: 10) {
            Button { open(plan) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        InfoTag(label, color: .dispatchInk)
                        Spacer()
                        date(plan)
                    }
                    Text(plan.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                    HStack {
                        Text(plan.origin).lineLimit(1).foregroundStyle(.mutedInk)
                        Spacer()
                        Text(Display.time(plan.leave)).monospacedDigit().fontWeight(.medium)
                    }
                    HStack {
                        Text(count == 1 ? "1 stop" : "\(count) stops").foregroundStyle(.mutedInk)
                        Spacer()
                        if let due = plan.due { Text("By \(Display.time(due))").monospacedDigit() }
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Open \(plan.title)")
            Spacer(minLength: 2)
            Button(plan.booking == nil ? "Review trip" : "Open itinerary", systemImage: "arrow.right") { open(plan) }
                .buttonStyle(.bordered)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func upcoming(_ plan: DispatchPlan, _ booking: ErrandBooking, _ visit: ErrandVisit,
                          _ stop: ErrandStop, stable: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { open(plan) } label: {
                HStack(spacing: 8) {
                    Text(plan.title).font(.callout).fontWeight(.medium).lineLimit(1)
                    Spacer(minLength: 0)
                    date(plan)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Open \(plan.title)")
            Button { open(plan, visit.id) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        ForEach(booking.route.visits.indices, id: \.self) { index in
                            Capsule().fill(index < booking.visited ? Color.good : index == booking.visited ? .dispatchInk : .line)
                                .frame(height: 5)
                        }
                    }.accessibilityHidden(true)
                    HStack(spacing: 8) {
                        Text("Stop \(booking.visited + 1) of \(booking.route.visits.count)")
                            .font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                        Spacer(minLength: 0)
                        if !stable { InfoTag("Check blocks", color: .amber, dense: true) }
                    }
                    Text(stop.place).font(.system(size: 16, weight: .semibold)).lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack {
                        Text("Depart").foregroundStyle(.mutedInk)
                        Spacer()
                        Text(Display.time(visit.depart)).monospacedDigit().fontWeight(.medium)
                    }
                    HStack {
                        Text("Arrive").foregroundStyle(.mutedInk)
                        Spacer()
                        Text(Display.time(visit.arrival)).monospacedDigit().fontWeight(.medium)
                    }
                    HStack {
                        Text("Visit").foregroundStyle(.mutedInk)
                        Spacer()
                        Text("\(Display.time(visit.start))–\(Display.time(visit.end))")
                            .monospacedDigit().fontWeight(.medium)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Inspect this stop")
            Spacer(minLength: 0)
            Button { open(plan) } label: {
                HStack {
                    Text(plan.destination == nil ? "Return" : "Finish").fontWeight(.medium)
                    Spacer()
                    Text(Display.time(booking.route.finish)).monospacedDigit().fontWeight(.semibold)
                }.contentShape(Rectangle()).foregroundStyle(.dispatchInk)
            }.buttonStyle(.plain).help("Open the complete itinerary")
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func trips(_ plans: [DispatchPlan]) -> some View {
        if glance {
            GlanceLabel("Saved trips", value: plans.count.formatted(), symbol: "list.bullet.rectangle",
                        color: .dispatchInk) { model.go(.dispatch, section: .dispatchTrips) }
        } else {
            VStack(spacing: 0) {
                ForEach(plans.prefix(3)) { plan in
                    Button { open(plan) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: plan.booking == nil ? "pencil" : "calendar.badge.checkmark")
                                .foregroundStyle(plan.booking == nil ? Color.mutedInk : .dispatchInk)
                                .frame(width: 19).accessibilityLabel(plan.booking == nil ? "Draft" : "Reserved")
                            VStack(alignment: .leading, spacing: 3) {
                                Text(plan.title).fontWeight(.medium).lineLimit(1)
                                date(plan)
                            }
                            Spacer(minLength: 0)
                            Text(Display.time(plan.leave)).monospacedDigit().fontWeight(.medium)
                                .frame(width: 46, alignment: .trailing)
                        }.frame(height: 50).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Review \(plan.title)")
                }
                Spacer(minLength: 0)
                Divider()
                Button { model.go(.dispatch, section: .dispatchTrips) } label: {
                    HStack {
                        Text("All trips")
                        Spacer()
                        Text(plans.count.formatted()).monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption)
                    }.font(.callout).foregroundStyle(.dispatchInk).frame(height: 34).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
