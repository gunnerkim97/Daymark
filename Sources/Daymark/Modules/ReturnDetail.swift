import DaymarkCore
import SwiftUI

struct ReturnDetail: View {
    @EnvironmentObject private var model: Workspace
    @State private var pending: Action?
    @State private var showMore = false
    let row: ReturnRow
    private var window: ReturnWindow { row.window }
    private enum Action {
        case release(ReturnWindow)
        case remove(ReturnWindow)
        var label: String {
            switch self {
            case .release: "Release visits"
            case .remove: "Remove link"
            }
        }
        var description: String {
            switch self {
            case .release:
                "Tasks that had dates return to those dates without times. New tasks and original Inbox tasks go to the Inbox. Existing timed bookings stay in place."
            case .remove:
                "This removes the return window, readiness mark and sharing choice. Both tasks and all scheduled times stay in Planner."
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ModuleToolbar {
                Button("All windows", systemImage: "chevron.left") { model.go(.returnWindows) }
                Spacer()
                Menu {
                    Button("New pair", systemImage: "plus") { model.go(.returnWindows, section: .returnNew) }
                    Button("Release visits…") { pending = .release(window) }
                        .disabled(window.launch.start <= model.now || window.actualReady != nil || !row.current)
                    Button("Remove link…", role: .destructive) { pending = .remove(window) }
                } label: { Label("Manage", systemImage: "ellipsis.circle") }.fixedSize()
                if row.current, !row.complete, window.launch.end <= model.now {
                    if window.actualReady == nil {
                        Button("Ready now", systemImage: "checkmark.circle") { ready(clear: false) }
                            .buttonStyle(.borderedProminent)
                            .help("Record the observed finish time without changing either visit")
                    } else {
                        Button("Clear mark") { ready(clear: true) }
                    }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    plan
                    visits
                    if row.current, !row.complete, model.now < window.check.start { openings }
                    tools
                }.padding(.bottom, 20)
            }
        }
        .onChange(of: window.revision, initial: true) {
            model.calendarConnection.load(around: window.launch.start)
        }
        .confirmationDialog((pending?.label ?? "Change") + "?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { action in
                Button(action.label, role: .destructive) { perform(action) }
            } message: { action in Text(action.description) }
    }

