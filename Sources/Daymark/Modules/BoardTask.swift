import SwiftUI
import DaymarkCore

struct BoardTask: View {
    @EnvironmentObject private var model: Workspace
    let item: WorkItem
    @State private var steps = false
    private var unfinished: [Step] { Array(item.steps.lazy.filter { !$0.isDone }.prefix(3)) }

    var body: some View {
        let graph = model.dependencies
        let waiting = graph.waitingOn(item)
        let later = graph.unlocks(item.id).filter { !$0.isDone }
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                TaskCheck(task: item)
                TaskMapState(item: item)
                Spacer(minLength: 2)
                Text(Display.minutes(item.duration)).font(.callout.monospacedDigit()).foregroundStyle(.mutedInk)
                IconButton("Edit task", "pencil") { model.editTask(item) }
            }
            if !item.isDone && !waiting.isEmpty {
                Button { model.openTaskMap(item.id) } label: {
                    HStack {
                        Text("Waiting on").font(.system(size: 12, weight: .medium))
                        Spacer()
                        InfoTag("\(waiting.count)", symbol: "link", color: .amber, dense: true)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                ForEach(waiting.prefix(3), id: \.self) { id in
                    if let prior = graph.items[id] {
                        Button { model.openTaskMap(id) } label: {
                            Label(prior.title, systemImage: "arrow.turn.up.right").lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(prior.title)
                    } else {
                        Button("Missing task", systemImage: "exclamationmark.triangle") { model.editTask(item) }
                            .buttonStyle(.plain).foregroundStyle(.coral)
                    }
                }
            } else if !item.isDone && !item.steps.isEmpty {
                let total = item.steps.count
                let done = item.steps.filter(\.isDone).count
                Button { steps = true } label: {
                    HStack(spacing: 8) {
                        ProgressView(value: Double(done), total: Double(total)).tint(.brand)
                        Text("\(done)/\(total)").font(.caption.monospacedDigit()).foregroundStyle(.mutedInk)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("\(done) of \(total) steps. Show all steps")
                if done == total {
                    Label("All steps done", systemImage: "checkmark.circle").foregroundStyle(.good)
                } else {
                    ForEach(unfinished) { step in
                        Button { model.toggleFocusStep(step, in: item) } label: {
                            Label(step.title, systemImage: "square").lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(step.title).accessibilityLabel("Complete step " + step.title)
                    }
                }
            } else {
                if let date = item.completedAt ?? item.day {
                    Label(date.formatted(date: .abbreviated, time: .omitted), systemImage: item.isDone ? "checkmark.circle" : "calendar")
                        .foregroundStyle(.mutedInk).font(.callout)
                }
                if !later.isEmpty {
                    Text(item.isDone ? "Following tasks" : "Unlocks next").font(.callout.bold())
                    ForEach(later.prefix(2)) { task in
                        Button(task.title) { model.openTaskMap(task.id) }
                            .buttonStyle(.plain).lineLimit(1).help(task.title)
                    }
                } else {
                    Text(item.notes.isEmpty ? (item.isDone ? "Task complete" : "No open prerequisites") : item.notes)
                        .foregroundStyle(.mutedInk).lineLimit(3)
                }
            }
            Spacer(minLength: 0)
            HStack {
                Button("Dependency map") { model.openTaskMap(item.id) }
                Spacer(minLength: 1)
                if model.enabled(.focus), !item.isDone {
                    Button("Focus", systemImage: "timer") { model.go(.focus, id: item.id) }
                }
            }.buttonStyle(.plain).foregroundStyle(.brand).font(.system(size: 12, weight: .medium))
        }.sheet(isPresented: $steps) { FocusSteps(taskID: item.id) }
    }
}
