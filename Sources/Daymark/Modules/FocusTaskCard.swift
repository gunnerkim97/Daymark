import SwiftUI
import DaymarkCore

/// Pick a short list of today's ready tasks before starting. The same space
/// becomes a live checklist once a task has been selected.
struct FocusTaskCard: View {
    @EnvironmentObject private var model: Workspace
    let task: WorkItem?
    let ready: [WorkItem]
    let active: Bool
    let choose: (UUID) -> Void
    @State private var allSteps = false

    var body: some View {
        VStack(alignment: .leading, spacing: task == nil ? 11 : 13) {
            if let task {
                let bookmark = model.enabled(.tasks) ? model.items(TaskHandoff.self).first { $0.taskID == task.id } : nil
                HStack {
                    Label(task.steps.isEmpty ? "Task details" : "Steps", systemImage: task.steps.isEmpty ? "doc.plaintext" : "checklist")
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                    if model.enabled(.tasks), bookmark != nil || !task.isDone {
                        IconButton(bookmark == nil ? "Bookmark this task" : "Pick up work", bookmark == nil ? "bookmark" : "bookmark.fill") {
                            guard model.enabled(.tasks) else { return }
                            model.modal = .handoff(task.id)
                        }
                    }
                    Button("Open task") { model.editTask(task) }.buttonStyle(.plain).foregroundStyle(.brand)
                }
                HStack(spacing: 6) {
                    FocusTaskFacts(task: task)
                    Spacer(minLength: 0)
                    Text("Est. " + Display.minutes(task.duration)).foregroundStyle(.mutedInk)
                        .font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .help("Task estimate")
                }
                if task.isDone {
                    Label("Task complete", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.good).fontWeight(.medium)
                } else if model.dependencies.blocked(task) {
                    Label("Check prerequisites in task details.", systemImage: "link")
                        .foregroundStyle(.amber).font(.system(size: 12))
                }
                if let bookmark, !task.isDone {
                    HandoffFocusHint(bookmark: bookmark)
                }
                if !task.steps.isEmpty {
                    steps(task, bookmark: bookmark)
                } else if !task.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(verbatim: task.notes).lineLimit(5).textSelection(.enabled).lineSpacing(2)
                } else if !task.isDone {
                    Divider()
                    Text("Add steps in task details to follow along as you work.")
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }
                if active && !task.isDone {
                    Button("Complete task", systemImage: "checkmark.circle") { model.toggle(task) }
                        .buttonStyle(.plain).foregroundStyle(.brand)
                        .help("Complete the task and keep the timer running")
                }
            } else {
                HStack {
                    Label("Ready today", systemImage: "checklist").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text("Estimate").font(.system(size: 12)).foregroundStyle(.mutedInk)
                }
                ForEach(ready) { item in
                    if item.id != ready.first?.id { Divider() }
                    Button { choose(item.id) } label: {
                        HStack(spacing: 7) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(verbatim: item.title).fontWeight(.medium).lineLimit(1)
                                FocusTaskFacts(task: item)
                            }
                            Spacer(minLength: 3)
                            Text(Display.minutes(item.duration)).monospacedDigit().foregroundStyle(.mutedInk).fixedSize()
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.brand)
                        }.frame(minHeight: 45).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Choose \(item.title)").accessibilityLabel("Choose \(item.title)")
                        .accessibilityValue(Display.minutes(item.duration))
                }
            }
        }.padding(17).frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func steps(_ task: WorkItem, bookmark: TaskHandoff?) -> some View {
        let count = task.steps.filter(\.isDone).count
        let shown = HandoffFocusHint.steps(in: task, stepID: bookmark?.stepID)
        HStack(spacing: 10) {
            GeometryReader { bar in
                let fraction = CGFloat(count) / CGFloat(max(1, task.steps.count))
                Capsule().fill(.wash).overlay(alignment: .leading) {
                    Capsule().fill(count == task.steps.count ? Color.good : .brand)
                        .frame(width: bar.size.width * fraction)
                }
            }.frame(height: 5).accessibilityHidden(true)
            Text("\(count) of \(task.steps.count)").font(.system(size: 12, weight: .medium))
                .foregroundStyle(.mutedInk).monospacedDigit().fixedSize()
                .accessibilityLabel("\(count) of \(task.steps.count) steps completed")
        }
        if shown.isEmpty {
            Label("All steps done", systemImage: "checkmark.circle.fill").foregroundStyle(.good)
        }
        ForEach(shown) { step in
            HStack(spacing: 6) {
                FocusStepButton(task: task, step: step)
                if bookmark?.stepID == step.id {
                    Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(.iris)
                        .accessibilityLabel("Bookmarked step")
                }
            }
        }
        Button("See all steps") { allSteps = true }.buttonStyle(.plain).foregroundStyle(.brand)
            .sheet(isPresented: $allSteps) { FocusSteps(taskID: task.id) }
    }
}

private struct FocusStepButton: View {
    @EnvironmentObject private var model: Workspace
    let task: WorkItem
    let step: Step
    var expanded = false

    var body: some View {
        Button { model.toggleFocusStep(step, in: task) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: step.isDone ? "checkmark.square.fill" : "square")
                    .foregroundStyle(step.isDone ? Color.good : .mutedInk)
                    .font(.system(size: 14))
                Text(verbatim: step.title).lineLimit(expanded ? nil : 2)
                    .multilineTextAlignment(.leading).strikethrough(step.isDone)
            }.frame(maxWidth: .infinity, minHeight: 20, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).help(step.title).disabled(task.isDone)
            .accessibilityLabel((step.isDone ? "Reopen step " : "Complete step ") + step.title)
    }
}

struct FocusSteps: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let taskID: UUID

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if let task = model.dependencies.items[taskID] {
                Text(verbatim: task.title).font(.headline).lineLimit(2)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(task.steps) { step in
                            FocusStepButton(task: task, step: step, expanded: true)
                        }
                    }
                }.frame(maxHeight: 248)
            } else {
                Text("This task is no longer available.").foregroundStyle(.mutedInk)
            }
            Divider()
            HStack {
                if let notice = model.notice, notice.undo != nil {
                    Text(notice.message).foregroundStyle(.mutedInk)
                    Button("Undo") { model.undoNotice() }.keyboardShortcut("z", modifiers: .command)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width: 426).foregroundStyle(.ink)
    }
}
