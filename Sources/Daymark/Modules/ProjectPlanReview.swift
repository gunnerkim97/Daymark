import SwiftUI
import DaymarkCore

/// The overview and rows use the immutable review, the same values the
/// transaction will apply. Selecting a row reopens the editable draft.
struct ProjectPlanReview: View {
    let preview: ProjectPlanService.Preview
    let edit: (Int) -> Void
    private var plan: ProjectPlan.Review { preview.review }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "folder.fill").foregroundStyle(Color.project(plan.color))
                Text(verbatim: plan.name).font(.headline).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if plan.sourceRunID != nil, let agent = preview.source?.agent {
                    InfoTag(agent, symbol: "link", color: .iris).frame(maxWidth: 155, alignment: .trailing)
                        .accessibilityLabel("Linked to \(agent) answer")
                }
            }
            HStack(spacing: 13) {
                Fact(label: "Tasks", value: String(plan.rows.count), symbol: "checklist", color: .brand)
                Fact(label: "Ready first", value: String(plan.readyCount), symbol: "arrow.right", color: .good)
                Fact(label: "Total estimate", value: Display.minutes(plan.totalMinutes), symbol: "clock", color: .tide)
                Fact(label: "Milestones", value: String(plan.milestoneCount), symbol: "diamond", color: .iris)
            }.panel(padding: 12)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(plan.rows) { item in
                        if item.number > 1 { Divider().padding(.leading, 35) }
                        row(item)
                    }
                }.padding(.horizontal, 3)
            }
            Label("Tasks start unscheduled. Select a task to edit it before creating the project.", systemImage: "calendar")
                .font(.callout).foregroundStyle(.mutedInk)
        }
    }

    private func row(_ row: ProjectPlan.Row) -> some View {
        let numbers = row.after.map(String.init).joined(separator: ", ")
        let details = row.after.map { plan.rows[$0 - 1].title }.joined(separator: "\n")
        return Button { edit(row.number) } label: {
            HStack(alignment: .top, spacing: 11) {
                Text("\(row.number)").font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(.brand)
                    .frame(width: 23, height: 23).background(.brand.opacity(0.09), in: Circle())
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: row.title).font(.system(size: 13, weight: .medium)).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    TagFlow {
                        if row.after.isEmpty {
                            InfoTag("Ready first", symbol: "arrow.right", color: .good, dense: true)
                        } else {
                            Text("After " + numbers).font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.amber).multilineTextAlignment(.leading)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 5))
                                .help(details)
                        }
                        if let day = row.milestone {
                            InfoTag(day.formatted(.dateTime.month(.abbreviated).day().year()), symbol: "diamond.fill", color: .iris, dense: true)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text(Display.minutes(row.minutes)).font(.callout).monospacedDigit().foregroundStyle(.tide).fixedSize()
                Image(systemName: "pencil").font(.callout).foregroundStyle(.mutedInk)
            }.padding(.vertical, 9).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Edit task \(row.number)").accessibilityHint("Edit this task")
    }
}
