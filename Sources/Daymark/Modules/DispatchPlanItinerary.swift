import DaymarkCore
import SwiftUI

private struct ErrandEvaluation: Sendable {
    var previous: ErrandRoute?
    var report: ErrandReport?
    var issue: String?
    var warning: String?
    var routes: [ErrandRoute] {
        if issue != nil { return [] }
        if let report { return report.routes }
        return previous.map { [$0] } ?? []
    }

    static func compute(plan: DispatchPlan, tasks: [WorkItem], calendar: [WorkItem], hours: WorkHours?,
                        planner: Planner, ready: Bool, now: Date, delay: ErrandDelay?) -> Self {
        var result = Self()
        do {
            if let booking = plan.booking {
                result.previous = booking.route
                if !ready {
                    result.warning = "This is the saved itinerary. Current Planner availability could not be checked."
                } else if !booking.matches(day: plan.day, tasks: Dictionary(tasks.map { ($0.id, $0) },
                                                                           uniquingKeysWith: { a, _ in a })) {
                    result.warning = "A reserved task moved or disappeared. Check the current times in Planner."
                } else if plan.hasNewConflict(tasks: tasks, calendarBlocks: calendar, planner: planner) {
                    result.warning = "Another commitment now overlaps the reservation. Check it in Planner."
                }
            } else {
                let original = try plan.solve(tasks: tasks, calendarBlocks: calendar,
                                              hours: hours, planner: planner, now: now)
                result.report = original
                result.previous = original.best
            }
            if let delay {
                guard (1...720).contains(delay.minutes) else {
                    throw DaymarkError("Enter a delay between 1 and 720 minutes.")
                }
                result.report = try plan.simulate(delay, tasks: tasks, calendarBlocks: calendar, hours: hours,
                                                  planner: planner, now: now)
            }
        } catch { result.issue = error.localizedDescription }
        return result
    }
}

