import SwiftUI
import DaymarkCore

extension BriefAlert.Reason {
    var presentation: (String, Color) {
        switch self {
        case .blocked: return ("hand.raised", .amber)
        case .overdue: return ("flag.fill", .coral)
        case .overlap: return ("rectangle.on.rectangle", .amber)
        case .due: return ("flag", .amber)
        case .waiting: return ("link", .mutedInk)
        case .decisionReview: return ("checkmark.seal", .tide)
        case .milestone: return ("diamond.fill", .iris)
        case .agentFailure: return ("bubble.left.and.exclamationmark.bubble.right", .coral)
        case .routineFailure: return ("arrow.triangle.2.circlepath", .coral)
        }
    }
}

extension BriefAlert {
    func label(today: Bool) -> String {
        reason == .due && !today ? "Due this day" : reason.title
    }
    var timeLabel: String? {
        guard let date else { return nil }
        switch reason {
        case .decisionReview, .milestone, .overdue, .due: return date.formatted(.dateTime.month(.abbreviated).day())
        case .overlap: return date.formatted(date: .omitted, time: .shortened)
        default: return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        }
    }
}

struct BriefAlertList: View {
    @EnvironmentObject private var model: Workspace
    let value: BriefSnapshot
    @Binding var read: Bool
    private var list: [BriefAlert] { read ? value.reviewed : value.pending }
    @State private var count = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Text("Needs attention").font(.system(size: 16, weight: .semibold))
                InfoTag(String(value.pending.count), color: value.pending.isEmpty ? .mutedInk : .amber, dense: true)
                Spacer()
                if !value.reviewed.isEmpty || read {
                    Button(read ? "Back to pending" : "Reviewed (\(value.reviewed.count))") { read.toggle() }
                        .buttonStyle(.plain).foregroundStyle(.brand)
                }
            }
            if list.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Label(read ? "No reviewed items" : "All caught up", systemImage: "checkmark.circle").font(.headline)
                        .foregroundStyle(.good)
                    Text(read ? "Reviewed items leave this list when they’re resolved." : value.isToday ?
                         "Deadlines, blocked work and requests from agents appear here." :
                         "Open deadlines and milestones for this date appear here.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }.padding(.vertical, 12)
            } else {
                ForEach(list.prefix(count)) { alert in
                    item(alert)
                    if alert.id != list.last?.id { Divider() }
                }
                if list.count > count { Button("Show more") { count += 15 } }
                Text(read ? "Restore an item to put it back in the pending list." :
                        "A checkmark clears an item from this briefing only.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
            .onChange(of: value.plan.id) { count = 8 }
            .onChange(of: read) { count = 8 }
    }

    private func item(_ alert: BriefAlert) -> some View {
        HStack(spacing: 10) {
            Button { model.openBriefAlert(alert) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        let style = alert.reason.presentation
                        InfoTag(alert.label(today: value.isToday), symbol: style.0, color: style.1, dense: true)
                        Spacer(minLength: 0)
                        if let time = alert.timeLabel {
                            Text(time).font(.caption).foregroundStyle(.mutedInk).monospacedDigit()
                        }
                    }
                    Text(alert.title).font(.system(size: 14, weight: .medium)).lineLimit(2)
                    if !alert.detail.isEmpty {
                        Text(alert.detail).font(.callout).foregroundStyle(.mutedInk).lineLimit(1)
                    }
                }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Open " + alert.title)
            IconButton((read ? "Restore " : "Mark reviewed in this briefing only: ") + alert.title,
                       read ? "arrow.uturn.backward" : "checkmark") {
                var draft = value.plan
                if read { draft.reviewed.removeAll { $0 == alert.id } }
                else { draft.reviewed.append(alert.id) }
                let message = read ? "Restored to briefing" : "Reviewed in this briefing"
                if model.updateBrief(value.plan, proposal: draft, message: message), read && value.reviewed.count == 1 {
                    read = false
                }
            }
        }
    }
}
