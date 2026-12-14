import SwiftUI
import DaymarkCore

/// Keep the original detail route alive while someone explores the branches.
/// Only opening a run or sending a new request changes the app's location.
struct AgentThreadReader: View {
    let thread: AgentThread
    let origin: UUID
    let close: () -> Void
    let open: (UUID) -> Void
    let reply: (AgentRun) -> Void
    @State private var selected: UUID?
    @State private var picker = false

    private var current: AgentThread.Turn? {
        selected.flatMap(thread.turn) ?? thread.turn(origin)
    }

    var body: some View {
        GeometryReader { area in
            let split = area.size.width >= 800
            if let current {
                VStack(alignment: .leading, spacing: 14) {
                    toolbar(current, split: split)
                    HStack(alignment: .top, spacing: 15) {
                        if split {
                            navigator(current).frame(width: min(334, max(270, area.size.width * 0.315)))
                        }
                        AgentThreadExchange(thread: thread, turn: current, choose: choose)
                            .id(current.id)
                    }
                }
            } else {
                VStack(spacing: 10) {
                    EmptyPanel("Conversation unavailable", symbol: "bubble.left",
                               message: "This run was removed.")
                    Button("Back", action: close)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
            }
        }
    }

    private func toolbar(_ current: AgentThread.Turn, split: Bool) -> some View {
        ModuleToolbar {
            Button("Back", systemImage: "chevron.left", action: close)
                .help("Return to the run you started from")
            if !split {
                Button("Thread", systemImage: "list.bullet") { picker = true }
                    .help("Browse this conversation")
                    .popover(isPresented: $picker) {
                        navigator(current).frame(width: 330, height: 345).padding(10)
                    }
            }
            HStack(spacing: 2) {
                IconButton("Previous run (⌥↑)", "chevron.up") { move(step: -1) }
                    .keyboardShortcut(.upArrow, modifiers: .option).disabled(current.number == 1)
                Text("\(current.number) of \(thread.turns.count)")
                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                    .foregroundStyle(.mutedInk).fixedSize()
                    .accessibilityLabel("Run \(current.number) of \(thread.turns.count)")
                IconButton("Next run (⌥↓)", "chevron.down") { move(step: 1) }
                    .keyboardShortcut(.downArrow, modifiers: .option).disabled(current.number == thread.turns.count)
            }
            Spacer(minLength: 0)
            if !split && thread.turns.count > 99 {
                IconButton("Open run", "arrow.up.right") { open(current.id) }
            } else {
                Button("Open run", systemImage: "arrow.up.right") { open(current.id) }
                    .help("See activity, attachments and usage for this run")
            }
            if current.run.status == .completed && !current.run.output.isEmpty && thread.gap != .cycle {
                Button("Follow up", systemImage: "arrowshape.turn.up.left") { reply(current.run) }
                    .buttonStyle(.borderedProminent)
                    .help("Start a new reply from this answer")
            }
        }
    }

    private func navigator(_ current: AgentThread.Turn) -> some View {
        AgentThreadNavigator(thread: thread, selected: current.id, choose: choose)
    }
    private func choose(_ id: UUID) {
        guard thread.turn(id) != nil else { return }
        picker = false
        selected = id
    }
    private func move(step: Int) {
        // AppKit can reuse a key equivalent across multiple turns. Read the
        // current selection on each key press instead of capturing the row.
        guard let turn = current else { return }
        let index = turn.number - 1 + step
        guard thread.turns.indices.contains(index) else { return }
        choose(thread.turns[index].id)
    }
}

private struct AgentThreadNavigator: View {
    let thread: AgentThread
    let selected: UUID
    let choose: (UUID) -> Void
    @State private var query = ""

    private var visible: [AgentThread.Turn] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if term.isEmpty { return thread.turns }
        return thread.turns.filter { turn in
            [turn.run.title, turn.run.teamMemberName ?? "", turn.run.agent, turn.run.model, turn.run.summary]
                .contains { $0.localizedStandardContains(term) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Conversation").font(.system(size: 15, weight: .semibold))
                Spacer()
                if thread.branchCount > 1 {
                    InfoTag("\(thread.branchCount) branches", symbol: "arrow.triangle.branch", color: .iris, dense: true)
                }
            }.padding(.horizontal, 4)
            if thread.turns.count > 6 {
                TextField("Find a title or agent", text: $query).textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 3).accessibilityLabel("Filter the conversation")
            }
            let items = visible
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(items) { turn in
                            row(turn).id(turn.id)
                        }
                    }
                    if items.isEmpty {
                        Text("No matching runs").foregroundStyle(.mutedInk).padding(.top, 12)
                        Button("Clear search") { query = "" }
                    }
                }
                .onChange(of: selected, initial: true) { old, current in
                    if !query.isEmpty && !items.contains(where: { $0.id == current }) {
                        query = ""
                    } else {
                        proxy.scrollTo(current, anchor: old == current ? .center : nil)
                    }
                }
                .onChange(of: query.isEmpty) {
                    if query.isEmpty { proxy.scrollTo(selected) }
                }
            }
        }.padding(.top, 5).panel(padding: 11)
    }

    private func row(_ turn: AgentThread.Turn) -> some View {
        let active = turn.id == selected
        let run = turn.run
        let worker = run.teamMemberName ?? run.agent
        let relation = turn.parentNumber.map { "reply to run \($0), " } ?? ""
        return Button { choose(turn.id) } label: {
            HStack(alignment: .top, spacing: 9) {
                Text(turn.number.formatted()).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .padding(.horizontal, 4).frame(minWidth: 22, minHeight: 22)
                    .foregroundStyle(active ? Color.paper : .mutedInk)
                    .background(active ? Color.brand : .wash, in: Capsule())
                VStack(alignment: .leading, spacing: 6) {
                    if turn.siblingCount > 1, let parent = turn.parentNumber {
                        Label("From run \(parent)", systemImage: "arrow.turn.down.right")
                            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.iris).lineLimit(1)
                    }
                    Text(run.title).fontWeight(.medium).lineLimit(2).multilineTextAlignment(.leading)
                        .foregroundStyle(active ? Color.brand : .ink).frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 8) {
                        Text(worker).lineLimit(1).foregroundStyle(.mutedInk)
                        Spacer(minLength: 0)
                        Label(run.status.label, systemImage: run.status.symbol)
                            .foregroundStyle(run.status.tint).fixedSize()
                    }.font(.system(size: 12))
                }.padding(.top, 2)
            }.padding(9)
                .background(active ? Color.brand.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel("Run \(turn.number), \(relation)\(worker), \(run.status.label), \(run.title)")
            .accessibilityAddTraits(active ? .isSelected : [])
            .help("\(run.title)\n\(worker)\n\(run.summary)")
    }
}
