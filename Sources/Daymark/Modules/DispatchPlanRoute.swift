import DaymarkCore
import SwiftUI

private struct ErrandSegment: Identifiable {
    let id: Int
    let stop: UUID
    let label: String
    let place: String
    let minutes: Int
    let tint: Color
}

struct ErrandSummary: View {
    let plan: DispatchPlan
    let route: ErrandRoute
    let select: (UUID) -> Void
    private var segments: [ErrandSegment] {
        var segments = [ErrandSegment]()
        for row in route.visits {
            let place = plan.stop(row.id)?.place ?? "Stop"
            if row.travel > 0 {
                segments.append(.init(id: row.depart, stop: row.id, label: "Travel to", place: place,
                                      minutes: row.travel, tint: .dispatchInk))
            }
            if row.waiting > 0 {
                segments.append(.init(id: row.arrival, stop: row.id, label: "Wait at", place: place,
                                      minutes: row.waiting, tint: .amber))
            }
            segments.append(.init(id: row.start, stop: row.id, label: "Visit", place: place,
                                  minutes: row.service, tint: .good))
        }
        if route.returnTravel > 0, let last = route.visits.last {
            segments.append(.init(id: last.end, stop: last.id, label: plan.destination == nil ? "Return to" : "Finish at",
                                  place: plan.finish,
                                  minutes: route.returnTravel, tint: .dispatchInk))
        }
        return segments
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 18) {
                endpoint("Leave", place: plan.origin, minute: route.leave)
                Image(systemName: "arrow.right").foregroundStyle(.mutedInk).padding(.top, 22)
                endpoint(plan.destination == nil ? "Return" : "Finish", place: plan.finish, minute: route.finish)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 3) {
                    Text("Time away").font(.callout).foregroundStyle(.mutedInk)
                    Text(Display.minutes(route.duration)).font(.system(size: 22, weight: .semibold))
                        .monospacedDigit().lineLimit(1).fixedSize()
                    if let margin = route.margin {
                        Text(margin == 0 ? "Right on time" : "\(margin) min early")
                            .font(.callout).monospacedDigit()
                            .foregroundStyle(margin == 0 ? Color.amber : .good)
                    } else { Text("No deadline").font(.callout).foregroundStyle(.mutedInk) }
                }.fixedSize()
            }
            GeometryReader { area in
                HStack(spacing: 0) {
                    ForEach(segments) { item in
                        Button { select(item.stop) } label: {
                            Rectangle().fill(item.tint)
                                .overlay(alignment: .trailing) { Rectangle().fill(.paper).frame(width: 1) }
                                .frame(width: area.size.width * CGFloat(item.minutes) / CGFloat(max(1, route.duration)))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).help("\(item.label) \(item.place), \(item.minutes) min")
                            .accessibilityLabel("\(item.label) \(item.place)")
                            .accessibilityValue("\(item.minutes) minutes starting at \(Display.time(item.id))")
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 5))
            }.frame(height: 13)
            HStack(spacing: 16) {
                key("Travel", .dispatchInk, route.travel)
                key("Waiting", .amber, route.waiting)
                key("Visits", .good, route.service)
            }
        }
    }

    private func endpoint(_ name: String, place: String, minute: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.callout).foregroundStyle(.mutedInk)
            Text(Display.time(minute)).font(.system(size: 22, weight: .semibold)).monospacedDigit().fixedSize()
            Text(place).font(.callout).foregroundStyle(.mutedInk).lineLimit(1).help(place)
        }.frame(minWidth: 72, maxWidth: .infinity, alignment: .leading)
    }

    private func key(_ label: String, _ tint: Color, _ minutes: Int) -> some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 8, height: 8)
            Text(label).foregroundStyle(.mutedInk)
            Text(Display.minutes(minutes)).monospacedDigit().fontWeight(.medium)
        }.font(.callout).fixedSize().accessibilityElement(children: .combine)
    }
}

