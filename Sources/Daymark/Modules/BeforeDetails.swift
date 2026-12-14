import DaymarkCore
import SwiftUI

struct BeforeTaskPage: View {
    @EnvironmentObject private var model: Workspace
    let task: WorkItem
    let job: BeforeBoard.Job?
    @Binding var panel: BeforePanel?

    var body: some View {
        let activeFocus = model.enabled(.focus) && model.currentSession == nil
        let activeAgent = model.enabled(.agents)
        VStack(alignment: .leading, spacing: 12) {
            ModuleToolbar {
                Button("Checks", systemImage: "chevron.left") {
                    model.go(.before, date: model.selectedDate, section: BeforeScope(model.location.section).section)
                }
                Spacer(minLength: 4)
                if activeFocus {
                    Button("Focus", systemImage: "timer") { model.go(.focus, id: task.id) }
                        .help("Open Focus with this task")
                }
                if activeAgent && job?.matches.contains(where: { $0.rule.moment == .agent }) == true {
                    Button("New request", systemImage: "bubble.left") { model.go(.agents, id: task.id) }
                        .help("Prepare a request with this task. Checks stay out of the prompt.")
                }
                Button("New check", systemImage: "plus") {
                    panel = .editor(task, nil)
                }.buttonStyle(.borderedProminent)
            }
            PageScroll {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: task.title).font(.system(size: 19, weight: .semibold)).tracking(-0.3)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button("Open task") { model.go(.tasks, id: task.id) }
                    }
                    if let job {
                        ForEach(job.pending + job.matches.filter { $0.decision != nil }) { row in
                            VStack(alignment: .leading, spacing: 13) {
                                BeforeCause(rule: row.rule, project: row.projectName)
                                Text(verbatim: row.text).font(.system(size: 15, weight: .medium))
                                    .fixedSize(horizontal: false, vertical: true)
                                if let source = row.passage { BeforeCitation(source: source) }
                                HStack {
                                    BeforeResponses(row: row)
                                    Spacer(minLength: 6)
                                    Button("View rule") { model.go(.before, id: row.rule.id, section: .beforeRules) }
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading).panel()
                        }
                        Text("Checked lasts until the task changes. Skip once lasts until the next start or tomorrow. Retiring here affects only this task.")
                            .font(.callout).foregroundStyle(.mutedInk)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        EmptyPanel("No checks for this task", symbol: "checkmark.shield",
                                   message: "Add a personal check or link a confirmed lesson in Memory.")
                            .frame(minHeight: 145)
                        Button("View saved rules") { model.go(.before, section: .beforeRules) }
                    }
                }.padding(.bottom, 17)
            }
        }
    }
}

