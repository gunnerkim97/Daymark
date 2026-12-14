import DaymarkCore
import SwiftUI

struct DaysImpact: View {
    @EnvironmentObject private var model: Workspace
    let board: TogetherBoard
    let span: TogetherOption
    let review: (TogetherService.Review) -> Void
    let off: (TogetherService.HoursReview) -> Void
    let hours: (Date) -> Void

    var body: some View {
        let moves = board.preview(start: span.start)
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(span.dates).font(.headline)
                    InfoTag(span.state.rawValue, color: span.color, dense: true)
                    Spacer()
                    Button("Change dates") { model.location.section = .main }
                    DaysPinButton(plan: board.plan, start: span.start)
                }
                HStack {
                    Text("Leave").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Busy").frame(width: 45, alignment: .trailing)
                    Text("Unknown").frame(width: 64, alignment: .trailing)
                    Text("Needed").frame(width: 50, alignment: .trailing)
                    Text("Limit").frame(width: 44, alignment: .trailing)
                }.font(.caption).foregroundStyle(.mutedInk)
                ForEach(span.leave) { leave in
                    HStack {
                        Text(verbatim: leave.person.name).lineLimit(1).help(leave.person.name)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(leave.busy)").frame(width: 45, alignment: .trailing)
                        Text("\(leave.unknown)").frame(width: 64, alignment: .trailing)
                        Text(leave.knownCost).frame(width: 50, alignment: .trailing)
                        Text("\(leave.person.allowance)").frame(width: 44, alignment: .trailing)
                    }.foregroundStyle(leave.costColor)
                }
                Divider()
                Text(board.plan.followsHours ?
                     "Your row follows Planner hours unless overridden. Everyone else’s days and all leave limits are estimates." :
                     "Leave is based on the days and allowances you entered. Busy days cannot be covered with leave.")
                    .font(.caption).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }.monospacedDigit().panel(padding: 14)
            if board.schedule.checkWork {
                work(moves)
                if !span.due.isEmpty { due }
                assumptions
            } else {
                Text("Enable Planner and Tasks in Settings to check time blocks and deadlines.")
                    .foregroundStyle(.mutedInk).frame(maxWidth: .infinity, alignment: .leading).panel()
            }
        }
    }

    private func work(_ moves: TogetherMoves) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Overlapping work").font(.headline)
                Spacer()
                if moves.canReview {
                    Button("Review moves…", systemImage: "calendar.badge.clock") { prepare() }
                        .buttonStyle(.borderedProminent)
                } else if !board.workingDates(start: span.start).isEmpty {
                    Button("Review days off…") { prepareHours() }.buttonStyle(.borderedProminent)
                }
                Text(Display.minutes(span.minutes)).fontWeight(.medium)
                    .frame(width: 65, alignment: .trailing).help("Whole task estimates, excluding calendar events")
            }
            if let warning = moves.warning {
                Label(warning, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
            }
            if span.work.isEmpty && span.checked {
                Text("No open tasks or busy blocks overlap these dates.").foregroundStyle(.mutedInk)
            } else if !span.work.isEmpty {
                HStack {
                    Text("Task or block").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Proposed time").frame(width: 114, alignment: .trailing)
                    Text("Length").frame(width: 60, alignment: .trailing)
                    Text("Lock").frame(width: 28)
                }.font(.caption).foregroundStyle(.mutedInk)
                ForEach(span.work) { work in
                    Divider()
                    workRow(work, moves: moves)
                }
                Text("A lock protects a task in this plan. Calendar busy blocks remain fixed. The total counts whole tasks, including those that cross midnight.")
                    .font(.caption).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        }.monospacedDigit().panel(padding: 14)
    }

    private func workRow(_ work: TogetherWork, moves: TogetherMoves) -> some View {
        let change = moves.changes.first { $0.id == work.id }
        let issue = moves.unresolved.first { $0.id == work.id }
        return HStack {
            task(work, detail: DaysText.time(work.day, work.minute))
            VStack(alignment: .trailing, spacing: 3) {
                if let lock = work.lock {
                    InfoTag(lockLabel(lock), color: .coral, dense: true)
                } else if let change {
                    Text(DaysText.time(change.after.day, change.after.minute)).foregroundStyle(.daysInk)
                        .lineLimit(1).minimumScaleFactor(0.85)
                } else if let issue {
                    Text(issue.reason).font(.caption).foregroundStyle(.amber)
                    if let date = issue.later {
                        Text(DaysText.date(date)).font(.caption).foregroundStyle(.mutedInk)
                    }
                } else { Text("Unchecked").foregroundStyle(.mutedInk) }
                if let deadline = work.deadline {
                    Text("Due \(DaysText.date(deadline))").font(.caption).foregroundStyle(.mutedInk)
                }
            }.frame(width: 114, alignment: .trailing)
            Text(Display.minutes(work.duration)).frame(width: 60, alignment: .trailing)
            if work.lock == nil || work.lock == .manual {
                let protected = work.lock == .manual
                IconButton(protected ? "Allow this task to move" : "Protect this task", protected ? "lock.fill" : "lock.open") {
                    var draft = board.plan
                    if protected { draft.protectedIDs.remove(work.id) }
                    else { draft.protectedIDs.insert(work.id) }
                    model.location.date = span.start
                    model.changedDays(board.plan, to: draft, message: protected ? "Task unlocked" : "Task protected")
                }
            } else {
                Image(systemName: "lock.fill").foregroundStyle(.mutedInk).frame(width: 28)
            }
        }
    }

    private func lockLabel(_ lock: TogetherWork.Lock) -> String {
        if (lock == .focus && !model.enabled(.focus)) || (lock == .booked && !model.enabled(.dispatch)) ||
            (lock == .visit && !model.enabled(.returnWindows)) || (lock == .archived && !model.enabled(.projects)) {
            return "Fixed"
        }
        return lock.rawValue
    }

    private func task(_ work: TogetherWork, detail: String) -> some View {
        Button {
            if work.canOpen, let task = model.item(WorkItem.self, id: work.id) { model.editTask(task) }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: work.title).lineLimit(2).fontWeight(.medium)
                Text(verbatim: detail).font(.caption).foregroundStyle(.mutedInk).lineLimit(1)
            }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!work.canOpen).help(work.title)
    }

    private var due: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Deadlines during the break").font(.headline)
            ForEach(span.due) { work in
                HStack {
                    task(work, detail: DaysText.time(work.day, work.minute))
                    if span.unresolvedDue.contains(where: { $0.id == work.id }) {
                        InfoTag("Check deadline", color: .amber, dense: true)
                    } else if (work.day ?? span.start) < span.start {
                        InfoTag("Finish before", color: .daysInk, dense: true)
                    }
                    if let day = work.deadline { Text(DaysText.date(day)).frame(width: 76, alignment: .trailing) }
                }
            }
        }.monospacedDigit().panel(padding: 14)
    }

    private var assumptions: some View {
        let context = board.schedule.context
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Search limits").font(.headline)
                Spacer()
                Button("Planner hours…") { hours(span.start) }.help("Review working-hour exceptions separately in Planner")
            }
            TagFlow {
                InfoTag("7 days each side", color: .daysInk)
                InfoTag(board.schedule.hours != nil ? "Weekly hours" :
                        Display.time(context.start) + " – " + Display.time(context.end), color: .mutedInk)
                InfoTag("\(context.gap) min gap", color: .mutedInk)
            }
            Text("Daymark tries nearby openings on your working days, then earlier slots. A missing match can mean a different order or a wider search is needed. Other untimed tasks still need scheduling. Your working hours stay unchanged.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.panel(padding: 14)
    }

    private func prepareHours() {
        do {
            let context = model.daysContext([board.plan])
            off(try TogetherService(model.db).reviewHours(board.plan, start: span.start, context: context))
        } catch {
            model.reload()
            model.report(error)
        }
    }

    private func prepare() {
        do {
            let value = try TogetherService(model.db).review(board.plan, start: span.start, context: model.daysContext([board.plan]))
            review(value)
        } catch {
            model.reload()
            model.report(error)
        }
    }
}

