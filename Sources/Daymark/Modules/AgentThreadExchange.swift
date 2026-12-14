import SwiftUI
import DaymarkCore

struct AgentThreadExchange: View {
    let thread: AgentThread
    let turn: AgentThread.Turn
    let choose: (UUID) -> Void
    @State private var expanded = false

    private var run: AgentRun { turn.run }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                request
                response
                if let activity = run.activity, activity.count > 1 {
                    AgentActivityHistory(entries: activity)
                }
                if turn.childCount > 0 { replies }
            }.padding(.bottom, 10)
        }
    }

    private var request: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                InfoTag("Run \(turn.number)", symbol: "text.bubble", color: .brand)
                if let parent = thread.parent(of: turn) {
                    Button("From run \(parent.number)", systemImage: "arrow.turn.up.left") { choose(parent.id) }
                        .font(.system(size: 12, weight: .medium)).buttonStyle(.plain).foregroundStyle(.brand)
                        .help("Open \(parent.run.title)")
                }
                Spacer(minLength: 3)
                Text(run.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 12)).foregroundStyle(.mutedInk).lineLimit(1)
            }
            if thread.gap == .cycle {
                warning("A circular link limits this conversation. Follow-ups are unavailable here.")
            } else if turn.parentNumber == nil && thread.gap == .removed {
                warning("An earlier run is unavailable. This is the first remaining exchange.")
            }
            if run.prompt.isEmpty {
                Text(run.title).font(.system(size: 15, weight: .medium)).textSelection(.enabled)
            } else {
                if expanded {
                    question
                    expandButton
                } else {
                    ViewThatFits(in: .vertical) {
                        question
                        VStack(alignment: .leading, spacing: 8) {
                            question.lineLimit(4)
                            expandButton
                        }
                    }.frame(maxHeight: 108, alignment: .topLeading)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private var question: some View {
        Text(verbatim: run.prompt).font(.system(size: 14, weight: .medium)).lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }

    private var expandButton: some View {
        Button(expanded ? "Collapse request" : "Show full request") { expanded.toggle() }
            .buttonStyle(.plain).foregroundStyle(.brand).font(.callout)
    }

    private var response: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                Image(systemName: run.provider == .external ? "terminal" : run.role.symbol)
                    .foregroundStyle(.iris).font(.system(size: 15))
                let name = run.teamMemberName ?? run.agent
                Text(name).font(.system(size: 15, weight: .semibold)).lineLimit(2).help(name)
                Spacer(minLength: 4)
                AgentActivityLabel(status: run.status)
            }
            TagFlow {
                if run.provider != .external {
                    InfoTag(run.role.label, symbol: "person", color: .iris, dense: true)
                }
                if let author = run.teamMemberName, author != run.agent {
                    InfoTag(run.agent, color: .tide, dense: true)
                }
                if !run.model.isEmpty { InfoTag(run.model, symbol: "cpu", color: .mutedInk, dense: true) }
            }
            if run.status != .completed || run.output.isEmpty || run.provider == .external {
                HStack(alignment: .top, spacing: 9) {
                    if run.status == .running { ProgressView().controlSize(.small) }
                    Text(run.summary).foregroundStyle(run.status == .failed ? Color.coral : .ink)
                        .lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            if !run.output.isEmpty {
                Divider()
                ReadingView(text: run.output)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private var replies: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(turn.childCount == 1 ? "Follow-up" : "Follow-ups")
                .font(.system(size: 14, weight: .semibold))
            LazyVStack(spacing: 0) {
                ForEach(thread.turns.filter { $0.parentNumber == turn.number }) { child in
                    Button { choose(child.id) } label: {
                        HStack(spacing: 9) {
                            Image(systemName: "arrow.turn.down.right").foregroundStyle(.mutedInk)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(child.run.title).lineLimit(2).multilineTextAlignment(.leading)
                                Text(child.run.teamMemberName ?? child.run.agent)
                                    .lineLimit(1).font(.callout).foregroundStyle(.mutedInk)
                            }
                            Spacer(minLength: 1)
                            AgentActivityLabel(status: child.run.status)
                            Image(systemName: "chevron.right").foregroundStyle(.mutedInk).font(.caption)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 8).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if child.siblingNumber < child.siblingCount { Divider().padding(.leading, 25) }
                }
            }
        }.panel()
    }

    private func warning(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.amber)
            .font(.callout).fixedSize(horizontal: false, vertical: true)
    }
}
