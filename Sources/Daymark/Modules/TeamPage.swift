import SwiftUI
import DaymarkCore

struct TeamPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var editor: MemberEdit?
    @State private var chosen: UUID?
    @State private var folded = false
    @State private var comparison: AnswerComparisonGroup?

    private struct MemberEdit: Identifiable {
        let id = UUID()
        var member: TeamMember?
        var role: AgentRole = .planner
    }

    var body: some View {
        if let comparison {
            AnswerComparisonPage(group: comparison, origin: "Team") { self.comparison = nil }
        } else { team }
    }

    private var team: some View {
        let members = model.items(TeamMember.self).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let batches = TeamHistory.groups(model.items(AgentRun.self))
        let current = batches.first { $0.id == chosen } ?? batches.first
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("Your team").font(.system(size: 16, weight: .semibold))
                if !members.isEmpty {
                    Text("\(members.count)").monospacedDigit().foregroundStyle(.mutedInk)
                        .accessibilityLabel("\(members.count) members")
                }
                Spacer(minLength: 0)
                Button("New member", systemImage: "plus") { editor = MemberEdit() }
                if !members.isEmpty {
                    TeamLauncher().buttonStyle(.borderedProminent)
                }
            }
            GeometryReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        if let current {
                            TeamBatchPanel(batch: current, choices: batches, width: proxy.size.width - 30,
                                           chosen: $chosen, comparison: $comparison)
                        }
                        if members.isEmpty {
                            starters
                        } else if current != nil {
                            DisclosureGroup("Members", isExpanded: Binding(get: { !folded }, set: { folded = !$0 })) {
                                roster(members, width: proxy.size.width).padding(.top, 9)
                            }.font(.system(size: 14, weight: .semibold))
                        } else {
                            roster(members, width: proxy.size.width)
                            Label("Delegate a task to compare answers here. You’ll see every message before sending.",
                                  systemImage: "person.2")
                                .font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                        }
                    }.padding(.bottom, 10)
                }.id(current?.id)
            }
        }.sheet(item: $editor) { request in
            TeamMemberEditor(member: request.member, role: request.role)
        }.onChange(of: model.selection, initial: true) { _, id in
            if batches.contains(where: { $0.id == id }) { chosen = id }
        }
    }

    private func roster(_ members: [TeamMember], width: CGFloat) -> some View {
        LazyVGrid(columns: teamColumns(count: members.count, width: width), spacing: 12) {
            ForEach(members) { member in
                let profile = model.item(AgentProfile.self, id: member.profileID)
                VStack(alignment: .leading, spacing: 11) {
                    HStack(spacing: 10) {
                        TeamSymbol(role: member.role)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(member.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).help(member.name)
                            Text(member.role.label).font(.system(size: 12)).foregroundStyle(.mutedInk)
                        }
                        Spacer(minLength: 0)
                        IconButton("Edit " + member.name, "pencil") { editor = MemberEdit(member: member) }
                    }
                    Text(member.brief).lineLimit(2, reservesSpace: true).font(.system(size: 13)).lineSpacing(1).help(member.brief)
                    HStack(spacing: 6) {
                        if let profile {
                            InfoTag(profile.name, symbol: profile.provider.teamIcon, color: .mutedInk, dense: true)
                                .help(profile.modelLabel)
                            Spacer(minLength: 0)
                            TeamLauncher(memberIDs: [member.id]).buttonStyle(.plain)
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(.brand).fixedSize()
                                .accessibilityLabel("Delegate to " + member.name)
                        } else {
                            Button("Choose a new connection", systemImage: "exclamationmark.triangle") {
                                editor = MemberEdit(member: member)
                            }.buttonStyle(.plain).foregroundStyle(.amber).font(.system(size: 12, weight: .medium))
                        }
                    }.frame(height: 22)
                }.panel(padding: 15)
            }
        }
    }

    private var starters: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Get a second perspective").font(.system(size: 18, weight: .semibold))
            Text("Pair a role with a saved connection. Each member can read the same task, follow its own instructions and return a separate answer.")
                .foregroundStyle(.mutedInk).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            ForEach([AgentRole.planner, .reviewer, .researcher, .writer], id: \.self) { role in
                Divider()
                Button { editor = MemberEdit(role: role) } label: {
                    HStack(spacing: 12) {
                        TeamSymbol(role: role)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(role.label).fontWeight(.semibold)
                            Text(role.example).foregroundStyle(.mutedInk).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "plus").foregroundStyle(.brand).padding(.trailing, 3)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help("Make a " + role.label.lowercased() + " from this example")
            }
        }.panel()
    }
}

private func teamColumns(count: Int, width: CGFloat) -> [GridItem] {
    let capacity = width >= 980 ? 4 : width >= 740 ? 3 : width >= 475 ? 2 : 1
    let columns = count == 4 && capacity == 3 ? 2 : min(capacity, count)
    return Array(repeating: GridItem(.flexible(), spacing: 12), count: max(1, columns))
}