struct DaysReviewSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let review: TogetherService.Review
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Move work out of the break?").font(.title2.weight(.semibold))
            Text("Only these Daymark tasks will move. Leave, calendar events and working hours stay unchanged.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("Task").frame(maxWidth: .infinity, alignment: .leading)
                Text("Current").frame(width: 112, alignment: .trailing)
                Text("Proposed").frame(width: 112, alignment: .trailing)
            }.foregroundStyle(.mutedInk).font(.caption)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(review.moves.changes) { change in
                        Divider()
                        HStack {
                            Text(verbatim: change.before.title).lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading).help(change.before.title)
                            Text(DaysText.time(change.before.day, change.before.minute)).frame(width: 112, alignment: .trailing)
                            Text(DaysText.time(change.after.day, change.after.minute)).frame(width: 112, alignment: .trailing)
                                .foregroundStyle(.daysInk).fontWeight(.medium)
                        }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
                    }
                }
            }
            if let problem { Text(problem).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Text(review.moves.changes.count == 1 ? "1 task" : "\(review.moves.changes.count) tasks").foregroundStyle(.mutedInk)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Move tasks") { apply() }.keyboardShortcut(.defaultAction).disabled(problem != nil)
            }
        }.padding(20).frame(width: 536, height: min(406, 226 + CGFloat(review.moves.changes.count) * 42))
    }

    private func apply() {
        do {
            let context = model.daysContext([review.plan])
            try model.calendarConnection.check(review.moves.changes, allowConflicts: false)
            let receipt = try TogetherService(model.db).apply(review, context: context)
            model.reload()
            model.location.date = review.start
            dismiss()
            model.toast("Tasks moved") { [weak model] in
                guard let model else { return }
                let updated = model.daysContext([receipt.review.plan])
                model.write { db in try TogetherService(db).undo(receipt, context: updated) }
            }
        } catch {
            model.reload()
            problem = error.localizedDescription
        }
    }
}