struct ErrandItinerary: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.narrowPage) private var narrow
    let plan: DispatchPlan
    let show: (ErrandPanel) -> Void
    @State private var selected: UUID?
    @State private var choice = 0
    @State private var originalChoice = 0
    @State private var originalRoute: ErrandRoute?
    @State private var whatIf = false
    @State private var target: UUID?
    @State private var minutes = 20
    @State private var pendingFocus = false

    private struct Key: Equatable {
        let revision: UUID
        let records: Int
        let now: Int
        let zone: TimeZone
        let overlay: Date?
        let ready: Bool
        let delay: ErrandDelay?
        let disabled: Set<ModuleID>
    }
    private var connected: Bool { model.enabled(.tasks) && model.enabled(.planner) }
    private var ready: Bool { connected && model.calendarConnection.ready(for: plan.day) }
    private var delay: ErrandDelay? { whatIf ? ErrandDelay(at: target, minutes: minutes) : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            toolbar
            if connected && !ready && plan.booking == nil {
                EmptyPanel("Checking availability", symbol: "calendar", message: model.calendarConnection.status)
            } else if !connected && plan.booking == nil && plan.stops.contains(where: { $0.taskID != nil }) {
                EmptyPanel("Linked tasks unavailable", symbol: "link",
                           message: "Enable Tasks and Planner in Settings to check task links and reserve this trip.")
            } else {
                report
            }
        }
        .onChange(of: plan.day, initial: true) { if connected { model.calendarConnection.load(around: plan.day) } }
        .onChange(of: plan.revision) { choice = 0; whatIf = false }
        .onChange(of: model.pageVisit, initial: true) { _, visit in
            guard visit.location.page == .dispatch else { return }
            if case .dispatchVisit(let stop) = visit.location.section { selected = stop; pendingFocus = true }
            else { selected = nil }
        }
    }

    private var toolbar: some View {
        ModuleToolbar {
            IconButton("View all trips", "chevron.left") { model.go(.dispatch, section: .dispatchTrips) }
            Text(plan.title).font(.system(size: 15, weight: .semibold)).lineLimit(1).help(plan.title)
            Spacer(minLength: 0)
            if plan.booking == nil {
                if narrow {
                    IconButton("Edit travel times", "arrow.left.arrow.right") { show(.editor(plan, .travel)) }
                } else {
                    Button("Travel times", systemImage: "arrow.left.arrow.right") { show(.editor(plan, .travel)) }
                }
                Button("Edit trip", systemImage: "pencil") { show(.editor(plan, .trip)) }
            } else if model.enabled(.planner) {
                Button("Planner", systemImage: "calendar") {
                    model.go(.planner, id: plan.booking?.blocks.first?.id, date: plan.day)
                }
            }
            Menu {
                Button("New trip…", systemImage: "plus") { show(.editor(nil, .trip)) }
                Button("Plan another day…", systemImage: "calendar.badge.plus") {
                    do {
                        let next = Planner().addingDays(1, to: max(plan.day, model.now))
                        show(.repeatTrip(try plan.newDraft(on: next)))
                    } catch { model.report(error) }
                }
                if plan.booking == nil {
                    Button("Edit stops…", systemImage: "mappin.and.ellipse") { show(.editor(plan, .stops)) }
                } else if connected {
                    Button("Release reservation…", systemImage: "calendar.badge.minus") { show(.release(plan)) }
                }
                Toggle("Include in tool counts", isOn: Binding(get: { plan.shareCounts }, set: toggleCounts))
                    .help("Allow command-line and MCP clients to count this trip, its reservation and visits left. Place names and times stay private.")
                Divider()
                Button("Delete trip…", systemImage: "trash", role: .destructive) { show(.remove(plan)) }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 16))
                    .frame(width: 26, height: 28).foregroundStyle(.dispatchInk)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Trip options")
                .accessibilityLabel("Trip options")
        }
    }

    private var report: some View {
        let available = ready
        let tasks = available ? model.tasks : []
        let blocks = available ? model.calendarConnection.blocks : []
        let hours = available ? model.weeklyHours : nil
        let now = model.now, planner = Planner()
        let current = plan, delayed = delay
        let key = Key(revision: current.revision, records: model.revision, now: Int(now.timeIntervalSince1970 / 60),
                      zone: planner.calendar.timeZone, overlay: model.calendarConnection.lastRead, ready: available,
                      delay: delayed, disabled: model.prefs.disabled)
        return VStack(alignment: .leading, spacing: 10) {
            if whatIf { delayEditor }
            WidgetProjection(key: key, compute: {
                ErrandEvaluation.compute(plan: current, tasks: tasks, calendar: blocks,
                                          hours: hours, planner: planner, ready: available, now: now, delay: delayed)
            }) { value in
                ScrollViewReader { proxy in
                    PageScroll {
                        VStack(alignment: .leading, spacing: 12) {
                            if plan.shareCounts {
                                ErrandNotice(text: "Tool clients can count this trip, its reservation and visits left.",
                                             tint: .dispatchInk, symbol: "terminal")
                            }
                            if !connected {
                                ErrandNotice(text: "Route preview only. Enable Tasks and Planner to check availability.")
                            }
                            if let warning = value.warning { ErrandNotice(text: warning) }
                            if let route = selectedRoute(value) {
                                overview(value, route: route)
                                if let booking = plan.booking, !whatIf { progress(booking) }
                                ErrandRouteTable(plan: plan, route: route, simulated: whatIf, selected: $selected,
                                    choose: { id in
                                        selected = id
                                        if let id { center(id, proxy) }
                                    }, edit: { show(.editor(plan, .stops, $0)) }, mark: mark,
                                    travel: { show(.editor(plan, .travel)) })
                                notes(value, route: route)
                            } else {
                                failed(value)
                            }
                        }.padding(.bottom, 12)
                    }
                    .onAppear { focusIfNeeded(proxy) }
                    .onChange(of: pendingFocus) { focusIfNeeded(proxy) }
                }
            }
        }
    }

    private func selectedRoute(_ value: ErrandEvaluation) -> ErrandRoute? {
        value.routes.indices.contains(choice) ? value.routes[choice] : value.routes.first
    }

    private func focusIfNeeded(_ proxy: ScrollViewProxy) {
        if pendingFocus, let selected { pendingFocus = false; center(selected, proxy) }
    }

    private func center(_ id: UUID, _ proxy: ScrollViewProxy) {
        Task { @MainActor in
            await Task.yield()
            if selected == id { proxy.scrollTo(id, anchor: .center) }
        }
    }

    private var delayEditor: some View {
        HStack(spacing: 10) {
            Text("Delay").fontWeight(.medium)
            Picker("Delay", selection: $target) {
                if (plan.booking?.visited ?? 0) == 0 { Text("Departure").tag(UUID?.none) }
                ForEach(remaining) { stop in
                    Text("At \(stop.place)").tag(Optional(stop.id))
                }
            }.labelsHidden().lineLimit(1).accessibilityLabel("Where to add time")
            ErrandMinutes("Delay length", $minutes, 1...720)
            Spacer(minLength: 0)
            Button("Reset") {
                whatIf = false
                choice = originalChoice
                originalRoute = nil
            }.keyboardShortcut(.cancelAction)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(11).background(Color.amber.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
            .onChange(of: delay) { if whatIf { choice = 0 } }
    }

    private var remaining: [ErrandStop] {
        guard let booking = plan.booking else { return plan.stops }
        return booking.route.visits.dropFirst(max(0, booking.visited)).compactMap { plan.stop($0.id) }
    }

    private func overview(_ value: ErrandEvaluation, route: ErrandRoute) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                Text(plan.day, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day()).font(.headline)
                if let due = plan.due {
                    InfoTag("By \(Display.time(due))", color: .dispatchInk, dense: true)
                }
                Spacer(minLength: 0)
                if !whatIf && ready && !remaining.isEmpty {
                    Button("Try delay…") {
                        originalRoute = route
                        originalChoice = choice
                        minutes = 20
                        target = plan.booking?.next?.id ?? route.visits.first?.id
                        choice = 0
                        whatIf = true
                    }.help("Recalculate without changing the saved trip")
                }
                if plan.booking == nil && !whatIf && connected {
                    let passed = Planner().date(on: plan.day, minute: plan.leave).map { $0 < model.now } ?? true
                    if passed {
                        Button("Change date…") { show(.editor(plan, .trip)) }.help("Departure has passed")
                    } else {
                        Button("Review booking") { show(.review(plan, route)) }
                            .buttonStyle(ErrandPrimary()).help("Check the Planner blocks before reserving")
                    }
                } else if whatIf {
                    InfoTag("Preview", color: .amber)
                } else if plan.booking != nil {
                    InfoTag("Reserved", symbol: "calendar.badge.checkmark", color: .good)
                }
            }
            ErrandSummary(plan: plan, route: route) { selected = $0; pendingFocus = true }
            if value.routes.count > 1 {
                Divider()
                options(value, route: route)
            }
            if whatIf { difference(value, route: route) }
        }.panel(padding: 16)
    }

    private func options(_ value: ErrandEvaluation, route: ErrandRoute) -> some View {
        HStack(spacing: 8) {
            ForEach(value.routes.indices, id: \.self) { i in
                let item = value.routes[i]
                let selected = item == route
                let shorter = value.report?.shorter == item
                let label = shorter ? "Earlier return" : i == 0 ? "Best fit" : "Other order"
                Button {
                    choice = i
                    self.selected = nil
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Text(label).fontWeight(.medium).lineLimit(1)
                            Spacer(minLength: 0)
                            if selected { Image(systemName: "checkmark").font(.caption.bold()) }
                        }
                        HStack(spacing: 4) {
                            Text(item.visits.count == 1 ? "1 stop" : "\(item.visits.count) stops")
                            Spacer(minLength: 0)
                            Text(Display.time(item.finish))
                        }.font(.callout).monospacedDigit()
                    }.padding(.horizontal, 10).padding(.vertical, 8)
                        .background(selected ? Color.dispatchInk.opacity(0.11) : Color.wash.opacity(0.73),
                                    in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(selected ? Color.dispatchInk : .ink)
                }.buttonStyle(.plain)
                    .accessibilityLabel("\(label), \(item.visits.count) stops, finish at \(Display.time(item.finish))")
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private func difference(_ value: ErrandEvaluation, route: ErrandRoute) -> some View {
        if let original = originalRoute ?? value.previous {
            let delta = route.finish - original.finish
            let changes = route.order != original.order
            let detail = delta > 0 ? "\(delta) min later" : delta == 0 ? "Same finish" : "\(-delta) min earlier"
            HStack {
                Text("Originally \(Display.time(original.finish))").foregroundStyle(.mutedInk)
                Spacer(minLength: 3)
                if changes { InfoTag("Route changed", color: .amber, dense: true) }
                Text(detail).fontWeight(.medium)
            }.font(.callout).monospacedDigit()
        }
        Text("Preview only. Reset to return to your saved trip.")
            .font(.callout).foregroundStyle(.mutedInk)
    }

    private func progress(_ booking: ErrandBooking) -> some View {
        HStack(spacing: 10) {
            if let visit = booking.next {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Next stop \(booking.visited + 1) of \(booking.route.visits.count)")
                        .font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                    Button(plan.stop(visit.id)?.place ?? "Visit") {
                        selected = visit.id
                        pendingFocus = true
                    }.lineLimit(1).buttonStyle(.plain).fontWeight(.semibold)
                }
                Spacer()
                Button("Mark visited", systemImage: "checkmark") { mark(visit.id, true) }
                    .help("Advance the trip. Task completion is separate.")
            } else {
                Label("All stops visited", systemImage: "checkmark.circle.fill").foregroundStyle(.good)
                Spacer()
            }
            if booking.visited > 0, booking.route.visits.indices.contains(booking.visited - 1) {
                IconButton("Undo last visit", "arrow.uturn.backward") {
                    mark(booking.route.visits[booking.visited - 1].id, false)
                }
            }
        }.panel(padding: 13)
    }

    private func notes(_ value: ErrandEvaluation, route: ErrandRoute) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !route.skipped.isEmpty {
                Text("Skipped optional stops").font(.headline)
                ForEach(route.skipped, id: \.self) { id in
                    if let stop = plan.stop(id) {
                        ErrandValue(name: stop.place, value: "\(stop.service) min")
                    }
                }
                if let issue = value.report?.issues.first { ErrandNotice(text: issue.message) }
            }
            if let report = value.report, report.missingLegs > 0 {
                ErrandNotice(text: report.missingLegs == 1 ? "One missing travel estimate limited the comparison." :
                                "\(report.missingLegs) missing travel estimates limited the comparison.")
            }
            if let count = value.report?.feasibleCount {
                ErrandValue(name: "Orders that fit", value: count.formatted())
            }
            if let defaultTime = plan.defaultTravel {
                ErrandValue(name: "Default travel estimate", value: "\(defaultTime) min per leg")
            }
            if let limit = plan.waitLimit {
                ErrandValue(name: "Waiting limit", value: "\(limit) min")
            }
            if ready {
                let calendars = model.calendarConnection.enabled && !model.calendarConnection.chosen.isEmpty
                ErrandValue(name: "Availability", value: calendars ? "Planner and selected calendars" : "Daymark Planner")
            }
            if model.enabled(.planner), model.weeklyHours != nil {
                ErrandValue(name: "Working hours", value: plan.useWorkHours ? "Applied" : "Ignored for this trip")
            }
        }.panel(padding: 15)
    }

    private func failed(_ value: ErrandEvaluation) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(whatIf ? "The delay breaks this route" : "No route fits yet").font(.headline)
                Spacer()
                Text(plan.day, format: .dateTime.month().day()).font(.callout).foregroundStyle(.mutedInk)
            }
            if let issue = value.issue { ErrandNotice(text: issue) }
            if let report = value.report, value.issue == nil {
                ForEach(report.issues.indices, id: \.self) { index in
                    ErrandNotice(text: report.issues[index].message)
                }
            }
            if whatIf {
                Text("Your original trip is unchanged. Try a smaller delay or choose Reset.")
                    .font(.callout).foregroundStyle(.mutedInk)
            } else if plan.booking == nil {
                if ready, let finish = value.report?.suggestedFinish {
                    Button("Review a \(Display.time(finish)) deadline…") {
                        show(.editor(plan, .trip, finish: finish))
                    }.buttonStyle(ErrandPrimary()).help("Open the suggested deadline in the trip editor before saving")
                }
                HStack {
                    Button("Edit stops") { show(.editor(plan, .stops)) }
                    Button("Set travel times") { show(.editor(plan, .travel)) }
                }
            }
            Divider()
            ErrandValue(name: "Leave \(plan.origin)", value: Display.time(plan.leave))
            ForEach(plan.stops) { stop in
                ErrandValue(name: stop.place, value: "\(stop.service) min")
            }
            if let due = plan.due { ErrandValue(name: "Finish at \(plan.finish)", value: Display.time(due)) }
        }.panel()
    }

    private func mark(_ id: UUID, _ done: Bool) {
        do {
            let saved = try ErrandService(database: model.db).mark(plan, visit: id, done: done)
            selected = saved.booking?.next?.id
            model.reload()
            model.toast(done ? "Visit recorded" : "Visit undone")
        } catch { model.reload(); model.report(error) }
    }

    private func toggleCounts(_ enabled: Bool) {
        do {
            try ErrandService(database: model.db).share(enabled, plan: plan)
            model.reload()
            model.toast(enabled ? "Trip included in aggregate counts" : "Trip hidden from tool counts")
        } catch { model.reload(); model.report(error) }
    }
}
