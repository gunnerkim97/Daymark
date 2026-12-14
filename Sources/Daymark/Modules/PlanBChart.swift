import DaymarkCore
import SwiftUI

struct PlanBChoices: View {
    let report: PlanBReport
    let selection: PlanBOption.Key?
    @Binding var expanded: Bool
    let select: (PlanBOption.Key) -> Void

    private var shown: [PlanBOption] {
        guard !expanded, report.options.count > 4 else { return report.options }
        var result = Array(report.options.prefix(4))
        if let selected = report.options.first(where: { $0.id == selection }), !result.contains(selected) {
            result[3] = selected
        }
        return result
    }

    var body: some View {
        let events = report.known.map(\.event)
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                let common = report.options.contains(where: \.shared)
                Label(report.heading, systemImage: common ? "checkmark.circle.fill" : "arrow.triangle.branch")
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(common ? Color.planBInk : .amber)
                Spacer()
                if report.options.count > 4 {
                    Button(expanded ? "Show fewer" : "All \(report.options.count) starts") { expanded.toggle() }
                }
            }
            if !shown.isEmpty {
                HStack(spacing: 6) {
                    Text("First action").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Start").frame(width: 46, alignment: .trailing)
                    ForEach(events, id: \.self) { time in
                        Text(Display.time(time)).frame(width: 48).accessibilityLabel("If the event starts at \(Display.time(time))")
                    }
                    Text("Fits").frame(width: 42, alignment: .trailing)
                }.padding(.horizontal, 10).font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                LazyVStack(spacing: 2) {
                    ForEach(shown) { option in
                        let name = option.prefix.first.flatMap { report.titles[$0.id] } ?? "Wait for decision"
                        let active = selection == option.id
                        Button { select(option.id) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: active ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(active ? Color.planBInk : .mutedInk).frame(width: 16)
                                Text(name).fontWeight(active ? .semibold : .regular).lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if option.prefix.count > 1 {
                                    Text("+\(option.prefix.count - 1)").font(.caption).foregroundStyle(.mutedInk)
                                        .help("Other tasks that must start before the decision")
                                }
                                Text(option.prefix.first.map { Display.time($0.start) } ?? "—")
                                    .frame(width: 46, alignment: .trailing)
                                ForEach(option.outcomes) { outcome in
                                    Image(systemName: outcome.schedule == nil ? "xmark.circle" : "checkmark.circle.fill")
                                        .foregroundStyle(outcome.schedule == nil ? Color.amber : .planBInk)
                                        .frame(width: 48)
                                        .help(outcome.reason ?? "Every task fits at \(Display.time(outcome.event))")
                                }
                                Text("\(option.count)/\(events.count)").fontWeight(.semibold)
                                    .frame(width: 42, alignment: .trailing)
                            }.monospacedDigit().padding(.horizontal, 10).frame(height: 35)
                                .background(active ? Color.planBInk.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityLabel("\(name) \(option.prefix.first.map { Display.time($0.start) } ?? "")")
                            .accessibilityValue("\(option.count) of \(events.count) outcomes")
                            .accessibilityAddTraits(active ? .isSelected : [])
                            .help("Show complete schedules for \(name)")
                        if report.diverges {
                            ForEach(option.outcomes.filter { $0.schedule == nil }) { outcome in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    InfoTag("If \(Display.time(outcome.event))", color: .amber, dense: true)
                                        .monospacedDigit().fixedSize()
                                    Text(outcome.reason ?? "Blocked").fixedSize(horizontal: false, vertical: true)
                                }.font(.callout).foregroundStyle(.amber)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.leading, 31).padding(.bottom, 5)
                            }
                        }
                    }
                }
            }
        }.panel(padding: 15)
    }
}