struct ErrandRouteTable: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.narrowPage) private var narrow
    let plan: DispatchPlan
    let route: ErrandRoute
    let simulated: Bool
    @Binding var selected: UUID?
    let choose: (UUID?) -> Void
    let edit: (UUID) -> Void
    let mark: (UUID, Bool) -> Void
    let travel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Stops").font(.headline)
                Spacer(minLength: 0)
                headings
            }.padding(.bottom, 10)
            ForEach(Array(route.visits.enumerated()), id: \.element.id) { index, visit in
                if let stop = plan.stop(visit.id) {
                    Divider()
                    row(stop, index: index, visit: visit)
                        .id(stop.id)
                    if selected == visit.id {
                        details(stop, index: index, visit: visit).padding(.bottom, 11)
                    }
                }
            }
            Divider()
            footer
        }.panel(padding: 16)
    }

    @ViewBuilder private var headings: some View {
        head("Arrive", 54)
        if !narrow { head("Wait", 66) }
        head("Visit", 67)
        head("Leave", 54)
        Color.clear.frame(width: 14, height: 10)
    }
    private func head(_ text: String, _ width: CGFloat) -> some View {
        Text(text).font(.callout).foregroundStyle(.mutedInk).frame(width: width, alignment: .trailing)
    }
    private func time(_ text: String, _ width: CGFloat, _ color: Color = .ink) -> some View {
        Text(text).monospacedDigit().fontWeight(.medium).lineLimit(1)
            .foregroundStyle(color).frame(width: width, alignment: .trailing)
    }

    private func row(_ stop: ErrandStop, index: Int, visit: ErrandVisit) -> some View {
        let done = index < (plan.booking?.visited ?? 0)
        let active = selected == visit.id
        return Button {
            choose(active ? nil : visit.id)
        } label: {
            HStack(spacing: 10) {
                ErrandNumber(index: index + 1, completed: done, selected: active)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        if stop.taskID != nil && model.enabled(.tasks) {
                            Image(systemName: "link").font(.caption).foregroundStyle(.iris).accessibilityLabel("Linked task")
                        }
                        Text(stop.place).fontWeight(.semibold).lineLimit(1)
                    }
                    HStack(spacing: 6) {
                        Text(visit.usesDefault ? "\(visit.travel) min default" : "\(visit.travel) min travel")
                            .foregroundStyle(.dispatchInk)
                        if narrow && visit.waiting > 0 {
                            InfoTag("\(visit.waiting) min wait", color: .amber, dense: true)
                        } else if stop.optional {
                            InfoTag("Optional", color: .mutedInk, dense: true)
                        }
                    }.font(.callout).monospacedDigit().lineLimit(1)
                }.multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                time(Display.time(visit.arrival), 54)
                if !narrow {
                    time(visit.waiting == 0 ? "—" : "\(visit.waiting) min", 66,
                         visit.waiting == 0 ? .mutedInk : .amber)
                }
                time("\(visit.service) min", 67)
                time(Display.time(visit.end), 54)
                Image(systemName: active ? "chevron.up" : "chevron.down").font(.caption)
                    .foregroundStyle(.mutedInk).frame(width: 14)
            }.frame(minHeight: 60).contentShape(Rectangle())
        }.buttonStyle(.plain).help(stop.place)
            .accessibilityLabel("\(stop.place), stop \(index + 1)")
            .accessibilityValue("Arrive \(Display.time(visit.arrival)), wait \(visit.waiting) minutes, stay \(visit.service) minutes and leave at \(Display.time(visit.end))")
            .accessibilityHint(active ? "Hide details" : "Inspect this stop")
    }

    private func details(_ stop: ErrandStop, index: Int, visit: ErrandVisit) -> some View {
        let prior = index > 0 ? plan.stop(route.visits[index - 1].id)?.place ?? plan.origin : plan.origin
        return VStack(alignment: .leading, spacing: 9) {
            Text(stop.place).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
            ErrandValue(name: "Leave \(prior)", value: Display.time(visit.depart))
            ErrandValue(name: "Travel estimate", value: visit.usesDefault ? "Default \(visit.travel) min" : "Custom \(visit.travel) min",
                        tint: .dispatchInk)
            if visit.waiting > 0 {
                ErrandValue(name: "Wait before the visit", value: "\(visit.waiting) min", tint: .amber)
            }
            ErrandValue(name: "Visit", value: "\(Display.time(visit.start))–\(Display.time(visit.end))", tint: .good)
            ForEach(stop.windows.indices, id: \.self) { window in
                ErrandValue(name: window == 0 ? "Open" : "Reopens", value: stop.windows[window].dispatchHours)
            }
            if let before = stop.after.flatMap(plan.stop) {
                ErrandValue(name: "Only after", value: before.place)
            }
            if let linked = stop.taskID, model.enabled(.tasks) {
                if let task = model.item(WorkItem.self, id: linked) {
                    Button { model.editTask(task) } label: {
                        Label(task.title, systemImage: "link").multilineTextAlignment(.leading).lineLimit(2)
                    }.buttonStyle(.plain).foregroundStyle(.dispatchInk).help("Open linked task")
                } else {
                    Text("Linked task unavailable").font(.callout).foregroundStyle(.amber)
                }
            }
            if !simulated {
                if let booking = plan.booking {
                    if index == booking.visited {
                        Button("Mark visited", systemImage: "checkmark") { mark(stop.id, true) }.buttonStyle(.bordered)
                            .help("This advances the itinerary. Task completion stays separate.")
                    } else if index == booking.visited - 1 {
                        Button("Undo visit", systemImage: "arrow.uturn.backward") { mark(stop.id, false) }
                    }
                } else {
                    Button("Edit stop…", systemImage: "pencil") { edit(stop.id) }.buttonStyle(.bordered)
                }
            }
        }.padding(13).background(.wash.opacity(0.66), in: RoundedRectangle(cornerRadius: 11))
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Image(systemName: plan.destination == nil ? "arrow.uturn.backward" : "flag")
                .foregroundStyle(.dispatchInk).frame(width: 25)
            Text(plan.finish).fontWeight(.medium).lineLimit(1).help(plan.finish)
            Spacer(minLength: 4)
            if route.usesDefault { InfoTag("Default", color: .dispatchInk, dense: true) }
            Text("\(route.returnTravel) min travel").font(.callout).monospacedDigit()
                .foregroundStyle(.mutedInk)
            time(Display.time(route.finish), 54)
            if plan.booking == nil && !simulated {
                Button { travel() } label: { Image(systemName: "pencil").frame(width: 14) }
                    .buttonStyle(.plain).foregroundStyle(.dispatchInk).help("Edit travel times")
                    .accessibilityLabel("Edit travel times")
            } else { Color.clear.frame(width: 14, height: 12) }
        }.padding(.top, 13)
    }
}