private struct TeamHistory: Identifiable {
    let id: UUID
    let runs: [AgentRun]
    let date: Date

    static func groups(_ records: [AgentRun]) -> [Self] {
        var groups: [UUID: [AgentRun]] = [:]
        for run in records {
            if let id = run.teamBatchID { groups[id, default: []].append(run) }
        }
        return groups.map { id, runs in
            let sorted = runs.sorted {
                let lhs = $0.teamMemberName ?? $0.agent
                let rhs = $1.teamMemberName ?? $1.agent
                let order = lhs.localizedStandardCompare(rhs)
                return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
            }
            return Self(id: id, runs: sorted, date: runs.map(\.createdAt).max() ?? .distantPast)
        }.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            return $0.id.uuidString > $1.id.uuidString
        }
    }

    @MainActor func title(_ model: Workspace) -> String {
        if let task = runs.first?.taskTitle(in: model) { return task }
        if runs.first?.taskID != nil { return "Linked task unavailable" }
        return runs.first?.title ?? "Independent assignment"
    }
}

private struct TeamBatchPanel: View {
    @EnvironmentObject private var model: Workspace
    let batch: TeamHistory
    let choices: [TeamHistory]
    let width: CGFloat
    @Binding var chosen: UUID?
    @Binding var comparison: AnswerComparisonGroup?
    @State private var comparing = false
    @State private var history = false

    var body: some View {
        let answers = batch.runs.filter(AnswerComparison.isCandidate)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    if model.enabled(.tasks), let id = batch.runs.first?.taskID, let task = model.item(WorkItem.self, id: id) {
                        Button { model.editTask(task) } label: {
                            Label(task.title, systemImage: "checklist").lineLimit(2).multilineTextAlignment(.leading)
                        }.buttonStyle(.plain).help(task.title).font(.system(size: 15, weight: .semibold))
                            .accessibilityHint("Open task")
                    } else {
                        Text(batch.title(model)).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                    }
                    Text(batch.date.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 12))
                        .foregroundStyle(.mutedInk)
                }
                Spacer(minLength: 4)
                if answers.count > 1 {
                    Button(comparing ? "Summaries" : "Compare", systemImage: comparing ? "rectangle.grid.2x2" : "rectangle.split.2x1") {
                        comparing.toggle()
                    }.help(comparing ? "Return to all run summaries" : "Read two completed replies side by side")
                }
                if choices.count > 1 { historyMenu }
            }
            if comparing && answers.count > 1 {
                TeamComparison(answers: answers, width: width) { pair in
                    comparison = AnswerComparisonGroup(id: batch.id, title: batch.title(model), runs: answers, initialSelection: pair)
                }
            } else {
                LazyVGrid(columns: teamColumns(count: batch.runs.count, width: width), alignment: .leading, spacing: 12) {
                    ForEach(batch.runs) { run in TeamRunCard(run: run) }
                }
            }
        }.panel(padding: 15)
    }

    private var historyMenu: some View {
        Button("Assignments", systemImage: "clock.arrow.circlepath") { history = true }
            .accessibilityLabel("Choose from \(choices.count) assignments")
            .popover(isPresented: $history) {
                TeamHistoryList(choices: choices, current: batch.id) { item in
                    history = false
                    chosen = item.id
                    model.go(.agents, id: item.id)
                }
            }
    }
}

private struct TeamHistoryList: View {
    @EnvironmentObject private var model: Workspace
    let choices: [TeamHistory]
    let current: UUID
    let choose: (TeamHistory) -> Void
    @State private var search = ""
    @FocusState private var focused: Bool

    var body: some View {
        let matches = choices.filter { item in
            search.isEmpty || item.title(model).localizedStandardContains(search) ||
                item.runs.contains { run in
                    [run.teamMemberName ?? "", run.agent, run.title, run.summary].contains { $0.localizedStandardContains(search) }
                }
        }
        VStack(alignment: .leading, spacing: 10) {
            Text("Assignments").font(.headline)
            TextField("Find a task, member or request", text: $search)
                .textFieldStyle(.roundedBorder).focused($focused)
                .onSubmit { if let first = matches.first { choose(first) } }
            if matches.isEmpty {
                EmptyPanel("No assignments found", symbol: "magnifyingglass", message: "Try a member’s name or a task.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(matches) { item in
                            Button { choose(item) } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: item.id == current ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(item.id == current ? Color.brand : .mutedInk)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.title(model)).fontWeight(.medium).lineLimit(2).multilineTextAlignment(.leading)
                                        HStack(spacing: 7) {
                                            Text(item.date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.mutedInk)
                                            let active = item.runs.filter { !$0.status.isTerminal }.count
                                            if active > 0 { InfoTag("\(active) active", dense: true) }
                                            else { InfoTag("\(item.runs.count)", symbol: "person.2", color: .mutedInk, dense: true)
                                                .accessibilityLabel("\(item.runs.count) members") }
                                        }.font(.system(size: 12))
                                    }
                                }.padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityAddTraits(current == item.id ? .isSelected : [])
                            Divider()
                        }
                    }
                }
            }
        }.padding(16).frame(width: 355, height: 332).onAppear { focused = true }
    }
}