struct PlanBChart: View {
    let plan: PlanB
    let names: [UUID: String]
    let prefix: [PlanB.Slot]
    let outcomes: [PlanBOutcome]
    @State private var inspecting: PlanBOutcome?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(plan.confirmed != nil ? "Booked work" : "Possible schedules").font(.headline)
                Spacer()
                Label("Decide at \(Display.time(plan.decision))", systemImage: "arrow.triangle.branch")
                    .font(.callout.weight(.medium)).foregroundStyle(.amber).monospacedDigit()
            }
            TagFlow {
                if !prefix.isEmpty {
                    legend(outcomes.contains(where: { $0.schedule == nil }) ? "Chosen start" : "Shared work", .planBInk)
                }
                legend("Event", .iris)
                legend("Other tasks", .brand)
                if !plan.busy.isEmpty { legend("Busy", .mutedInk) }
            }
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .trailing, spacing: 8) {
                    ForEach(outcomes) { outcome in
                        Text("\(outcomes.count > 1 ? "If " : "")\(Display.time(outcome.event))")
                            .font(.callout.weight(.semibold)).monospacedDigit().frame(height: 37)
                    }
                }.frame(width: 61, alignment: .trailing)
                VStack(spacing: 5) {
                    GeometryReader { area in
                        let scale = area.size.width / CGFloat(max(1, plan.end - plan.start))
                        ZStack(alignment: .topLeading) {
                            VStack(spacing: 8) {
                                ForEach(outcomes) { outcome in
                                    Button { inspecting = outcome } label: {
                                        lane(outcome, scale: scale).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                        .help("Inspect the schedule if the event starts at \(Display.time(outcome.event))")
                                        .accessibilityLabel("Schedule with event at \(Display.time(outcome.event))")
                                        .accessibilityValue(outcome.reason ?? "All tasks fit")
                                }
                            }
                            if plan.decision >= plan.start {
                                Path { path in
                                    let x = CGFloat(plan.decision - plan.start) * scale
                                    path.move(to: .init(x: x, y: -3))
                                    path.addLine(to: .init(x: x, y: area.size.height + 3))
                                }.stroke(Color.amber, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])).allowsHitTesting(false)
                            }
                        }
                    }.frame(height: CGFloat(outcomes.count * 45 - 8))
                    HStack {
                        Text(Display.time(plan.start))
                        Spacer()
                        Text(Display.time(plan.end))
                    }.monospacedDigit().font(.caption).foregroundStyle(.mutedInk)
                }
            }
        }
        .sheet(item: $inspecting) { outcome in
            VStack(spacing: 13) {
                HStack {
                    Text(plan.title).font(.headline).lineLimit(2)
                    Spacer()
                    Text(plan.day, format: .dateTime.month(.abbreviated).day().year()).foregroundStyle(.mutedInk)
                }
                ScrollView {
                    PlanBDetails(plan: plan, names: names, outcomes: [outcome], prefix: prefix)
                }
                HStack {
                    Label("Event \(Display.time(outcome.event))–\(Display.time(outcome.event + plan.eventDuration))",
                          systemImage: "clock").foregroundStyle(.iris).monospacedDigit()
                    Spacer()
                    Button("Done") { inspecting = nil }.keyboardShortcut(.defaultAction)
                }
            }.padding(18).frame(width: 490, height: 405).background(.canvas)
        }
    }

    private func legend(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
            Text(title).font(.callout).foregroundStyle(.mutedInk)
        }.padding(.trailing, 5)
    }

    private func lane(_ outcome: PlanBOutcome, scale: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 7).fill(.wash).frame(height: 37)
            ForEach(plan.busy) { block in
                segment("Busy", block.start, block.end, .mutedInk, scale)
            }
            segment("Event", outcome.event, outcome.event + plan.eventDuration, .iris, scale)
            ForEach(outcome.schedule ?? prefix) { slot in
                let shared = prefix.contains(slot)
                segment(names[slot.id] ?? "Task", slot.start, slot.end, shared ? .planBInk : .brand, scale)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).clipped()
    }

    @ViewBuilder private func segment(_ label: String, _ start: Int, _ end: Int, _ color: Color, _ scale: CGFloat) -> some View {
        let lower = max(plan.start, start)
        let upper = min(plan.end, end)
        if upper > lower {
            let width = max(1, CGFloat(upper - lower) * scale - 2)
            // Keep text off the vertical decision marker, including work
            // that starts before the decision and continues beyond it.
            let crosses = lower < plan.decision && plan.decision < upper
            let split = CGFloat(plan.decision - lower) * scale
            let labelWidth = crosses ? max(split, width - split) : width
            let shift = !crosses ? 0 : split >= width / 2 ? (split - width) / 2 : split / 2
            RoundedRectangle(cornerRadius: 6)
                .fill(color.opacity(0.16))
                .overlay(alignment: .leading) { Capsule().fill(color).frame(width: min(3, width), height: 23) }
                .overlay {
                    if labelWidth >= 46 {
                        Text(label).font(.callout.weight(.semibold)).lineLimit(1).foregroundStyle(.ink)
                            .frame(width: labelWidth - 12).offset(x: shift)
                    }
                }
                .frame(width: width, height: 35)
                .offset(x: CGFloat(lower - plan.start) * scale + 1)
                .help("\(label) from \(Display.time(start)) to \(Display.time(end))")
        }
    }
}

struct PlanBDetails: View {
    let plan: PlanB
    let names: [UUID: String]
    let outcomes: [PlanBOutcome]
    let prefix: [PlanB.Slot]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !prefix.isEmpty {
                Label(plan.booked ? "Reserved work" : "Before the decision", systemImage: "arrow.triangle.branch")
                    .font(.headline).foregroundStyle(.planBInk)
                ForEach(prefix) { row($0) }
            }
            ForEach(outcomes) { outcome in
                if outcome.id != outcomes.first?.id || !prefix.isEmpty { Divider() }
                HStack {
                    Text(plan.confirmed == nil ? "If the event starts at \(Display.time(outcome.event))" :
                            "Event at \(Display.time(outcome.event))").font(.headline).monospacedDigit()
                    Spacer()
                    if outcome.schedule == nil {
                        InfoTag("Blocked", symbol: "xmark", color: .amber, dense: true)
                    } else if plan.confirmed == nil {
                        InfoTag("Fits", symbol: "checkmark", color: .planBInk, dense: true)
                    }
                }
                if let schedule = outcome.schedule {
                    if schedule.count == prefix.count {
                        Text("All tasks are covered.").foregroundStyle(.mutedInk)
                    }
                    ForEach(schedule.dropFirst(prefix.count)) { row($0) }
                } else {
                    Text(outcome.reason ?? "No complete schedule.")
                        .foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
                }
            }
        }.panel()
    }

    private func row(_ slot: PlanB.Slot) -> some View {
        HStack(spacing: 12) {
            Text(names[slot.id] ?? "Task").fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Text("\(Display.time(slot.start))–\(Display.time(slot.end))")
                .frame(width: 98, alignment: .trailing)
            Text("\(slot.end - slot.start) min").foregroundStyle(.mutedInk).frame(width: 63, alignment: .trailing)
        }.monospacedDigit().accessibilityElement(children: .combine)
    }
}