    private var plan: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: row.title).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    Text(window.check.start, format: .dateTime.weekday(.wide).month(.abbreviated).day().year())
                        .font(.callout).foregroundStyle(.mutedInk)
                }
                Spacer()
                InfoTag(row.label, color: row.phase.color).fixedSize()
            }
            ReturnMeasurements(first: window.launch.start, ready: window.ready,
                               latest: window.latest, booked: window.check.start, reported: window.actualReady != nil)
            Button { showCheck() } label: {
                ReturnDiagram(window).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Find the return visit in Planner").disabled(row.check == nil)
            ReturnLegend(outside: !window.fits)
            ReturnClockChange(start: window.launch.start, ready: window.ready, end: max(window.latest, window.check.end))
            Divider()
            explanation
            HStack {
                if row.launch != nil && row.check != nil && !row.complete && window.zone == Calendar.current.timeZone.identifier {
                    Button(window.launch.start <= model.now ? "Check return times" : "Replan visits",
                           systemImage: "calendar.badge.clock") {
                        model.go(.returnWindows, id: row.id, section: .returnEdit)
                    }.buttonStyle(.borderedProminent)
                }
                Spacer(minLength: 8)
                Button("Planner", systemImage: "calendar") { showCheck() }
            }
        }.panel()
    }

    @ViewBuilder private var explanation: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !row.current {
                let zoneChanged = window.zone != Calendar.current.timeZone.identifier
                warning(zoneChanged
                    ? "Your time zone changed. These are the original instants in local time. Remove the link and make a new pair to use the local schedule."
                    : "A task moved, changed duration or was removed. The diagram shows the last reservation. Check the tasks below before relying on these times.")
            } else if row.complete {
                Text("The return task is complete. Its completion time does not tell us when the visit began.")
            } else {
                if window.check.start < window.ready {
                    warning("The return starts before the job is ready. Check later openings.")
                } else if window.check.start > window.latest {
                    let late = ReturnText.elapsed(window.check.start.timeIntervalSince(window.latest))
                    warning("The return is \(late) after the latest start. Check other openings before relying on this booking.")
                } else if model.now > window.latest {
                    warning("The return window has passed. Check whether you made the visit before planning another.")
                } else if let margin = window.flexibility {
                    ReturnAllowance(margin: margin)
                } else {
                    let spare = window.latest.timeIntervalSince(window.check.start)
                    Text(spare > 0 ? "The return is booked \(ReturnText.elapsed(spare)) before the latest start."
                         : "The booked return is the last possible start.")
                }
                if !model.calendarConnection.ready(for: window.launch.start, days: window.nextDay ? 2 : 1) {
                    warning("Calendar availability is incomplete. Wait for the selected calendars before checking these visits.")
                } else if row.conflict(in: model.planningTasks) {
                    warning("A task or calendar block now overlaps a visit. Review the schedule in Planner.")
                }
                if let actual = window.actualReady {
                    let shift = actual.timeIntervalSince(window.scheduledReady)
                    Text(shift == 0 ? "The ready mark matches the original estimate."
                         : "Ready \(ReturnText.elapsed(shift)) \(shift < 0 ? "before" : "after") the estimate. Recording readiness does not move either task.")
                        .foregroundStyle(.mutedInk)
                } else {
                    Text("Use Ready now after the first visit if the job finishes early or late. Daymark does not monitor the job.")
                        .foregroundStyle(.mutedInk)
                }
            }
        }.font(.callout).fixedSize(horizontal: false, vertical: true)
    }

    private func warning(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.amber)
    }

    private var visits: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Planner tasks").font(.headline)
                Spacer()
                Text("\(window.workingMinutes) working minutes").monospacedDigit().fontWeight(.medium)
            }
            visit(row.launch, link: window.launch, label: "First visit", color: .tide)
            Divider()
            HStack {
                Text("Between visits").foregroundStyle(.mutedInk)
                Spacer()
                Text(ReturnText.elapsed(window.check.start.timeIntervalSince(window.launch.end)) + " elapsed")
                    .monospacedDigit().foregroundStyle(.mutedInk)
            }
            Divider()
            visit(row.check, link: window.check, label: "Return", color: .returnInk)
            Divider()
            HStack {
                InfoTag("Estimated wait " + Display.minutes(window.processMinutes), color: .mutedInk)
                InfoTag("Return within " + Display.minutes(window.graceMinutes), color: .returnInk)
                Spacer()
            }
        }.panel()
    }

    private func visit(_ item: WorkItem?, link: ReturnWindow.Visit, label: String, color: Color) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 4)
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(.caption.weight(.medium)).foregroundStyle(color)
                Text(verbatim: item?.title ?? "Missing task").fontWeight(.medium)
                    .fixedSize(horizontal: false, vertical: true)
                if let item, item.isDone { InfoTag("Complete", color: .good, dense: true) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 4) {
                if let item, let date = item.day {
                    Text(ReturnText.day(date)).foregroundStyle(.mutedInk)
                    Text(item.minute.map(Display.time) ?? "No time").fontWeight(.medium)
                } else { Text(item == nil ? "Removed" : "Inbox").foregroundStyle(.mutedInk) }
            }.monospacedDigit().frame(width: 80, alignment: .trailing)
            Text(item.map { Display.minutes($0.duration) } ?? "—")
                .monospacedDigit().frame(width: 66, alignment: .trailing)
            IconButton("Open \(label.lowercased()) task", "arrow.up.right.square") {
                if let latest = model.dependencies.items[link.id] { model.editTask(latest) }
            }.disabled(item == nil)
        }.fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var openings: some View {
        if let slots = window.openings(tasks: model.tasks, now: model.now, workHours: model.weeklyHours,
                                       context: model.returnContext(on: window.launch.start)) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Free before return").font(.headline)
                    Spacer()
                    Text(Display.minutes(slots.reduce(0) { $0 + $1.minutes })).fontWeight(.medium).monospacedDigit()
                }
                if slots.isEmpty {
                    Text("No open work time remains between these visits.")
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(slots.prefix(showMore ? slots.count : 3)) { slot in
                        HStack(spacing: 12) {
                            Text(ReturnText.day(slot.day)).foregroundStyle(.mutedInk)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(Display.time(slot.start) + " – " + Display.time(slot.end))
                                .frame(width: 122, alignment: .trailing)
                            Text(Display.minutes(slot.minutes)).frame(width: 72, alignment: .trailing)
                            Button("What fits?") { model.modal = .fit(slot.day, nil, endingAt: slot.end) }
                                .help("Find tasks for this opening")
                                .accessibilityLabel("Find tasks for \(ReturnText.day(slot.day)) from \(Display.time(slot.start)) to \(Display.time(slot.end))")
                        }.monospacedDigit()
                    }
                    if slots.count > 3 {
                        Button(showMore ? "Show fewer" : "Show all \(slots.count) openings") { showMore.toggle() }
                    }
                }
            }.panel()
        }
    }

    private var tools: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Include this pair in tool counts", isOn: Binding(get: { window.shareCounts }, set: { share($0) }))
            Text("The Return windows tool reports totals for shared pairs, ready marks and overnight pairs. The visits are ordinary tasks, visible separately to clients that can read Tasks.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func showCheck() {
        let check = model.dependencies.items[window.check.id]
        model.go(.planner, id: check?.id, date: check?.day ?? window.check.start)
    }

    private func perform(_ action: Action) {
        do {
            switch action {
            case .release(let snapshot):
                let context = model.returnContext(on: snapshot.launch.start)
                let receipt = try ReturnService(model.db).release(snapshot, context: context)
                model.returnSaved(receipt, message: "Visits released")
            case .remove(let snapshot):
                model.returnSaved(try ReturnService(model.db).detach(snapshot), message: "Link removed")
            }
        } catch { model.reload(); model.report(error) }
    }

    private func ready(clear: Bool) {
        do {
            let receipt = try ReturnService(model.db).ready(window, clear: clear)
            model.returnSaved(receipt, message: clear ? "Ready mark cleared" : "Ready time recorded")
        } catch { model.reload(); model.report(error) }
    }

    private func share(_ allow: Bool) {
        do {
            let receipt = try ReturnService(model.db).share(window, allow: allow)
            model.returnSaved(receipt, message: allow ? "Included in tool counts" : "Removed from tool counts")
        } catch { model.reload(); model.report(error) }
    }
}
