import DaymarkCore
import SwiftUI

struct ProposalImpactButton: View {
    let value: ChangeProposal
    let days: [ProposalDayImpact]
    let jump: (String) -> Void
    @State private var showing = false

    var body: some View {
        Button {
            showing = true
        } label: {
            let label = days.count == 1 ? "Compare day" : "Compare \(days.count) days"
            Label(label, systemImage: "chart.bar.xaxis").fixedSize()
        }
        .buttonStyle(.link).font(.callout)
        .help("Compare the open task minutes on affected days")
        .popover(isPresented: $showing) {
            ProposalImpactPanel(value: value, days: days) { key in
                showing = false
                jump(key)
            }
        }
    }
}

struct ProposalImpactPanel: View {
    let value: ChangeProposal
    let days: [ProposalDayImpact]
    let jump: (String) -> Void
    @State private var expanded: Date?
    @Environment(\.dismiss) private var dismiss
    private var scale: Int { max(1, days.map { max($0.before, $0.after) }.max() ?? 0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Planned effort").font(.headline)
            Text("Open tasks on each planned day, including tasks without a start time. Select a day for its changes.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(days) { day in comparison(day) }
                }.padding(1)
            }.frame(height: min(260, CGFloat(days.count) * 114 + (expanded == nil ? 0 : 90)))
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding(16).frame(width: 390)
    }

    private func comparison(_ day: ProposalDayImpact) -> some View {
        let open = expanded == day.id
        let delta = day.minutesAdded
        let tag = delta == 0 ? "No net change" : (delta < 0 ? "−" : "+") + Display.minutes(abs(delta))
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                expanded = open ? nil : day.id
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text(day.id, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
                            .fontWeight(.medium)
                        Spacer(minLength: 0)
                        InfoTag(tag, color: delta > 0 ? .iris : .tide, dense: true)
                        Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption).foregroundStyle(.mutedInk)
                    }
                    bar("Before", day.before, .mutedInk)
                    bar("After", day.after, .brand)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(day.id.formatted(date: .complete, time: .omitted))
            .accessibilityValue("Before \(day.before) minutes. After \(day.after) minutes. \(open ? "Expanded" : "Collapsed").")
            if open {
                Divider()
                ForEach(value.rows.filter { day.keys.contains($0.key) }) { row in
                    Button {
                        jump(row.key)
                    } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(value.number(row.key)).").monospacedDigit().foregroundStyle(.mutedInk)
                            Text(verbatim: row.title).fixedSize(horizontal: false, vertical: true).lineLimit(3)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right").imageScale(.small)
                        }.contentShape(Rectangle()).foregroundStyle(.brand)
                    }.buttonStyle(.plain).help("Show this change")
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
    }

    private func bar(_ label: String, _ minutes: Int, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: label).foregroundStyle(.mutedInk).frame(width: 42, alignment: .leading)
            GeometryReader { box in
                Capsule().fill(.wash)
                Capsule().fill(color).frame(width: box.size.width * CGFloat(minutes) / CGFloat(scale))
            }.frame(height: 8)
            Text(verbatim: Display.minutes(minutes)).monospacedDigit().frame(minWidth: 61, alignment: .trailing)
        }.font(.callout)
    }
}