struct DaysOffSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let review: TogetherService.HoursReview
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Mark days off in Planner?").font(.title2.weight(.semibold))
            Text("Only your Planner availability changes. Tasks, calendar events and leave requests stay untouched. Each date keeps its saved hours and breaks.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if review.plan.followsHours {
                Text("Your row follows Planner. These dates will count as free unless you marked an override.")
                    .foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(review.dates, id: \.self) { date in
                        let hours = review.original.hours(on: date)
                        let custom = review.original.exceptions.contains { $0.date == date }
                        Divider()
                        HStack {
                            Text(date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                            Spacer(minLength: 5)
                            InfoTag(custom ? "Override" : "Weekly", color: custom ? .amber : .mutedInk, dense: true)
                            Text(Display.time(hours.start) + " – " + Display.time(hours.end))
                                .frame(width: 108, alignment: .trailing)
                            Image(systemName: "arrow.right").foregroundStyle(.mutedInk)
                            Text("Off").fontWeight(.medium).foregroundStyle(.daysInk)
                        }.monospacedDigit()
                    }
                }
            }
            if let problem { Text(problem).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Text(review.dates.count == 1 ? "1 working day" : "\(review.dates.count) working days").foregroundStyle(.mutedInk)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Mark off") { apply() }.keyboardShortcut(.defaultAction).disabled(problem != nil)
            }
        }.padding(20).frame(width: 508, height: min(412, 232 + CGFloat(review.dates.count) * 36 + (review.plan.followsHours ? 40 : 0)))
    }

    private func apply() {
        do {
            let context = model.daysContext([review.plan])
            let receipt = try TogetherService(model.db).applyHours(review, context: context)
            model.reload()
            model.location.date = review.start
            dismiss()
            model.toast("Planner hours updated") { [weak model] in
                guard let model else { return }
                let updated = model.daysContext([receipt.review.plan])
                model.write { db in try TogetherService(db).undo(receipt, context: updated) }
            }
        } catch {
            model.reload()
            problem = error.localizedDescription
        }
    }
}
