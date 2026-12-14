import SwiftUI
import DaymarkCore

struct QuestionWaitingCard: View {
    @EnvironmentObject private var model: Workspace
    let group: QuestionIndex.Group
    let open: () -> Void

    var body: some View {
        let first = group.first
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                if let choice = first.choice {
                    InfoTag("Shared choice", symbol: "list.bullet", color: .tide)
                    InfoTag(model.choiceProject(choice), symbol: "folder", color: .mutedInk)
                } else {
                    InfoTag("Direct", symbol: "text.bubble", color: .iris)
                }
                Spacer(minLength: 0)
                Text(first.asked.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))
                    .font(.callout).foregroundStyle(.mutedInk).help(first.asked.formatted()).fixedSize()
            }
            Button(action: open) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(first.heading).font(.system(size: 17, weight: .semibold))
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    if let choice = first.choice {
                        if !choice.context.isEmpty {
                            Text(choice.context).font(.system(size: 13.5)).foregroundStyle(.mutedInk).lineLimit(2)
                        }
                        TagFlow(gap: 7) {
                            ForEach(choice.options, id: \.self) { value in
                                Text(value).font(.callout.weight(.medium)).lineLimit(1).help(value)
                                    .padding(.horizontal, 9).frame(height: 24)
                                    .background(.wash, in: RoundedRectangle(cornerRadius: 7))
                            }
                        }.padding(.top, 3)
                    } else {
                        Text(first.title).font(.system(size: 13.5)).foregroundStyle(.mutedInk).lineLimit(1)
                    }
                }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help("Review the question and choose recipients")
            Divider()
            HStack(spacing: 10) {
                QuestionWorkers(posts: group.posts, small: false)
                Text(group.posts.count == 1 ? first.agent : "\(group.posts.count) workers")
                    .fontWeight(.medium).lineLimit(1)
                Spacer()
                Button(group.posts.count == 1 ? "Review question" : "Choose recipients", systemImage: "arrowshape.turn.up.left", action: open)
                    .fixedSize()
            }
        }.panel()
    }
}

struct QuestionDeliveryCard: View {
    @EnvironmentObject private var model: Workspace
    let row: QuestionIndex.Row
    let selected: Bool
    let remove: () -> Void
    @State private var expanded = false

    private var post: WorkerQuestion { row.post }
    private var status: String {
        switch row.state {
        case .waiting: return "Waiting for review"
        case .declined: return "Decline awaiting collection"
        case .answered: return "Waiting for collection"
        case .collected: return post.reply?.text == nil ? "Decline collected" : "Reply collected"
        case .closed: return "Worker moved on before delivery"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 11) {
                    QuestionWorkers(posts: [post], small: false)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(post.heading).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                        Text(post.agent).foregroundStyle(.mutedInk).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    InfoTag(row.state.label, color: row.state.color, dense: true).fixedSize()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").foregroundStyle(.mutedInk)
                }.multilineTextAlignment(.leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if expanded {
                Divider()
                Text(verbatim: post.choice == nil && post.message == post.heading ? post.title : post.message).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if let reply = post.reply {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(reply.text == nil ? "Declined" : "Saved reply", systemImage: "text.bubble")
                            .font(.callout.weight(.semibold)).foregroundStyle(.tide)
                        if let text = reply.text {
                            Text(verbatim: text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        .background(Color.tide.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                }
                HStack {
                    Fact(label: "Asked", value: timestamp(post.asked), symbol: "bubble.left")
                    if let reply = post.reply {
                        Fact(label: "Replied", value: timestamp(reply.sent), symbol: "arrowshape.turn.up.left")
                        if let date = reply.collected { Fact(label: "Collected", value: timestamp(date), symbol: "tray.and.arrow.down") }
                    }
                }
                HStack {
                    if model.enabled(.agents), model.item(AgentRun.self, id: post.runID) != nil {
                        Button("Open worker", systemImage: "arrow.up.right") { model.go(.agents, id: post.runID) }
                    }
                    Spacer()
                    if !row.state.pending {
                        Button("Delete history…", systemImage: "trash", role: .destructive, action: remove)
                    }
                }
            }
            HStack(spacing: 8) {
                Text(status).font(.callout).foregroundStyle(.mutedInk)
                Spacer()
                if row.state == .answered || row.state == .declined, let reply = post.reply {
                    let batch = model.items(WorkerQuestion.self).filter { $0.reply?.batchID == reply.batchID }
                    if batch.count == reply.recipientCount, batch.allSatisfy({ $0.reply?.collected == nil }) {
                        Button(batch.count == 1 ? "Withdraw" : "Withdraw all \(batch.count)") {
                            _ = model.write { try QuestionService(database: $0).withdraw(batch) }
                        }.controlSize(.small).help("Return this group to Waiting before anyone collects a reply")
                    }
                }
            }
        }.panel().overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(selected ? Color.brand.opacity(0.6) : .clear, lineWidth: 1.5))
            .onChange(of: selected, initial: true) { _, value in if value { expanded = true } }
    }
    private func timestamp(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}
