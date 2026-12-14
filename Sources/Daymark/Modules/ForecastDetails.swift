import SwiftUI
import DaymarkCore

struct ForecastDay: View {
    @EnvironmentObject private var model: Workspace
    let day: WorkloadForecast.Day
    let report: WorkloadForecast
    let choose: (Date, Int) -> Void
    @State private var shown = 4
    @State private var slots = false

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 8) {
                Text(day.id, format: .dateTime.weekday(.wide).month(.abbreviated).day()).font(.title3.bold())
                Spacer(minLength: 0)
                if model.enabled(.planner) {
                    Button("Planner", systemImage: "calendar") { model.go(.planner, date: day.id) }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                let overview = day.initial.off ? "Day off" : day.initial.ended ? "Workday ended" :
                    day.available == 0 ? "Fully booked" : "\(Display.minutes(day.available)) open"
                Text(overview).font(.system(size: 19, weight: .semibold)).foregroundStyle(.tide)
                if day.longest > 0 {
                    let minute = day.projected.firstOpening(duration: day.longest) ?? 0
                    HStack {
                        Text("Longest slot").foregroundStyle(.mutedInk)
                        Text("\(Display.time(minute)) – \(Display.time(minute + day.longest))").monospacedDigit()
                        Spacer(minLength: 0)
                        Button("Try it") { choose(day.id, day.longest) }
                            .help("Try this duration through the selected day")
                    }.font(.callout)
                }
                if !day.projected.slots.isEmpty {
                    DisclosureGroup("See all openings", isExpanded: $slots) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(day.projected.slots, id: \.lowerBound) { window in
                                HStack {
                                    Text("\(Display.time(window.lowerBound)) – \(Display.time(window.upperBound))")
                                        .monospacedDigit()
                                    Spacer()
                                    Text(Display.minutes(window.count)).foregroundStyle(.mutedInk)
                                }
                            }
                            Text("Trial tasks start at the next quarter hour. A gap can include extra minutes.")
                                .font(.caption).foregroundStyle(.mutedInk)
                        }.padding(.top, 7)
                    }.font(.callout)
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(.tide.opacity(0.065), in: RoundedRectangle(cornerRadius: 12))
            let count = day.schedule.blocks.count + day.proposals.count
            if count == 0 {
                Label("No blocks or projected tasks", systemImage: "calendar").foregroundStyle(.mutedInk)
            } else {
                let booked = day.schedule.blocks.map { $0.item }
                let forecast = day.proposals.map { $0.after }
                let proposed = Set(day.proposals.map(\.id))
                let elapsed = Set(day.schedule.blocks.filter { row in
                    Calendar.current.isDate(day.id, inSameDayAs: report.request.now) && row.end <= Planner().minute(of: report.request.now)
                }.map(\.id))
                let times = Dictionary(uniqueKeysWithValues: day.schedule.blocks.map { ($0.id, $0.start) })
                let rows = (booked + forecast).sorted { (times[$0.id] ?? $0.minute ?? 0) < (times[$1.id] ?? $1.minute ?? 0) }
                VStack(alignment: .leading, spacing: 10) {
                    Text("What takes time").font(.headline)
                    ForEach(rows.prefix(shown)) { item in
                        let tentative = proposed.contains(item.id)
                        let external = CalendarBusySpan.isBlock(item.id)
                        let time = times[item.id] ?? item.minute ?? 0
                        Button {
                            if !external, model.enabled(.tasks), let value = model.item(WorkItem.self, id: item.id) { model.editTask(value) }
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Text(Display.time(time)).monospacedDigit().foregroundStyle(.mutedInk)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.title).lineLimit(2).multilineTextAlignment(.leading)
                                    HStack(spacing: 6) {
                                        InfoTag(tentative ? "Projected" : elapsed.contains(item.id) ? "Earlier" : external ? "Calendar" : "Booked",
                                                color: tentative ? .iris : .mutedInk, dense: true)
                                        Text(Display.minutes(item.duration)).foregroundStyle(.mutedInk).font(.callout)
                                    }
                                }
                                Spacer(minLength: 0)
                                if !external && model.enabled(.tasks) {
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(item.title).disabled(external || !model.enabled(.tasks))
                    }
                    if rows.count > shown { Button("Show more") { shown += 15 } }
                }
            }
            if !day.proposals.isEmpty {
                Text("Projected starts are suggestions. Your schedule is unchanged.")
                    .font(.callout).foregroundStyle(.mutedInk)
            }
            if !day.schedule.due.isEmpty {
                Divider()
                Text("Due this day").font(.headline)
                ForEach(day.schedule.due.prefix(shown)) { task in
                    Button {
                        if model.enabled(.tasks), let current = model.item(WorkItem.self, id: task.id) { model.editTask(current) }
                    } label: {
                        Label(task.title, systemImage: "flag").lineLimit(2).multilineTextAlignment(.leading)
                    }.buttonStyle(.plain).foregroundStyle(.amber).disabled(!model.enabled(.tasks))
                }
                if day.schedule.due.count > shown { Button("More deadlines") { shown += 15 } }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ForecastConcerns: View {
    @EnvironmentObject private var model: Workspace
    let values: [WorkloadForecast.Concern]
    @State private var filter: WorkloadForecast.Concern.Kind?
    @State private var shown = 8
    var body: some View {
        let rows = values.filter { filter == nil || $0.kind == filter }
        VStack(alignment: .leading, spacing: 13) {
            if values.isEmpty {
                Label("No timing issues found", systemImage: "checkmark.circle").foregroundStyle(.good).font(.headline)
                Text("Open work with a day or deadline fits this projection.").foregroundStyle(.mutedInk)
            } else {
                let kinds = Set(values.map(\.kind))
                HStack {
                    Text("\(rows.count) of \(values.count)").font(.headline).monospacedDigit()
                    Spacer()
                    Picker("Issue", selection: $filter) {
                        Text("All issues").tag(nil as WorkloadForecast.Concern.Kind?)
                        ForEach(WorkloadForecast.Concern.Kind.allCases.filter(kinds.contains), id: \.self) { kind in
                            Text(kind.label).tag(Optional(kind))
                        }
                    }.labelsHidden().frame(width: 134)
                }
                if rows.isEmpty { Button("Clear filter") { filter = nil } }
                ForEach(rows.prefix(shown)) { row in
                    Button {
                        guard model.enabled(.tasks), let current = model.item(WorkItem.self, id: row.id) else { return }
                        model.editTask(current)
                    } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                InfoTag(row.kind.label, color: row.kind == .late ? .coral : .amber, dense: true)
                                if let due = row.task.deadline {
                                    Text("Due \(due.formatted(.dateTime.month(.abbreviated).day()))").font(.callout).foregroundStyle(.mutedInk)
                                }
                                Spacer(minLength: 0)
                                Text(Display.minutes(row.task.duration)).font(.callout).monospacedDigit()
                            }
                            Text(row.task.title).fontWeight(.semibold).lineLimit(2).help(row.task.title)
                            Text(row.reason).font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                            .background(.canvas, in: RoundedRectangle(cornerRadius: 11)).contentShape(Rectangle())
                    }.buttonStyle(.plain).multilineTextAlignment(.leading).disabled(!model.enabled(.tasks))
                }
                if rows.count > shown { Button("Show more") { shown += 15 } }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .onChange(of: filter) { shown = 8 }
            .onChange(of: Set(values.map(\.kind))) { _, categories in
                if let filter, !categories.contains(filter) { self.filter = nil }
            }
    }
}