struct BeforeRulePage: View {
    @EnvironmentObject private var model: Workspace
    let topic: BeforeTopic
    @Binding var panel: BeforePanel?
    private var rule: BeforeRule { topic.rule }
    @State private var testing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            ModuleToolbar {
                Button(testing ? "Rule" : "Rules", systemImage: "chevron.left") {
                    if testing { testing = false }
                    else { model.go(.before, section: .beforeRules) }
                }
                Spacer(minLength: 4)
                if topic.active && !testing {
                    Button("Test a task", systemImage: "scope") { testing = true }
                        .help("Check the exact project and tag without recording a response")
                }
                if !rule.retired && (topic.problem == nil || rule.fromMemory && model.enabled(.memory)) {
                    Button(rule.fromMemory && topic.problem != nil ? "Relink…" : "Edit…", systemImage: "pencil") {
                        panel = .editor(topic.matches.first?.task, topic)
                    }
                }
                Menu("Options", systemImage: "ellipsis.circle") {
                    if !rule.fromMemory && !rule.retired && (topic.problem == nil || rule.shareCounts) {
                        Button(rule.shareCounts ? "Revoke tool access…" : "Share counts with tools…", systemImage: "number") {
                            panel = .confirm(topic, .tools)
                        }
                    }
                    Button(rule.retired ? "Restore rule…" : "Retire for all tasks…", systemImage: "archivebox") {
                        panel = .confirm(topic, .retire)
                    }
                    Divider()
                    Button("Delete rule…", systemImage: "trash", role: .destructive) {
                        panel = .confirm(topic, .remove)
                    }
                }.fixedSize()
            }
            if testing {
                PageScroll { BeforeInspector(topic: topic).padding(.bottom, 16) }
            } else {
                contents
            }
        }
    }

    private var contents: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 13) {
                    HStack {
                        InfoTag(rule.fromMemory ? "Memory" : "Personal", symbol: rule.fromMemory ? "brain.head.profile" : "lock",
                                color: .beforeInk)
                        if rule.retired { InfoTag("Retired", color: .mutedInk) }
                        if rule.shareCounts { InfoTag("Totals shared", symbol: "number", color: .tide) }
                        Spacer()
                        Text(rule.created, format: .dateTime.month().day().year())
                            .font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                    }
                    Text(verbatim: topic.text ?? (rule.retired ? "Retired check" : "Check unavailable"))
                        .font(.system(size: 18, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if let problem = topic.problem {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
                    } else {
                        BeforeCause(rule: rule, project: topic.projectName)
                    }
                    if let passage = topic.passage, model.enabled(.memory) {
                        BeforeCitation(source: passage)
                        Button("Inspect in Memory") {
                            model.go(.memory, section: .memoryFact(passage.reference.factID))
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).panel()
                if topic.active {
                    HStack {
                        Text("Matching open tasks").font(.headline)
                        Spacer()
                        Text(topic.matches.count.formatted()).font(.headline.monospacedDigit()).foregroundStyle(.beforeInk)
                    }.padding(.horizontal, 4)
                    if topic.matches.isEmpty {
                        Text("This rule will appear when an open task matches it.")
                            .font(.callout).foregroundStyle(.mutedInk)
                    }
                    LazyVStack(spacing: 8) {
                        ForEach(topic.matches) { row in
                            Button { model.go(.before, id: row.task.id) } label: {
                                HStack(spacing: 10) {
                                    Text(verbatim: row.task.title).fontWeight(.medium).lineLimit(2)
                                        .multilineTextAlignment(.leading).help(row.task.title)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(row.decision?.name ?? "To check")
                                        .font(.callout.weight(.medium))
                                        .foregroundStyle(row.decision == nil ? Color.beforeInk : .mutedInk)
                                        .frame(width: 115, alignment: .trailing)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                                }.contentShape(Rectangle()).panel(padding: 14)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.padding(.bottom, 16)
        }
    }
}

enum BeforeAction: String {
    case tools, retire, remove
}

struct BeforeConfirmation: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let topic: BeforeTopic
    let action: BeforeAction
    @State private var busy = false
    @State private var issue: String?

    private var rule: BeforeRule { topic.rule }
    private var title: String {
        switch action {
        case .tools: rule.shareCounts ? "Revoke access" : "Share counts"
        case .remove: "Delete rule"
        case .retire: rule.retired ? "Restore rule" : "Retire for all tasks"
        }
    }

    private var unchanged: Bool {
        model.beforeEnabled && model.item(BeforeRule.self, id: rule.id) == rule
    }

    var body: some View {
        MemorySheetFrame(title, busy: busy, error: issue) {
            if unchanged {
                summary
                explanation
            } else {
                MemoryNotice("This rule changed. Reopen it to review the current settings.")
            }
        } actions: {
            Button("Cancel") { dismiss() }
            Button(title, role: action == .remove ? .destructive : nil) { apply() }.disabled(!unchanged)
        }.frame(width: 460, height: action == .tools && !rule.shareCounts ? 385 : 313).background(.canvas)
    }

    @ViewBuilder private var summary: some View {
        VStack(alignment: .leading, spacing: 8) {
            if rule.fromMemory {
                Label("Linked Memory check", systemImage: "brain.head.profile").font(.headline)
            } else if case let .personal(line) = rule.instruction {
                Text(verbatim: line).font(.headline).lineLimit(2).help(line)
            }
            if topic.problem == nil { BeforeCause(rule: rule, project: topic.projectName) }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
    }

    @ViewBuilder private var explanation: some View {
        switch action {
        case .tools:
            if rule.shareCounts {
                Text("Future requests from tools will exclude this rule. Earlier replies and workspace backups can retain totals or sharing choices.")
            } else {
                Text("CLI and MCP clients can read these totals across all shared rules, including future matches.")
                TagFlow {
                    InfoTag("Rules", color: .beforeInk)
                    InfoTag("Open tasks", color: .beforeInk)
                    InfoTag("Pending checks", color: .beforeInk)
                    InfoTag("Tasks today", color: .beforeInk)
                }
                Label("Small totals can identify work. This tool omits text, dates, names and private tasks. Other tools have separate access.",
                      systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
            }
        case .remove:
            Text("Deleting this rule also removes its recorded responses. Tasks and original Memory sources stay in place. This cannot be undone.")
        case .retire:
            if rule.retired {
                Text("Use this rule on matching tasks again. Existing responses stay in place. Tool access remains off.")
            } else {
                Text("Stop using the rule on current and future tasks. This keeps your responses and revokes shared counts. You can restore it from Rules.")
            }
        }
    }

    private func apply() {
        guard !busy else { return }
        busy = true
        let db = model.db, choice = action, expected = rule
        Task {
            do {
                let receipt = try await Task.detached(priority: .userInitiated) { () throws -> BeforeService.Receipt? in
                    let service = BeforeService(database: db)
                    switch choice {
                    case .tools: try service.share(!expected.shareCounts, rule: expected)
                    case .remove: try service.remove(expected)
                    case .retire: return try service.setRetired(!expected.retired, rule: expected)
                    }
                    return nil
                }.value
                dismiss()
                if let receipt {
                    model.beforeDone(receipt, expected.retired ? "Rule restored" : "Rule retired for all tasks")
                } else {
                    model.reload()
                    if choice == .remove {
                        model.go(.before, section: .beforeRules)
                        model.toast("Rule deleted")
                    } else {
                        model.toast(expected.shareCounts ? "Count sharing revoked" : "Count sharing enabled")
                    }
                }
            } catch {
                issue = error.localizedDescription
                busy = false
                model.reload()
            }
        }
    }
}
