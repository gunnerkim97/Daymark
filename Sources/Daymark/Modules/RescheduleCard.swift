import SwiftUI
import DaymarkCore

struct RescheduleCard: View {
    let row: Reschedule.Row
    let reviewing: Bool
    let atLimit: Bool
    let changed: (Bool) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if !reviewing {
                if row.state == .protected {
                    Image(systemName: "lock.fill").foregroundStyle(.mutedInk)
                        .frame(width: 16, height: 18).accessibilityLabel("Protected")
                } else {
                    Toggle("Allow moving \(row.original.title)", isOn: Binding(get: { row.selected }, set: changed))
                        .labelsHidden().toggleStyle(.checkbox).disabled(atLimit && !row.selected)
                        .help(atLimit && !row.selected ? "Select up to \(Reschedule.selectionLimit) tasks at a time." :
                                "Unchecked blocks keep their current time.")
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: row.original.title)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(reviewing ? nil : 2).help(row.original.title)
                            .fixedSize(horizontal: false, vertical: true)
                        TagFlow(gap: 5) {
                            ForEach(row.causes, id: \.self) { cause in
                                InfoTag(cause.label, color: cause == .missed || cause == .late ? .coral : .amber, dense: true)
                            }
                            Text(Display.minutes(row.original.duration)).monospacedDigit()
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                            if row.original.isOpenRepeat {
                                InfoTag(row.original.repeatLabel, symbol: "repeat", color: .tide, dense: true)
                            }
                            if let due = row.original.deadline {
                                InfoTag("Due " + due.formatted(.dateTime.month(.abbreviated).day()), color: .iris, dense: true)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    comparison
                }
                if let detail = row.explanation {
                    Text(detail).font(.system(size: 12))
                        .foregroundStyle(row.state == .deferred ? Color.amber : .mutedInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }.panel(padding: 11)
    }

    private var comparison: some View {
        HStack(spacing: 6) {
            when(row.original, proposed: false)
            if let change = row.change {
                Image(systemName: "arrow.right").font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.mutedInk).frame(width: 12).accessibilityHidden(true)
                when(change.after, proposed: true)
            } else {
                Text(row.state == .deferred ? "No opening" : "Unchanged")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(row.state == .deferred ? Color.amber : .mutedInk)
                    .frame(width: 86, alignment: .trailing)
            }
        }.accessibilityElement(children: .combine)
    }

    private func dateText(_ date: Date) -> String {
        if let before = row.original.day, let after = row.change?.after.day,
           !Calendar.current.isDate(before, equalTo: after, toGranularity: .year) {
            return date.formatted(date: .numeric, time: .omitted)
        }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    private func when(_ task: WorkItem, proposed: Bool) -> some View {
        let label = proposed ? "Proposed time" : "Original time"
        let color: Color = proposed ? .brand : .mutedInk
        let spoken = task.day?.formatted(date: .abbreviated, time: .omitted) ?? ""
        let clock = Display.time(task.minute ?? 0)
        return VStack(spacing: 3) {
            if let date = task.day { Text(dateText(date)).font(.system(size: 11.5)) }
            Text(clock).font(.system(size: 14, weight: .semibold)).monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.85).frame(width: 68).foregroundStyle(color)
        .padding(.vertical, 3)
        .background(proposed ? color.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label + ", " + spoken + " at " + clock)
    }
}
