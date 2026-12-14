import SwiftUI
import DaymarkCore

struct AgentActivityHistory: View {
    let entries: [AgentActivity]
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(entries.enumerated().reversed()), id: \.offset) { index, entry in
                    HStack(alignment: .top, spacing: 12) {
                        Text(entry.date.formatted(date: .omitted, time: .standard))
                            .font(.system(size: 12)).monospacedDigit().foregroundStyle(.mutedInk)
                            .frame(width: 86, alignment: .trailing)
                            .help(entry.date.formatted(date: .complete, time: .standard))
                        Image(systemName: entry.status.symbol)
                            .foregroundStyle(entry.status.tint).frame(width: 16)
                            .accessibilityLabel(entry.status.label)
                        Text(entry.summary).font(.system(size: 13)).lineSpacing(2).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.padding(.vertical, 9)
                    if index != 0 { Divider().padding(.leading, 126) }
                }
            }.padding(.top, 7)
        } label: {
            HStack(spacing: 10) {
                Text("Activity").font(.system(size: 14, weight: .semibold))
                Text(entries.count >= AgentRun.activityLimit ? "Latest \(entries.count) updates" : "\(entries.count) updates")
                    .font(.system(size: 12)).foregroundStyle(.mutedInk)
                Spacer()
            }
        }.panel(padding: 15)
    }
}
