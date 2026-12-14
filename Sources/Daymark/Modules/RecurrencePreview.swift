import SwiftUI
import DaymarkCore

struct RecurrencePreview: View {
    let dates: [RecurrenceForecast]
    let issue: String?
    let assumesToday: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Next dates").font(.headline)
                Spacer()
                Text(assumesToday ? "If you finish today" : "One copy at a time")
                    .font(.callout).foregroundStyle(.mutedInk)
            }
            if let issue {
                Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.coral)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 82).panel(padding: 10)
            } else if dates.isEmpty {
                Label("This is the last task in the series.", systemImage: "flag.checkered")
                    .foregroundStyle(.mutedInk)
                    .frame(maxWidth: .infinity, minHeight: 82).panel(padding: 10)
            } else {
                HStack(spacing: 8) {
                    ForEach(dates, id: \.day) { date in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 4) {
                                Text(date.day.formatted(.dateTime.weekday(.abbreviated)))
                                    .foregroundStyle(.iris).fontWeight(.medium)
                                Spacer()
                                if let minute = date.minute {
                                    Text(Display.time(minute))
                                        .monospacedDigit().foregroundStyle(date.adjustedTime ? .amber : .mutedInk)
                                }
                            }.font(.callout)
                            Text(date.day.formatted(.dateTime.month(.abbreviated).day().year()))
                                .font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                            if let deadline = date.deadline {
                                InfoTag(deadline.formatted(.dateTime.month(.abbreviated).day()),
                                        symbol: "flag.fill", color: .amber, dense: true)
                                    .help("Deadline " + deadline.formatted(date: .long, time: .omitted))
                                    .accessibilityLabel("Due " + deadline.formatted(date: .long, time: .omitted))
                            }
                        }.frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
                            .panel(padding: 12).accessibilityElement(children: .combine)
                    }
                }
            }
            if issue == nil && !dates.isEmpty {
                let time = dates.contains(where: \.adjustedTime)
                let shortened = dates.contains(where: \.adjustedDay)
                Text(time ? "Clock change adjusts one start. Later dates keep the original time." :
                        shortened ? "A short month changes one date. Later months keep the original day." :
                        "Finishing the open task creates the next copy with fresh checklist steps.")
                    .foregroundStyle(time || shortened ? Color.amber : .mutedInk)
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct RecurrencePicker: View {
    @EnvironmentObject private var model: Workspace
    @Binding var item: WorkItem
    @Binding var editing: Bool

    var body: some View {
        HStack(spacing: 7) {
            Text("Repeat")
            Menu {
                ForEach(Repetition.allCases, id: \.self) { option in
                    Button {
                        do { try item.setRecurrence(option) }
                        catch { model.report(error) }
                    } label: {
                        if option == item.repetition && item.recurrence?.isCustom != true {
                            Label(option.rawValue.capitalized, systemImage: "checkmark")
                        } else { Text(option.rawValue.capitalized) }
                    }
                }
                Divider()
                Button { editing = true } label: {
                    if item.recurrence?.isCustom == true {
                        Label("Custom…", systemImage: "checkmark")
                    } else { Text("Custom…") }
                }
            } label: {
                Text(item.recurrence?.isCustom == true ? "Custom" : item.repetition.rawValue.capitalized)
            }.fixedSize().accessibilityLabel("Repeat").accessibilityValue(item.repeatLabel)
                .disabled(item.isDone || item.nextID != nil)
        }.fixedSize()
    }
}

struct RecurrenceSummary: View {
    @EnvironmentObject var model: Workspace
    let item: WorkItem
    let edit: () -> Void
    let open: (WorkItem) -> Void
    @State private var previous: WorkItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if item.isOpenRepeat {
                HStack(spacing: 6) {
                    InfoTag(item.repeatLabel, symbol: "repeat", color: .iris)
                    if let next = try? item.upcomingRepeats(count: 1, ifCompletedAt: model.now).first {
                        let label = item.recurrence?.basis == .completion || item.day == nil ? "If done today" : "Next"
                        Text(label).font(.callout).foregroundStyle(.mutedInk)
                        Text(next.day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()))
                            .font(.system(size: 12, weight: .medium))
                        if next.adjustedTime {
                            Image(systemName: "clock.badge.exclamationmark").foregroundStyle(.amber)
                                .help("A clock change affects the next start time")
                        }
                    } else if item.recurrence?.remaining != 1 {
                        Text("No next date").font(.callout).foregroundStyle(.mutedInk)
                    }
                    Spacer(minLength: 4)
                    Button("Edit schedule…", action: edit).buttonStyle(.plain).foregroundStyle(.brand)
                        .fixedSize().help("Preview and customize future dates")
                }
            }
            if previous != nil || item.nextID != nil {
                HStack(spacing: 12) {
                    if let previous {
                        Button("Previous task", systemImage: "arrow.left") { open(previous) }
                            .help("Save changes and open the previous task")
                    }
                    Spacer()
                    if let id = item.nextID {
                        if let following = model.dependencies.items[id] {
                            Button("Next task", systemImage: "arrow.right") { open(following) }
                                .help("Save changes and open the next task")
                        } else {
                            Label("Next task unavailable", systemImage: "link.badge.plus")
                                .foregroundStyle(.mutedInk)
                        }
                    }
                }.font(.callout).buttonStyle(.plain).foregroundStyle(.brand)
            }
        }.onChange(of: model.stamp(WorkItem.self), initial: true) {
            previous = model.tasks.first { $0.nextID == item.id }
        }
    }
}
