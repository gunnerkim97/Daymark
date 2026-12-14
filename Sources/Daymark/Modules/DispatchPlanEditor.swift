import DaymarkCore
import SwiftUI

enum ErrandTab: String, CaseIterable, Identifiable {
    case trip = "Trip", stops = "Stops", travel = "Travel times"
    var id: String { rawValue }
}

struct DispatchPlanEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let original: DispatchPlan?
    private let repeatingTrip: Bool
    private let priorDeadline: Int?
    @State private var plan: DispatchPlan
    @State private var tab: ErrandTab
    @State private var editing: ErrandStop?
    @State private var problem: String?
    @State private var removing: ErrandStop?
    @FocusState private var focused: Bool

    init(_ original: DispatchPlan?, day: Date, tab: ErrandTab = .trip, stop: UUID? = nil,
         draft: DispatchPlan? = nil, suggestedFinish: Int? = nil) {
        self.original = original
        self.repeatingTrip = draft != nil
        let planner = Planner()
        let first = (planner.minute(of: day) / 30 + 2) * 30
        let tomorrow = first >= 1260
        let date = tomorrow ? planner.addingDays(1, to: day) : day
        let defaults = DispatchPlan(title: "", day: date, origin: "", leave: tomorrow ? 540 : max(540, first), stops: [])
        var value = original ?? draft ?? defaults
        priorDeadline = suggestedFinish == nil ? nil : original?.due
        if let suggestedFinish { value.due = suggestedFinish }
        _plan = .init(initialValue: value)
        _tab = .init(initialValue: tab)
        _editing = .init(initialValue: stop.flatMap { original?.stop($0) })
    }

    var body: some View {
        ErrandSheet(title: repeatingTrip ? "Plan another day" : original == nil ? "New trip" : "Edit trip", error: problem) {
            VStack(spacing: 8) {
                Picker("Trip settings", selection: $tab) {
                    ForEach(ErrandTab.allCases) { item in Text(item.rawValue).tag(item) }
                }.labelsHidden().pickerStyle(.segmented).padding(.horizontal, 17).padding(.top, 12)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        switch tab {
                        case .trip: basics
                        case .stops: stops
                        case .travel: ErrandTravelEditor(plan: $plan)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 17).padding(.vertical, 4)
                }.id(tab)
            }
        } actions: {
            if tab == .trip, plan.stops.isEmpty {
                Button("Add stops", systemImage: "arrow.right") { advance() }
                    .buttonStyle(ErrandPrimary()).keyboardShortcut(.defaultAction)
            } else if tab == .stops, plan.stops.isEmpty {
                Button("Add stop", systemImage: "plus") { editing = ErrandStop(place: "") }
                    .buttonStyle(ErrandPrimary()).keyboardShortcut(.defaultAction)
            } else {
                if tab == .stops, plan.defaultTravel == nil, plan.travel.isEmpty {
                    Button("Set travel times") { tab = .travel }.keyboardShortcut(.defaultAction)
                }
                Button("Save trip") { save() }.buttonStyle(ErrandPrimary())
                    .keyboardShortcut(tab == .stops && plan.defaultTravel == nil && plan.travel.isEmpty
                                      ? KeyboardShortcut("s", modifiers: [.command]) : .defaultAction)
            }
        }
        .onAppear { focused = original == nil && !repeatingTrip }
        .onChange(of: tab) { problem = nil }
        .sheet(item: $editing) { stop in
            ErrandStopEditor(value: stop, plan: plan) { result in
                if let index = plan.stops.firstIndex(where: { $0.id == result.id }) { plan.stops[index] = result }
                else { plan.stops.append(result) }
                problem = nil
            }
        }
        .confirmationDialog("Remove this stop?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            presenting: removing) { stop in
            Button("Remove stop", role: .destructive) { plan.removeStop(stop.id) }
        } message: { stop in
            Text("Remove \(stop.place), its travel estimates and any order restrictions involving this stop from the draft. Linked tasks stay in Tasks.")
        }
    }

    private func advance() {
        guard !plan.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !plan.origin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            problem = "Enter a name and a departure place."
            return
        }
        tab = .stops
        editing = ErrandStop(place: "")
    }

    private func save() {
        do {
            let saved = try ErrandService(database: model.db).save(plan, replacing: original)
            model.reload()
            dismiss()
            model.go(.dispatch, id: saved.id)
        } catch { problem = error.localizedDescription }
    }

    private var basics: some View {
        Group {
            VStack(alignment: .leading, spacing: 11) {
                field("Trip name", prompt: "Gallery delivery", text: $plan.title).focused($focused)
                HStack(spacing: 8) {
                    Text("Departure").frame(width: 85, alignment: .leading)
                    DatePicker("Trip date", selection: $plan.day, displayedComponents: .date)
                        .labelsHidden().datePickerStyle(.field).fixedSize()
                    ErrandClockField("Departure time", $plan.leave)
                    Spacer(minLength: 0)
                }
                field("Start at", prompt: "Studio", text: $plan.origin)
                HStack {
                    Toggle("Return to the start", isOn: Binding(
                        get: { plan.destination == nil }, set: { plan.destination = $0 ? nil : "" }))
                    Spacer()
                    Toggle("Finish by", isOn: Binding(get: { plan.due != nil }, set: {
                        plan.due = $0 ? min(1440, plan.leave + 180) : nil
                    }))
                    if plan.due != nil {
                        ErrandClockField("Finish by", Binding(get: { plan.due ?? 0 }, set: { plan.due = $0 }), end: true)
                    }
                }
                if plan.destination != nil {
                    field("End at", prompt: "Editor’s office", text: Binding(
                        get: { plan.destination ?? "" }, set: { plan.destination = $0 }))
                }
            }.panel(padding: 13)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Toggle("Limit total waiting", isOn: Binding(get: { plan.waitLimit != nil }, set: {
                        plan.waitLimit = $0 ? 30 : nil
                    }))
                    Spacer()
                    if plan.waitLimit != nil {
                        ErrandMinutes("Total waiting", Binding(
                            get: { plan.waitLimit ?? 0 }, set: { plan.waitLimit = $0 }), 0...1440)
                    }
                }.frame(minHeight: 23)
                if model.enabled(.planner), model.weeklyHours != nil {
                    Toggle("Stay inside working hours and respect breaks", isOn: $plan.useWorkHours)
                }
                if let priorDeadline {
                    Text("Your saved deadline is \(Display.time(priorDeadline)). Check the proposed change. Saving the draft does not reserve any time in Planner.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                } else if repeatingTrip {
                    Text("Check the new date, opening hours and estimates. Task links, visits, reservations and tool sharing stay with the original trip.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Travel times come from you. Add estimates on the Travel times tab. Places stay in the local workspace.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }
            }.panel(padding: 13)
        }
    }

    private func field(_ name: String, prompt: String, text: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(name).frame(width: 85, alignment: .leading)
            TextField(name, text: text, prompt: Text(prompt)).labelsHidden().textFieldStyle(.roundedBorder)
        }
    }

    @ViewBuilder private var stops: some View {
        if plan.stops.isEmpty {
            EmptyPanel("Where do you need to go?", symbol: "mappin.and.ellipse",
                       message: "Add up to six stops. Set a time window for each visit and choose which ones can be skipped.")
                .frame(height: 190)
        } else {
            HStack {
                Text("\(plan.stops.count) of 6 stops").font(.headline).monospacedDigit()
                Spacer()
                Button("Add stop", systemImage: "plus") { editing = ErrandStop(place: "") }
                    .disabled(plan.stops.count == DispatchPlan.maximumStops)
            }
            VStack(spacing: 10) {
                ForEach(plan.stops) { stop in
                    if stop.id != plan.stops.first?.id { Divider() }
                    HStack(spacing: 11) {
                        Button { editing = stop } label: {
                            HStack(spacing: 11) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(stop.place).fontWeight(.semibold).lineLimit(1)
                                    TagFlow {
                                        ForEach(stop.windows.indices, id: \.self) { index in
                                            InfoTag(stop.windows[index].dispatchHours, color: .dispatchInk, dense: true)
                                        }
                                        if stop.optional { InfoTag("Optional", color: .mutedInk, dense: true) }
                                        if stop.taskID != nil { InfoTag("Task", symbol: "link", color: .iris, dense: true) }
                                    }
                                    if let prior = stop.after.flatMap(plan.stop) {
                                        Text("After \(prior.place)").font(.callout).foregroundStyle(.mutedInk).lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                                Text("\(stop.service) min").monospacedDigit().frame(width: 72, alignment: .trailing)
                                Image(systemName: "chevron.right").foregroundStyle(.mutedInk).font(.caption)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Edit \(stop.place)")
                        IconButton("Remove \(stop.place)", "minus.circle") { removing = stop }
                    }
                }
            }.panel(padding: 13)
            Text("Set required order inside a stop. Dispatch checks every permitted order.")
                .font(.callout).foregroundStyle(.mutedInk)
        }
    }
}

struct ErrandTravelEditor: View {
    @Binding var plan: DispatchPlan
    @State private var source: UUID?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Toggle("Default for each leg", isOn: Binding(
                    get: { plan.defaultTravel != nil }, set: { plan.defaultTravel = $0 ? 15 : nil }))
                Spacer()
                if plan.defaultTravel != nil {
                    ErrandMinutes("Default travel time", Binding(
                        get: { plan.defaultTravel ?? 0 }, set: { plan.defaultTravel = $0 }))
                }
            }
            Text("Override a single direction below. Without a default, only routes with every leg entered can be checked.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.panel(padding: 13)
        if !plan.stops.isEmpty {
            VStack(alignment: .leading, spacing: 11) {
                Picker("Travel from", selection: $source) {
                    Text("Start at \(plan.origin)").tag(UUID?.none)
                    ForEach(plan.stops) { item in Text(item.place).tag(Optional(item.id)) }
                }.lineLimit(1)
                Divider()
                ForEach(plan.stops.filter { $0.id != source }) { row in
                    leg(to: row.id, name: row.place)
                }
                if source != nil { leg(to: nil, name: "Finish at \(plan.finish)") }
            }.panel(padding: 13)
        }
    }

    private func leg(to id: UUID?, name: String) -> some View {
        let estimate = plan.travel.first { $0.from == source && $0.to == id }
        return HStack(spacing: 9) {
            Image(systemName: "arrow.right").foregroundStyle(.mutedInk)
            Text(name).lineLimit(1).help(name)
            Spacer(minLength: 4)
            if let estimate {
                ErrandMinutes("Travel to \(name)", Binding(get: {
                    plan.travel.first { $0.from == source && $0.to == id }?.minutes ?? estimate.minutes
                }, set: { plan.setEstimate(from: source, to: id, minutes: $0) }))
                IconButton("Remove estimate for \(name)", "minus.circle") {
                    plan.setEstimate(from: source, to: id, minutes: nil)
                }
            } else {
                if let base = plan.defaultTravel {
                    Text("Default \(base) min").font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                } else { InfoTag("Missing", color: .amber, dense: true) }
                IconButton("Set travel time to \(name)", "plus.circle") {
                    plan.setEstimate(from: source, to: id, minutes: plan.defaultTravel ?? 15)
                }
            }
        }.frame(minHeight: 28)
    }
}
