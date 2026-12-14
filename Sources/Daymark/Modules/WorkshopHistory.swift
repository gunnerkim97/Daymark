import DaymarkCore
import SwiftUI

struct WorkshopHistory: View {
    @EnvironmentObject private var model: Workspace
    let focus: UUID?
    let close: () -> Void
    @State private var expanded: UUID?
    @State private var action: Action?

    private enum Action {
        case undo(WorkshopRun), forget(WorkshopRun)
        var title: String {
            switch self {
            case .undo: "Undo this batch?"
            case .forget: "Forget this batch?"
            }
        }
    }

    var body: some View {
        let batches = model.items(WorkshopRun.self)
        VStack(alignment: .leading, spacing: 12) {
            ModuleToolbar {
                IconButton("Back to recipes", "chevron.left", action: close)
                Text("Batch history").font(.headline)
                Spacer()
                Text(batches.count == 1 ? "1 batch" : "\(batches.count) batches")
                    .monospacedDigit().foregroundStyle(.mutedInk)
            }
            if batches.isEmpty {
                VStack(spacing: 12) {
                    EmptyPanel("No approved batches", symbol: "clock.arrow.circlepath",
                               message: "When you approve tasks, open them here or undo the batch together.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Browse recipes", action: close)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scroll in
                    PageScroll {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(batches) { batch in
                                card(batch).id(batch.id)
                            }
                        }.padding(.bottom, 12)
                    }.onAppear {
                        expanded = focus ?? batches.first?.id
                        if let focus { scroll.scrollTo(focus, anchor: .top) }
                    }
                }
            }
        }.alert(action?.title ?? "Check batch", isPresented: Binding(get: { action != nil },
                    set: { if !$0 { action = nil } }), presenting: action) { selected in
            switch selected {
            case .undo(let batch):
                Button("Undo batch", role: .destructive) { model.undoWorkshop(batch) }
            case .forget(let batch):
                Button("Forget batch", role: .destructive) {
                    if model.write({ try WorkshopService(database: $0).forget(batch) }) { model.toast("Batch forgotten") }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { selected in
            switch selected {
            case .undo:
                Text("Remove these tasks, detach their meeting links and release their duplicate protection. New edits or references will stop the entire undo.")
            case .forget:
                Text("Keep the tasks and meeting links. This removes Undo and duplicate protection for this batch, so the same lines could be approved again.")
            }
        }
    }

    private func openSource(_ id: UUID) {
        guard model.workshopAvailable else { return }
        do {
            let live = try WorkshopService(database: model.db).catalog(pinning: [id])
            guard live.sources.contains(where: { $0.id == id }) else {
                model.toast("The original note is no longer available")
                return
            }
            model.go(.library, id: id)
        } catch { model.report(error) }
    }

    private func card(_ batch: WorkshopRun) -> some View {
        let open = expanded == batch.id
        let name = batch.recipeID.flatMap { model.item(WorkshopRecipe.self, id: $0)?.name } ?? "Task batch"
        return VStack(alignment: .leading, spacing: 10) {
            Button { expanded = open ? nil : batch.id } label: {
                HStack(spacing: 10) {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .foregroundStyle(.mutedInk).frame(width: 14)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(name).font(.headline).lineLimit(1).help(name)
                        Text(batch.approvedAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.callout.monospacedDigit()).foregroundStyle(.mutedInk)
                    }
                    Spacer()
                    Text(batch.entries.count == 1 ? "1 task" : "\(batch.entries.count) tasks")
                        .fontWeight(.medium).monospacedDigit().foregroundStyle(.tide)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(open ? "Hide tasks" : "Show tasks")
            if open {
                ForEach(batch.entries) { entry in
                    Divider()
                    HStack(spacing: 12) {
                        if let task = model.item(WorkItem.self, id: entry.taskID) {
                            Button { model.editTask(task) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(task.isDone ? Color.good : .mutedInk)
                                        .frame(width: 15).accessibilityLabel(task.isDone ? "Complete" : "Open")
                                    Text(task.title).lineLimit(2).help(task.title)
                                    Spacer(minLength: 8)
                                    Text(Display.minutes(task.duration)).monospacedDigit().foregroundStyle(.mutedInk)
                                    Image(systemName: "chevron.right").foregroundStyle(.mutedInk).imageScale(.small)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).help("Open task")
                            IconButton("Open the source for \(task.title) in Library", "doc.text") { openSource(entry.sourceID) }
                        } else {
                            Label("Task removed", systemImage: "minus.circle").foregroundStyle(.mutedInk)
                            Spacer()
                            IconButton("Open the original in Library", "doc.text") { openSource(entry.sourceID) }
                        }
                    }
                }
                Divider()
                HStack {
                    Button("Undo batch…", systemImage: "arrow.uturn.backward") { action = .undo(batch) }
                    Spacer()
                    Button("Forget batch…") { action = .forget(batch) }
                }
            }
        }.panel()
    }
}
