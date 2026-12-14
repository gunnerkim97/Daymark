import SwiftUI
import DaymarkCore

struct BriefSummary: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let value: BriefSnapshot
    @State private var includeIntention = true
    @State private var includePriorities = true
    @State private var includeAlerts = false
    @State private var includeSchedule = false
    @State private var ask = false

    private var sections: [String] {
        var blocks: [String] = []
        if includeIntention && !value.plan.intention.isEmpty {
            blocks.append("Intention\n" + value.plan.intention)
        }
        if includePriorities && model.enabled(.tasks) && !value.priorities.isEmpty {
            let lines = value.priorities.map {
                ($0.isDone ? "[x] " : "[ ] ") + $0.title + " (" + Display.minutes($0.duration) + ")"
            }
            blocks.append("Priorities\n" + lines.joined(separator: "\n"))
        }
        if includeSchedule && model.enabled(.tasks) && !value.scheduled.isEmpty {
            let lines = value.scheduled.prefix(10).map { item in
                let time = item.minute.map(Display.time) ?? "Flexible"
                return time + "   " + item.title + " (" + Display.minutes(item.duration) + ")"
            }
            blocks.append("Open tasks on the schedule\n" + lines.joined(separator: "\n"))
        }
        if includeAlerts && !value.pending.isEmpty {
            let lines = value.pending.prefix(10).map { alert in
                let when = alert.timeLabel.map { " (" + $0 + ")" } ?? ""
                return alert.label(today: value.isToday) + "   " + alert.title + when
            }
            blocks.append("Needs attention\n" + lines.joined(separator: "\n"))
        }
        return blocks
    }

    var body: some View {
        let text = ([value.plan.dayKey] + sections).joined(separator: "\n\n")
        VStack(alignment: .leading, spacing: 13) {
            Text("Share a briefing").font(.title2.bold())
            Text("Choose what to include. Only the text in this preview will be copied or added to a draft.")
                .font(.callout).foregroundStyle(.mutedInk)
            TagFlow(gap: 12) {
                if !value.plan.intention.isEmpty { Toggle("Intention", isOn: $includeIntention) }
                if model.enabled(.tasks), !value.priorities.isEmpty { Toggle("Priorities", isOn: $includePriorities) }
                if model.enabled(.tasks), !value.scheduled.isEmpty {
                    Toggle(value.scheduled.count > 10 ? "Schedule (first 10)" : "Schedule", isOn: $includeSchedule)
                }
                if !value.pending.isEmpty {
                    Toggle(value.pending.count > 10 ? "Alerts (first 10)" : "Alerts", isOn: $includeAlerts)
                }
            }
            ScrollView {
                Text(sections.isEmpty ? "Select items above or add an intention to your briefing." : text)
                    .textSelection(.enabled).lineSpacing(3).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 252).panel(padding: 13)
            HStack {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if model.enabled(.agents) {
                    Button("Draft for agent…", systemImage: "bubble.left.and.bubble.right") { ask = true }
                        .disabled(sections.isEmpty || text.count > 16_000)
                        .help(text.count > 16_000 ? "Shorten the briefing first" : "Review the request before running")
                }
                Button("Copy", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    dismiss()
                    model.toast("Briefing copied")
                }.disabled(sections.isEmpty).buttonStyle(.borderedProminent)
            }
        }.frame(width: 500).padding(22)
            .sheet(isPresented: $ask) {
                AgentComposer(draft: AgentRequest(prompt: text, role: .planner))
            }
    }
}
