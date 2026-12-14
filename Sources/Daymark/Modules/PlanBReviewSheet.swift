import DaymarkCore
import SwiftUI

struct PlanBReviewSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let plan: PlanB
    let action: PlanBReview.Action
    @State private var preview: PlanBReview?
    @State private var working = false
    @State private var issue: String?
    @State private var confirmed = false
    @State private var sameEvent = false

    private var event: Int? {
        if case let .confirm(outcome) = action { return outcome.event }
        return nil
    }

    private var ready: Bool { model.canSuggestTasks && model.calendarConnection.ready(for: plan.day) }
    private var allowed: Bool {
        guard ready, issue == nil, let preview else { return false }
        return (event == nil || confirmed) && (preview.matchingCalendarTimes.isEmpty || sameEvent)
    }

    var body: some View {
        ErrandSheet(title: event == nil ? "Reserve shared work" : "Confirm one outcome", error: issue, working: working) {
            if let preview, issue == nil {
                ScrollView {
                    VStack(alignment: .leading, spacing: 13) {
                        HStack {
                            Text(plan.title).font(.headline).lineLimit(2).help(plan.title)
                            Spacer()
                            Text(plan.day, format: .dateTime.month(.abbreviated).day().year()).foregroundStyle(.mutedInk)
                        }
                        if let event {
                            Toggle("I know the event starts at \(Display.time(event)).", isOn: $confirmed)
                                .fontWeight(.medium).monospacedDigit().toggleStyle(.checkbox)
                        }
                        if !preview.matchingCalendarTimes.isEmpty {
                            ForEach(preview.matchingCalendarTimes, id: \.self) { time in
                                Label("Calendar is already busy at \(Display.time(time)).", systemImage: "calendar")
                                    .foregroundStyle(.amber)
                            }
                            Toggle("Those busy periods are for this event.", isOn: $sameEvent).toggleStyle(.checkbox)
                        }
                        if preview.slots.isEmpty {
                            Text("All work is reserved. Only the confirmed time changes in Plan B.").panel()
                        } else {
                            bookings(preview)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            if event == nil {
                                Text("Only work starting before \(Display.time(plan.decision)) enters Planner.")
                            } else if !plan.reserved.isEmpty {
                                Text("The earlier reservation stays in place. Only the tasks above are added.")
                            }
                            Text("New tasks and linked times are visible in Planner, Tasks and task tools. The event itself stays in Plan B. Calendar stays read-only.")
                        }.font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    }.padding(16)
                }
            } else if issue == nil {
                ProgressView("Rechecking each opening…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } actions: {
            Button(event == nil ? "Reserve in Planner" : "Confirm and save", action: save)
                .buttonStyle(PlanBPrimary()).keyboardShortcut(.defaultAction).disabled(!allowed)
        }
        .task { await load() }
        .onChange(of: model.revision) {
            if !working { issue = "The workspace changed. Close this sheet and review the current comparison." }
        }
    }

    private func bookings(_ preview: PlanBReview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(preview.slots) { slot in
                if slot.id != preview.slots.first?.id { Divider() }
                HStack(spacing: 10) {
                    let linked = plan.jobs.first { $0.id == slot.id }?.taskID != nil
                    InfoTag(linked ? "Linked" : "New", color: linked ? .brand : .planBInk, dense: true)
                        .frame(width: 57, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(preview.titles[slot.id] ?? "Task").fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                        if let reminder = preview.reminders[slot.id] {
                            Text(reminder == 0 ? "Reminder at start" : "Reminder \(reminder) min before")
                                .font(.callout).foregroundStyle(.mutedInk)
                        }
                    }
                    Spacer(minLength: 0)
                    Text("\(Display.time(slot.start))–\(Display.time(slot.end))").frame(width: 97, alignment: .trailing)
                    Text("\(slot.end - slot.start) min").frame(width: 64, alignment: .trailing)
                }.monospacedDigit()
            }
        }.panel(padding: 13)
    }

    private func load() async {
        guard ready else { issue = "Refresh Planner and Calendar availability before reviewing this comparison."; return }
        let url = model.db.url, blocks = model.calendarConnection.blocks, saved = plan, choice = action
        do {
            let job = Task.detached(priority: .userInitiated) {
                try PlanBService(database: Database(url: url)).review(saved, action: choice, calendarBlocks: blocks)
            }
            let result = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
            try Task.checkCancellation()
            preview = result
        } catch {
            if !Task.isCancelled { issue = error.localizedDescription }
        }
    }

    private func save() {
        guard allowed, !working, let preview else { return }
        let url = model.db.url, blocks = model.calendarConnection.blocks
        working = true
        Task { @MainActor in
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try PlanBService(database: Database(url: url)).apply(preview, calendarBlocks: blocks)
                }.value
                model.reload()
                dismiss()
                model.toast(event == nil ? "Shared work reserved" : "Event time confirmed") { [weak model] in
                    model?.write { try PlanBService(database: $0).release(result) }
                }
            } catch {
                working = false
                issue = error.localizedDescription
                model.reload()
            }
        }
    }
}

struct PlanBRemoveSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let plan: PlanB
    let release: Bool
    @State private var issue: String?
    @State private var working = false

    private var group: [PlanB.Receipt] { plan.confirmed == nil ? plan.reserved : plan.finalBookings }

    var body: some View {
        ErrandSheet(title: release ? "Release latest reservation?" : "Remove comparison?", error: issue, working: working) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(plan.title).font(.headline)
                    Text(plan.day, format: .dateTime.month().day().year()).foregroundStyle(.mutedInk)
                    if release {
                        if plan.confirmed != nil {
                            Text("Clears the confirmed event time. Any earlier shared reservation stays in place.")
                        }
                        ForEach(group) { row in
                            let job = plan.jobs.first { $0.id == row.slot.id }
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    if let job, job.taskID == nil {
                                        Text(job.title).fontWeight(.medium)
                                        Text("Remove the new Planner task").font(.callout).foregroundStyle(.mutedInk)
                                    } else {
                                        Text("Return linked task to its original day or inbox")
                                    }
                                }
                                Spacer(minLength: 0)
                                Text("\(Display.time(row.slot.start))–\(Display.time(row.slot.end))")
                                    .monospacedDigit().frame(width: 97, alignment: .trailing)
                            }.panel(padding: 10)
                        }
                        Text("If a task started, changed or gained a new link, the entire reservation stays in place.")
                            .foregroundStyle(.mutedInk)
                    } else {
                        Text("Removes this comparison, its private drafts and its reservation links. All regular tasks and their times stay in Planner.")
                        if plan.booked {
                            Label("You’ll lose the ability to release this reservation from Plan B.", systemImage: "exclamationmark.circle")
                                .foregroundStyle(.amber)
                        }
                    }
                }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(18)
            }
        } actions: {
            Button(release ? "Release" : "Remove comparison", role: .destructive, action: apply)
                .disabled(issue != nil)
        }
    }

    private func apply() {
        guard !working else { return }
        let value = plan, url = model.db.url, undo = release
        working = true
        Task { @MainActor in
            do {
                try await Task.detached(priority: .userInitiated) {
                    let service = try PlanBService(database: Database(url: url))
                    if undo { try service.release(value) }
                    else { try service.remove(value) }
                }.value
                model.reload()
                dismiss()
                if !undo { model.go(.planB, section: .planBList) }
            } catch {
                issue = error.localizedDescription
                working = false
                model.reload()
            }
        }
    }
}