private struct TeamRunCard: View {
    @EnvironmentObject private var model: Workspace
    let run: AgentRun
    private var name: String { run.teamMemberName ?? run.agent }

    private var summaryLabel: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                TeamSymbol(role: run.role, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).lineLimit(1).font(.system(size: 14, weight: .semibold)).help(name)
                    Text(run.agent).lineLimit(1).font(.system(size: 12)).foregroundStyle(.mutedInk).help(run.model)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
            }
            Text(run.summary).font(.system(size: 13)).lineLimit(3, reservesSpace: true).lineSpacing(2)
                .multilineTextAlignment(.leading)
                .foregroundStyle(run.status == .failed ? Color.coral : .ink)
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }

    private var cardDescription: String { [name, run.agent, run.summary].joined(separator: ", ") }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { model.go(.agents, id: run.id) } label: {
                summaryLabel
            }.buttonStyle(.plain).help("Open the run and usage for " + name)
                .accessibilityLabel(cardDescription)
                .accessibilityHint("Open the complete run and usage")
            HStack(spacing: 6) {
                AgentActivityLabel(status: run.status)
                Spacer(minLength: 0)
                if !run.status.isTerminal {
                    IconButton("Cancel run for " + name, "stop.circle") {
                        model.write { db in try AgentService(database: db).cancel(run.id) }
                    }
                } else if let total = run.usage.totalTokens {
                    Text("\(total.formatted()) tokens").lineLimit(1).monospacedDigit().foregroundStyle(.mutedInk)
                        .font(.system(size: 12)).minimumScaleFactor(0.82)
                } else {
                    Text("Unmetered").font(.system(size: 12)).foregroundStyle(.mutedInk)
                }
            }.frame(height: 28)
        }.padding(12).background(.canvas, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Keep the pair stable while the remaining members finish. One shared scroll
/// view lets short answers remain easy to compare with a longer one.
private struct TeamComparison: View {
    @EnvironmentObject private var model: Workspace
    let answers: [AgentRun]
    let width: CGFloat
    let select: ([UUID]) -> Void
    @State private var left: UUID?
    @State private var right: UUID?

    var body: some View {
        let first = answers.first { $0.id == left } ?? answers.first { $0.id != right }
        let second = answers.first { $0.id == right && $0.id != first?.id } ?? answers.first { $0.id != first?.id }
        if let first, let second {
            let wide = width >= 478
            let lane = max(1, wide ? (width - 12) / 2 : width)
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                              : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            HStack(spacing: 8) {
                InfoTag("Full replies", symbol: "text.alignleft", color: .mutedInk)
                Spacer()
                Button("Choose passages…", systemImage: "text.quote") { select([first.id, second.id]) }
                    .help("Compare excerpts and optionally review a synthesis request")
            }
            layout {
                column(first, opposite: second.id, selection: $left).frame(width: lane)
                column(second, opposite: first.id, selection: $right).frame(width: lane)
            }.onAppear {
                left = first.id
                right = second.id
            }
        }
    }

    private func column(_ run: AgentRun, opposite: UUID, selection: Binding<UUID?>) -> some View {
        let name = run.teamMemberName ?? run.agent
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                TeamSymbol(role: run.role, size: 27)
                if answers.count > 2 {
                    Menu {
                        ForEach(answers.filter { $0.id != opposite }) { answer in
                            Button(answer.teamMemberName ?? answer.agent, systemImage: answer.id == run.id ? "checkmark" : answer.role.symbol) {
                                selection.wrappedValue = answer.id
                            }
                        }
                    } label: {
                        Text(name).lineLimit(1)
                    }.menuStyle(.borderlessButton).accessibilityLabel("Choose a reply to compare, currently " + name)
                } else {
                    Text(name).font(.system(size: 14, weight: .semibold)).lineLimit(2).help(name)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 0)
                IconButton("Open full run for " + name, "arrow.up.right") { model.go(.agents, id: run.id) }
            }
            TagFlow {
                InfoTag(run.agent, symbol: run.provider.teamIcon, color: .mutedInk, dense: true)
                if let total = run.usage.totalTokens {
                    InfoTag("\(total.formatted()) tokens", color: .iris, dense: true)
                }
            }
            Divider()
            ReadingView(text: run.output)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(12).background(.canvas, in: RoundedRectangle(cornerRadius: 12))
    }
}
