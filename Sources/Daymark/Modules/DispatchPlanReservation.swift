import DaymarkCore
import SwiftUI

struct ErrandReserveSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let plan: DispatchPlan
    let route: ErrandRoute
    @State private var review: ErrandReview?
    @State private var issue: String?
    @State private var working = false

    var body: some View {
        ErrandSheet(title: "Reserve in Planner", error: issue, working: working) {
            if let review {
                ScrollView {
                    VStack(alignment: .leading, spacing: 11) {
                        HStack(spacing: 9) {
                            Text(plan.title).font(.headline).lineLimit(1)
                            Spacer()
                            Text(plan.day, format: .dateTime.month().day().year()).foregroundStyle(.mutedInk)
                        }
                        VStack(alignment: .leading, spacing: 9) {
                            ForEach(review.blocks) { block in
                                if block.id != review.blocks.first?.id { Divider() }
                                HStack(spacing: 10) {
                                    InfoTag(block.existing == nil ? "New" : "Task",
                                            color: block.existing == nil ? .dispatchInk : .iris, dense: true)
                                        .frame(width: 43, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(block.title).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                                        if let reminder = block.existing?.reminder {
                                            Text(reminder == 0 ? "Reminder at the start" : "Reminder \(reminder) min before")
                                                .font(.callout).foregroundStyle(.mutedInk).monospacedDigit()
                                        }
                                    }
                                    Spacer(minLength: 0)
                                    Text("\(Display.time(block.start))–\(Display.time(block.end))")
                                        .frame(width: 95, alignment: .trailing)
                                    Text("\(block.end - block.start) min").frame(width: 66, alignment: .trailing)
                                }.monospacedDigit()
                            }
                            Divider()
                            ErrandValue(name: "Total time reserved", value: "\(route.duration) min", tint: .dispatchInk)
                        }.panel(padding: 13)
                        summary(review)
                    }.padding(16)
                }
            } else if issue == nil {
                ProgressView("Checking available time…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } actions: {
            Button("Reserve trip", systemImage: "calendar.badge.plus") {
                if let review { reserve(review) }
            }.buttonStyle(ErrandPrimary()).keyboardShortcut(.defaultAction)
                .disabled(review == nil || issue != nil || !model.calendarConnection.ready(for: plan.day))
        }
        .task { await load() }
        .onChange(of: model.revision) {
            if !working { issue = "The workspace changed. Close this sheet and review the trip again." }
        }
    }

    private func summary(_ review: ErrandReview) -> some View {
        let created = review.blocks.filter { $0.existing == nil }.count
        let linked = review.blocks.count - created
        return VStack(alignment: .leading, spacing: 8) {
            if created > 0 {
                Text(created == 1 ?
                     "Adds one regular task called “Time away” for travel, waiting and unlinked visits." :
                     "Adds \(created) regular tasks called “Time away” for travel, waiting and unlinked visits.")
            }
            if linked > 0 {
                Text(linked == 1 ? "Schedules one linked task at its existing duration." :
                        "Schedules \(linked) linked tasks at their existing durations.")
            }
            Text("Planner and task tools can see the reserved times. Place names stay in Dispatch. Apple Calendar stays read-only.")
            if !route.skipped.isEmpty {
                Text("The following stops are left out.").fontWeight(.medium)
                ForEach(route.skipped, id: \.self) { id in
                    Text(plan.stop(id)?.place ?? "Optional stop")
                }
            }
        }.font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
    }

    private func load() async {
        guard model.calendarConnection.ready(for: plan.day) else { issue = model.calendarConnection.status; return }
        let overlay = model.calendarConnection.blocks
        let url = model.db.url, value = plan, selected = route
        do {
            let job = Task.detached(priority: .userInitiated) {
                try ErrandService(database: Database(url: url)).review(value, route: selected, calendarBlocks: overlay)
            }
            let result = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
            try Task.checkCancellation()
            review = result
        } catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }

    private func reserve(_ review: ErrandReview) {
        guard !working, model.calendarConnection.ready(for: plan.day) else { return }
        let overlay = model.calendarConnection.blocks
        let url = model.db.url
        working = true
        Task { @MainActor in
            do {
                let saved = try await Task.detached(priority: .userInitiated) {
                    try ErrandService(database: Database(url: url)).reserve(review, calendarBlocks: overlay)
                }.value
                model.reload()
                dismiss()
                model.toast("Trip reserved in Planner") { [weak model] in
                    model?.write { try ErrandService(database: $0).release(saved) }
                }
            } catch {
                working = false
                model.reload()
                issue = error.localizedDescription
            }
        }
    }
}

struct ErrandRemoveSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let plan: DispatchPlan
    let release: Bool
    @State private var problem: String?

    var body: some View {
        ErrandSheet(title: release ? "Release reservation?" : "Delete this trip?", error: problem) {
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    Text(plan.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                    Text(plan.day, format: .dateTime.weekday().month().day().year()).foregroundStyle(.mutedInk)
                    if release, let booking = plan.booking {
                        ErrandNotice(text: "Release removes the Time away tasks and restores the original dates of linked tasks. The trip stays in Dispatch.")
                        if booking.visited > 0 {
                            Text("Undo visited stops first.").foregroundStyle(.coral)
                        }
                        VStack(spacing: 11) {
                            ForEach(booking.blocks) { block in
                                let time = "\(Display.time(block.start))–\(Display.time(block.end))"
                                ErrandValue(name: block.created ? "Remove Time away" : "Restore linked task", value: time)
                            }
                        }.panel(padding: 13)
                        Text("If a reserved task changed or gained a link, adjust its time in Planner.")
                            .font(.callout).foregroundStyle(.mutedInk)
                    } else {
                        Text("Remove this plan, its stops and its travel estimates from Dispatch.")
                        if plan.booking != nil {
                            ErrandNotice(text: "All reserved times will remain in Planner. To free the time instead, cancel and choose Release reservation.")
                        } else {
                            Text("Any linked tasks stay in Tasks.").foregroundStyle(.mutedInk)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
            }
        } actions: {
            Button(release ? "Release reservation" : "Delete trip", role: .destructive) { apply() }
                .disabled(release && (plan.booking?.visited ?? 0) > 0)
        }
    }

    private func apply() {
        do {
            let service = ErrandService(database: model.db)
            if release { try service.release(plan) }
            else { try service.remove(plan) }
            dismiss()
            model.reload()
            if !release { model.go(.dispatch, section: .dispatchTrips) }
            model.toast(release ? "Trip released" : "Trip removed")
        } catch { problem = error.localizedDescription }
    }
}
