import SwiftUI
import DaymarkCore

struct BriefWidget: View {
    @EnvironmentObject private var model: Workspace
    var body: some View {
        let value = model.briefing(model.now)
        let tasks = model.enabled(.tasks)
        VStack(alignment: .leading, spacing: 9) {
            if !value.plan.intention.isEmpty {
                Text(value.plan.intention).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                    .help(value.plan.intention)
            }
            if tasks && !value.priorities.isEmpty {
                VStack(spacing: 0) {
                    ForEach(value.priorities) { task in
                        TaskLine(task: task, compact: true)
                    }
                }
            } else if value.plan.intention.isEmpty && !value.pending.isEmpty {
                ForEach(value.pending.prefix(2)) { alert in
                    Button { model.openBriefAlert(alert) } label: {
                        let style = alert.reason.presentation
                        VStack(alignment: .leading, spacing: 4) {
                            InfoTag(alert.reason.title, symbol: style.0, color: style.1, dense: true)
                            Text(alert.title).lineLimit(1).fontWeight(.medium)
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(alert.title)
                }
            } else if value.plan.intention.isEmpty {
                Spacer()
                Text(tasks && model.openTaskCount() > 0 ? "What would you like to finish today?" :
                        "Set an intention for the day.").lineLimit(3).foregroundStyle(.mutedInk)
                    .frame(maxWidth: .infinity).multilineTextAlignment(.center)
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                if !value.pending.isEmpty {
                    Button { model.go(.briefing) } label: {
                        InfoTag("\(value.pending.count) pending", symbol: "tray", color: .amber, dense: true)
                    }.buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                Button(value.priorities.isEmpty && tasks && value.missing == 0 && model.openTaskCount() > 0 ? "Choose priorities" : "Open briefing",
                       systemImage: "arrow.up.right") {
                    model.go(.briefing)
                }.font(.system(size: 12, weight: .medium)).buttonStyle(.plain).foregroundStyle(.brand)
                    .lineLimit(1)
            }
        }
    }
}
