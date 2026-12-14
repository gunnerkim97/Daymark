import DaymarkCore
import SwiftUI

struct PlanBDetail: View {
    @EnvironmentObject private var model: Workspace
    let plan: PlanB
    let present: (PlanBPanel) -> Void
    @State private var expanded = false
    @State private var choosing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ModuleToolbar {
                Button("Comparisons", systemImage: "chevron.left") { model.go(.planB, section: .planBList) }
                    .help("All saved comparisons")
                Spacer(minLength: 0)
                if model.enabled(.planner) {
                    Button("Planner", systemImage: "calendar") { model.go(.planner, date: plan.day) }
                        .help("Open this day in Planner")
                }
                if model.canSuggestTasks {
                    if plan.booked {
                        Button("Release…") { present(.release(plan)) }.help("Review the latest reservation before releasing it")
                    } else {
                        Button("Edit", systemImage: "pencil") { present(.editor(plan, draft: plan)) }
                            .keyboardShortcut("e", modifiers: [.command])
                    }
                }
                if model.canSuggestTasks {
                    IconButton("Copy for another day", "doc.on.doc") {
                        let planner = Planner()
                        let day = max(planner.addingDays(1, to: model.now), planner.addingDays(7, to: plan.day))
                        present(.editor(nil, draft: plan.copy(on: day)))
                    }
                }
                IconButton("Remove comparison", "trash") { present(.remove(plan)) }
            }
            PageScroll {
                VStack(alignment: .leading, spacing: 13) {
                    header
                    if plan.followUpDue(now: model.now) { followUp }
                    PlanBProjection(plan: plan) { result in
                        switch result {
                        case let .failure(issue): errorCard(issue.message)
                        case let .success(report): comparison(report)
                        }
                    }.frame(minHeight: 90)
                }
            }
        }
        .onChange(of: plan.day, initial: true) {
            if model.canSuggestTasks { model.calendarConnection.load(around: plan.day) }
        }
        .onChange(of: plan.revision) {
            expanded = false
            choosing = false
            if case .planBOption = model.location.section { model.location.section = .main }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Text(plan.title).font(.system(size: 20, weight: .semibold)).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true).help(plan.title)
                TagFlow(gap: 8) {
                    Text(plan.day, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
                        .font(.callout).foregroundStyle(.mutedInk)
                    InfoTag("\(plan.eventDuration) min event", color: .iris, dense: true)
                    if plan.booked { InfoTag(plan.confirmed == nil ? "Reserved" : "Confirmed", color: .planBInk, dense: true) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 3) {
                Text(plan.confirmed == nil ? "Decision" : "Event starts").font(.callout).foregroundStyle(.mutedInk)
                Text(Display.time(plan.confirmed ?? plan.decision))
                    .font(.system(size: 22, weight: .semibold)).monospacedDigit().foregroundStyle(.planBInk)
            }.fixedSize()
        }.padding(.vertical, 3)
    }

    private var followUp: some View {
        VStack(alignment: .leading, spacing: 9) {
            InfoTag("One week later", symbol: "calendar", color: .planBInk)
            Text("Did you start the shared work before you knew the event time?")
                .font(.headline).fixedSize(horizontal: false, vertical: true)
            Text("Your answer stays with this comparison.").font(.callout).foregroundStyle(.mutedInk)
            HStack {
                Button("Yes, I started") { answer(.started) }
                Button("I waited") { answer(.waited) }
                Spacer(minLength: 0)
                Button("Dismiss") { answer(.skipped) }
            }
        }.panel()
    }

    private func answer(_ response: PlanB.Reflection) {
        model.write { try PlanBService(database: $0).reflect(plan, response: response) }
    }

    private func errorCard(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Label(text, systemImage: "exclamationmark.circle")
                .foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if !model.canSuggestTasks {
                Button("Settings") { model.go(.settings, section: .modules) }
            } else {
                Button("Refresh") {
                    model.reload()
                    model.calendarConnection.load(around: plan.day)
                }
            }
        }.panel()
    }

    private func selected(_ report: PlanBReport) -> PlanBOption? {
        if case .planBOption(let key) = model.location.section {
            return report.options.first { $0.id == key }
        }
        return report.options.first
    }

    @ViewBuilder private func comparison(_ report: PlanBReport) -> some View {
        let option = selected(report)
        if report.incomplete {
            errorCard("Search incomplete. Try a shorter window or fewer tasks. Nothing can be reserved from this result.")
        } else if plan.confirmed != nil {
            PlanBChart(plan: plan, names: report.titles, prefix: plan.reserved.map(\.slot), outcomes: report.known).panel()
            PlanBDetails(plan: plan, names: report.titles, outcomes: report.known, prefix: plan.reserved.map(\.slot))
        } else {
            if !plan.booked {
                PlanBChoices(report: report, selection: option?.id, expanded: $expanded) { key in
                    model.location.section = .planBOption(key)
                }
                if !report.options.contains(where: \.shared) { repairs(report) }
            }
            if let option {
                VStack(alignment: .leading, spacing: 15) {
                    PlanBChart(plan: plan, names: report.titles, prefix: option.prefix, outcomes: option.outcomes)
                    actions(option, report)
                }.panel()
                PlanBDetails(plan: plan, names: report.titles, outcomes: option.outcomes, prefix: option.prefix)
            } else if case .planBOption = model.location.section {
                HStack {
                    Text("That start is no longer available.").foregroundStyle(.amber)
                    Spacer()
                    Button("Show current plan") { model.location.section = .main }
                }.panel()
            } else {
                PlanBDetails(plan: plan, names: report.titles, outcomes: report.known, prefix: [])
            }
            confirmation(report)
        }
        if !report.incomplete { constraints(report) }
    }

    @ViewBuilder private func actions(_ option: PlanBOption, _ report: PlanBReport) -> some View {
        if plan.booked {
            Label("The shared work is in Planner. Confirm one time below when you know it.", systemImage: "checkmark.circle")
                .font(.callout).foregroundStyle(.planBInk).fixedSize(horizontal: false, vertical: true)
        } else if option.shared, let first = option.prefix.first {
            let title = report.titles[first.id] ?? "task"
            let label = option.prefix.count == 1 && title.count < 26 ? "Reserve \(title)…" : "Reserve shared work…"
            HStack(spacing: 12) {
                Text(option.prefix.count == 1 ? "Only the first task enters Planner." :
                        "Only the \(option.prefix.count) shared tasks enter Planner.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(label, systemImage: "calendar.badge.plus") { present(.review(plan, .reserve(option))) }
                    .buttonStyle(PlanBPrimary())
                    .keyboardShortcut(.defaultAction).help("Review exact times before reserving work")
            }
        } else if option.shared {
            Label("Wait until \(Display.time(plan.decision)). All tasks can still fit afterward.", systemImage: "clock")
                .foregroundStyle(.planBInk).fixedSize(horizontal: false, vertical: true)
        } else {
            let message = report.options.contains(where: \.shared)
                ? "This choice leaves an outcome unfinished. Pick a shared start or confirm the event time first."
                : "Change a task limit or confirm the event time before booking."
            Label(message, systemImage: "exclamationmark.circle")
                .font(.callout).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func repairs(_ report: PlanBReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(report.known.allSatisfy { $0.schedule != nil }
                 ? "Each time works on its own. The tasks before the decision would have to differ."
                 : "One or more event times leave too little room. Check the openings and finish times.")
                .fixedSize(horizontal: false, vertical: true)
            TagFlow(gap: 8) {
                if plan.start > 0 && plan.decision > plan.start {
                    Button("Try deciding at \(Display.time(max(0, plan.start - 15)))") {
                        var draft = plan
                        draft.decision = max(0, plan.start - 15)
                        present(.editor(plan, draft: draft))
                    }.help("Review an earlier decision without changing the saved comparison")
                }
                if let index = plan.jobs.firstIndex(where: { !$0.excluded.isEmpty }),
                   let time = plan.jobs[index].excluded.sorted().first {
                    let job = plan.jobs[index]
                    let name = report.titles[job.id] ?? "task"
                    let label = "Try restoring \(Display.time(time))"
                    Button(name.count <= 20 ? "\(label) for \(name)" : label) {
                        var draft = plan
                        draft.jobs[index].excluded.remove(time)
                        present(.editor(plan, draft: draft, task: job.id))
                    }.lineLimit(1).help("Review \(name) with the excluded start restored")
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 14)
    }

    private func confirmation(_ report: PlanBReport) -> some View {
        DisclosureGroup(isExpanded: $choosing) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Choose the confirmed event time. Review the remaining work against current availability before saving it.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                ForEach(report.known) { outcome in
                    Divider()
                    HStack(spacing: 12) {
                        Text(Display.time(outcome.event)).fontWeight(.semibold).monospacedDigit()
                            .foregroundStyle(.iris).frame(width: 48, alignment: .leading)
                        if let schedule = outcome.schedule {
                            let remaining = schedule.dropFirst(plan.reserved.count)
                            VStack(alignment: .leading, spacing: 5) {
                                if remaining.isEmpty { Text("All tasks reserved").foregroundStyle(.mutedInk) }
                                ForEach(remaining) { slot in
                                    HStack {
                                        Text(report.titles[slot.id] ?? "Task").lineLimit(1)
                                        Spacer()
                                        Text(Display.time(slot.start)).monospacedDigit()
                                    }
                                }
                            }
                            Spacer(minLength: 0)
                            Button("Review…") { present(.review(plan, .confirm(outcome))) }
                                .accessibilityLabel("Review confirmed event at \(Display.time(outcome.event))")
                        } else {
                            Text(outcome.reason ?? "No complete schedule").foregroundStyle(.amber)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                        }
                    }
                }
            }.padding(.top, 10)
        } label: {
            Label("I know the event time", systemImage: "calendar.badge.checkmark")
                .font(.headline).foregroundStyle(.planBInk)
        }.panel()
    }

    private func constraints(_ report: PlanBReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Task limits").font(.headline)
                Spacer()
                Text("Estimate").frame(width: 78, alignment: .trailing)
                Text("Finish by").frame(width: 68, alignment: .trailing)
            }
            ForEach(plan.jobs) { job in
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(report.titles[job.id] ?? "Task").fixedSize(horizontal: false, vertical: true)
                        if !job.excluded.isEmpty {
                            TagFlow {
                                ForEach(job.excluded.sorted(), id: \.self) { time in
                                    InfoTag("Skip \(Display.time(time))", color: .amber, dense: true)
                                }
                            }
                        }
                    }
                    Spacer()
                    Text("\(job.minutes) min").frame(width: 78, alignment: .trailing)
                    Text(Display.time(job.finishBy)).frame(width: 68, alignment: .trailing)
                }.monospacedDigit()
            }
            Divider()
            TagFlow {
                InfoTag("\(Display.time(plan.start))–\(Display.time(plan.end))", symbol: "clock", color: .mutedInk)
                InfoTag("Planner", symbol: "checkmark", color: .planBInk)
                if model.weeklyHours != nil { InfoTag("Work hours", symbol: "checkmark", color: .planBInk) }
                if model.calendarConnection.enabled && !model.calendarConnection.chosen.isEmpty {
                    InfoTag("Calendar busy times", symbol: "checkmark", color: .planBInk)
                }
                if plan.gap > 0 { InfoTag("\(plan.gap) min buffer", color: .mutedInk) }
                ForEach(plan.busy) { block in
                    InfoTag("Busy \(Display.time(block.start))–\(Display.time(block.end))", color: .mutedInk)
                }
            }
        }.panel()
    }
}
