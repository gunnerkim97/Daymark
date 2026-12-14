import DaymarkCore
import SwiftUI

struct BeforeTaskAction: View {
    @EnvironmentObject private var model: Workspace
    let task: WorkItem
    var body: some View {
        if model.beforeEnabled && !task.isDone && available {
            Button("Before I start…", systemImage: "checkmark.shield") {
                let existing = model.items(BeforeRule.self).contains { $0.matches(task) }
                model.go(.before, id: task.id, section: existing ? .main : .beforeNew)
            }
        }
    }

    private var available: Bool {
        guard let project = task.projectID else { return true }
        return model.enabled(.projects) && model.item(Project.self, id: project)?.archived == false
    }
}

/// One optional prompt, with the normal timer controls always available.
struct BeforeFocusCue: View {
    @EnvironmentObject private var model: Workspace
    let task: WorkItem
    @State private var explaining = false

    var body: some View {
        BeforeLive(taskID: task.id, moment: .focus) { board in
            if let job = board.job(task.id), let row = job.pending.first {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.shield")
                        .font(.system(size: 20, weight: .medium)).foregroundStyle(.beforeInk)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("Before I start").font(.callout.weight(.semibold)).foregroundStyle(.beforeInk)
                            if job.pending.count > 1 {
                                Text("+\(job.pending.count - 1)").font(.caption.monospacedDigit())
                                    .foregroundStyle(.mutedInk)
                                    .accessibilityLabel("\(job.pending.count - 1) more checks")
                            }
                            Button("Why now?") { explaining = true }
                                .buttonStyle(.link).font(.callout).fixedSize()
                                .popover(isPresented: $explaining) {
                                    BeforeCueReader(taskID: job.id, moment: .focus)
                                }
                        }
                        Text(verbatim: row.text).font(.system(size: 13.5, weight: .medium))
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    BeforeResponses(row: row, compact: true)
                }.padding(.vertical, 9).padding(.horizontal, 13)
                    .background(Color.beforeInk.opacity(0.06), in: RoundedRectangle(cornerRadius: 13))
                    .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.beforeInk.opacity(0.21)))
            }
        }
    }
}

/// The composer owns the request. This view has only a task value and no
/// binding to a draft, provider, playbook or widget.
struct BeforeAgentCue: View {
    let task: WorkItem
    @State private var reviewing = false
    var body: some View {
        BeforeLive(taskID: task.id, moment: .agent) { board in
            if let job = board.job(task.id), !job.pending.isEmpty {
                Button {
                    reviewing = true
                } label: {
                    Label(job.pending.count == 1 ? "1 check" : "\(job.pending.count) checks", systemImage: "lock.fill")
                        .font(.callout.weight(.medium)).monospacedDigit().foregroundStyle(.beforeInk)
                }.buttonStyle(.plain).fixedSize()
                    .help("Review local reminders. Daymark never adds these checks to a request.")
                    .popover(isPresented: $reviewing) {
                        BeforeCueReader(taskID: job.id, moment: .agent)
                    }
            }
        }
    }
}

struct BeforeCueReader: View {
    let taskID: UUID
    let moment: BeforeMoment

    var body: some View {
        BeforeLive(taskID: taskID, moment: moment) { board in
            if let job = board.job(taskID), !job.pending.isEmpty {
                contents(job)
            } else {
                EmptyPanel("No pending checks", symbol: "checkmark.shield",
                           message: "Review your current rules in Before I start.")
            }
        }.frame(width: 385, height: 390)
    }

    private func contents(_ job: BeforeBoard.Job) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(moment == .focus ? "Why now?" : "Before you send").font(.title3.bold())
                Spacer(minLength: 4)
                Text(job.pending.count == 1 ? "1 check" : "\(job.pending.count) checks")
                    .font(.callout.monospacedDigit()).foregroundStyle(.mutedInk)
            }
            if moment == .agent {
                Label("These checks stay here. A separate Memory briefing can include its own evidence.",
                      systemImage: "lock")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            Text(verbatim: job.task.title).font(.headline).lineLimit(2)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(job.pending) { row in
                        VStack(alignment: .leading, spacing: 11) {
                            BeforeCause(rule: row.rule, project: row.projectName)
                            Text(verbatim: row.text).fixedSize(horizontal: false, vertical: true)
                            if let source = row.passage { BeforeCitation(source: source) }
                            BeforeResponses(row: row)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        if row.id != job.pending.last?.id { Divider() }
                    }
                }.padding(.trailing, 8)
            }
            Text("Skip once lasts until your next start on this task or tomorrow.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.padding(17).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct BeforeResponses: View {
    @EnvironmentObject private var model: Workspace
    let row: BeforeMatch
    var compact = false

    var body: some View {
        HStack(spacing: 7) {
            if let response = row.decision {
                InfoTag(response.name, symbol: response == .checked ? "checkmark" : "minus",
                        color: response == .checked ? .good : .mutedInk)
                Button("Show again") { model.beforeChoose(nil, for: row) }
            } else {
                Button("Checked") { model.beforeChoose(.checked, for: row) }
                    .buttonStyle(.borderedProminent).tint(.beforeInk)
                    .help("Checked for this task until it changes")
                Button("Skip once") { model.beforeChoose(.skipped, for: row) }
                    .help("Skip until your next start on this task or tomorrow")
                if compact {
                    Menu("More actions", systemImage: "ellipsis.circle") {
                        Button("Retire for this task") { model.beforeChoose(.dismissed, for: row) }
                        Button("Review all checks…") { model.go(.before, id: row.task.id) }
                    }.labelStyle(.iconOnly).fixedSize().help("More actions for this task")
                } else {
                    Button("Retire for task") { model.beforeChoose(.dismissed, for: row) }
                        .help("Hide this rule on this task. Other tasks and future repeats keep it.")
                }
            }
        }.controlSize(compact ? .small : .regular).fixedSize()
    }
}
