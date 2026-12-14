import DaymarkCore
import SwiftUI

struct PlanBWidget: View {
    @EnvironmentObject private var model: Workspace
    var glance = false
    var list = false

    var body: some View {
        let shelf = PlanBShelf(model.items(PlanB.self), now: model.now)
        Group {
            if shelf.plans.isEmpty {
                empty
            } else if !list && shelf.next == nil && !glance {
                VStack(alignment: .leading, spacing: 10) {
                    Label("No pending decisions", systemImage: "calendar.badge.checkmark")
                        .font(.headline).foregroundStyle(.planBInk)
                    Text("Open a saved comparison to reuse its settings on another day.")
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Saved comparisons", action: all)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if list || shelf.next == nil {
                if glance {
                    GlanceLabel("Saved comparisons", value: shelf.plans.count.formatted(),
                                symbol: "calendar.badge.clock", color: .planBInk) { all() }
                } else {
                    saved(shelf.plans)
                }
            } else if let plan = shelf.next {
                if glance {
                    let date = plan.day.formatted(.dateTime.month(.abbreviated).day())
                    GlanceRecord(plan.title, detail: "\(date) at \(Display.time(plan.decision))",
                                 symbol: ModuleID.planB.symbol, color: .planBInk) { open(plan) }
                } else {
                    PlanBProjection(plan: plan) { result in
                        switch result {
                        case .failure:
                            VStack(alignment: .leading, spacing: 12) {
                                header(plan)
                                Text("Check the current tasks and openings before choosing a start.")
                                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                                Button("Review comparison") { open(plan) }
                            }
                        case .success(let report):
                            comparison(plan, report)
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func open(_ plan: PlanB, _ key: PlanBOption.Key? = nil) {
        model.go(.planB, id: plan.id, section: key.map(PageSection.planBOption) ?? .main)
    }

    private func all() { model.go(.planB, section: .planBList) }

    private var empty: some View {
        VStack(spacing: 8) {
            if !glance {
                EmptyPanel("An event might move", symbol: ModuleID.planB.symbol,
                           message: "Find work that can start before you know the exact time.")
            }
            if model.canSuggestTasks {
                Button("New comparison", systemImage: "plus") { model.go(.planB, section: .planBNew) }
                    .buttonStyle(.bordered).help("Compare two or three event times")
            } else {
                Button("Module settings") { model.go(.settings, section: .modules) }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func header(_ plan: PlanB) -> some View {
        Button { open(plan) } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(plan.title).font(.headline).lineLimit(1)
                HStack {
                    Text(plan.day, format: .dateTime.month(.abbreviated).day()).foregroundStyle(.mutedInk)
                    Spacer()
                    Text("Decide at \(Display.time(plan.decision))").monospacedDigit().foregroundStyle(.planBInk)
                }.font(.callout)
            }.frame(height: 42).contentShape(Rectangle())
        }.buttonStyle(.plain).help(plan.title)
    }

    private func comparison(_ plan: PlanB, _ report: PlanBReport) -> some View {
        GeometryReader { area in
            let wide = area.size.width >= 455
            VStack(alignment: .leading, spacing: 0) {
                header(plan)
                if !report.incomplete && !report.options.isEmpty {
                    HStack(spacing: 8) {
                        Text(plan.booked ? "Reserved" : "First action").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Start").frame(width: 46, alignment: .trailing)
                        if wide {
                            ForEach(report.known) { outcome in
                                Text(Display.time(outcome.event)).frame(width: 45)
                            }
                        }
                        Text("Fits").frame(width: 40, alignment: .trailing)
                    }.font(.callout).monospacedDigit().foregroundStyle(.mutedInk).frame(height: 30)
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(report.options) { option in
                                choice(option, plan, report, wide: wide)
                            }
                        }
                    }.frame(height: 88)
                } else {
                    Text(report.incomplete ? "Shorten the window or remove a task." : "Review the constraints for each possible event time.")
                        .foregroundStyle(.mutedInk).padding(.vertical, 10).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Divider()
                Button { open(plan) } label: {
                    HStack {
                        Text(plan.booked ? "Review reservation" : report.heading).lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }.foregroundStyle(.planBInk).frame(height: 32).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Open the comparison and all schedules")
            }.frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func choice(_ option: PlanBOption, _ plan: PlanB, _ report: PlanBReport, wide: Bool) -> some View {
        let name = option.prefix.first.flatMap { report.titles[$0.id] } ?? "Wait"
        let time = option.prefix.first.map { Display.time($0.start) } ?? "—"
        return Button { open(plan, option.id) } label: {
            HStack(spacing: 8) {
                Text(name).lineLimit(1).fontWeight(.medium).frame(maxWidth: .infinity, alignment: .leading)
                Text(time).frame(width: 46, alignment: .trailing)
                if wide {
                    ForEach(option.outcomes) { outcome in
                        Image(systemName: outcome.schedule == nil ? "xmark.circle" : "checkmark.circle.fill")
                            .foregroundStyle(outcome.schedule == nil ? Color.amber : .planBInk).frame(width: 45)
                    }
                }
                Text("\(option.count)/\(option.outcomes.count)").fontWeight(.semibold)
                    .foregroundStyle(option.shared ? Color.planBInk : .amber).frame(width: 40, alignment: .trailing)
            }.monospacedDigit().frame(height: 29).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Show complete schedules for \(name) \(time)")
            .accessibilityLabel("\(name) \(time)").accessibilityValue("\(option.count) of \(option.outcomes.count) outcomes")
    }

    private func saved(_ plans: [PlanB]) -> some View {
        VStack(spacing: 0) {
            ForEach(plans.prefix(3)) { plan in
                Button { open(plan) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: plan.confirmed != nil ? "checkmark.circle" : plan.booked ? "calendar" : "clock")
                            .foregroundStyle(.planBInk).frame(width: 18)
                            .accessibilityLabel(plan.confirmed != nil ? "Confirmed" : plan.booked ? "Reserved" : "Open")
                        VStack(alignment: .leading, spacing: 3) {
                            Text(plan.title).fontWeight(.medium).lineLimit(1)
                            Text(plan.day, format: .dateTime.month(.abbreviated).day()).font(.callout).foregroundStyle(.mutedInk)
                        }
                        Spacer(minLength: 0)
                        Text(Display.time(plan.decision)).monospacedDigit().frame(width: 47, alignment: .trailing)
                            .accessibilityLabel("Decision at \(Display.time(plan.decision))")
                    }.frame(height: 50).contentShape(Rectangle())
                }.buttonStyle(.plain).help(plan.title)
            }
            Spacer(minLength: 0)
            Divider()
            Button(action: all) {
                HStack {
                    Text("All comparisons")
                    Spacer()
                    Text(plans.count.formatted()).monospacedDigit()
                    Image(systemName: "chevron.right").font(.caption)
                }.foregroundStyle(.planBInk).frame(height: 32).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }.frame(maxHeight: .infinity, alignment: .top)
    }
}
