import SwiftUI
import DaymarkCore

struct TaskLinkEditor: View {
    @EnvironmentObject var model: Workspace
    @Binding var item: WorkItem
    let open: (WorkItem) -> Void
    @State private var choosing = false
    @State private var expanded = false

    var body: some View {
        let graph = model.dependencies
        let after = graph.unlocks(item.id).filter { !$0.isDone }
        let waiting = graph.waitingOn(item)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Prerequisites").font(.headline)
                if !item.waitsFor.isEmpty {
                    InfoTag(waiting.isEmpty ? "All done" : "\(waiting.count) left",
                            symbol: waiting.isEmpty ? "checkmark.circle" : "hourglass",
                            color: waiting.isEmpty ? .good : .amber, dense: true)
                }
                Spacer()
                Button("Link a task", systemImage: "plus") { choosing = true }
                    .disabled(item.waitsFor.count >= TaskDependencies.limit)
                    .popover(isPresented: $choosing, arrowEdge: .bottom) {
                        TaskLinkPicker(item: item) { id in
                            if !item.waitsFor.contains(id) { item.waitsFor.append(id) }
                            choosing = false
                        }
                    }
            }
            if item.waitsFor.isEmpty {
                Text("Planner puts this task after its prerequisites.")
                    .font(.callout).foregroundStyle(.mutedInk)
            } else {
                ForEach(item.waitsFor, id: \.self) { id in
                    row(graph.items[id], id: id, previous: true)
                }
                if item.repetition != .never {
                    Text("Links apply to this occurrence only.").font(.callout).foregroundStyle(.mutedInk)
                }
            }
            if !after.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.turn.down.right").foregroundStyle(.mutedInk)
                    Text("Unlocks").font(.subheadline.weight(.semibold))
                    Text("\(after.count)").foregroundStyle(.mutedInk)
                    Spacer()
                    if after.count > 3 {
                        Button(expanded ? "Show less" : "Show all") { expanded.toggle() }
                            .buttonStyle(.plain).foregroundStyle(.brand)
                    }
                }.padding(.top, 2)
                ForEach(after.prefix(expanded ? after.count : 3)) { other in
                    row(other, id: other.id, previous: false)
                }
            }
        }
    }

    private func row(_ linked: WorkItem?, id: UUID, previous: Bool) -> some View {
        HStack(spacing: 5) {
            if let linked {
                Button { open(linked) } label: {
                    HStack(spacing: 9) {
                        Image(systemName: linked.isDone ? "checkmark.circle.fill" : previous ? "arrow.up.circle" : "arrow.down.circle")
                            .font(.system(size: 15)).foregroundStyle(linked.isDone ? Color.good : previous ? .amber : .brand)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(linked.title).fontWeight(.medium).lineLimit(2).multilineTextAlignment(.leading)
                                .strikethrough(linked.isDone)
                            if let id = linked.projectID, let project = model.projects.first(where: { $0.id == id }) {
                                Text(project.name).foregroundStyle(Color.project(project.tint)).font(.caption).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 4)
                        if linked.isDone {
                            InfoTag("Done", color: .good, dense: true)
                        } else if let day = linked.day {
                            InfoTag(day.formatted(.dateTime.month(.abbreviated).day()), symbol: "calendar",
                                    color: .mutedInk, dense: true)
                        } else { InfoTag("Inbox", symbol: "tray", color: .mutedInk, dense: true) }
                        Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.mutedInk)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help("Save changes and open \(linked.title)")
                    .accessibilityHint("Saves changes to this task and opens the linked task.")
            } else {
                Label("Missing task", systemImage: "exclamationmark.triangle").foregroundStyle(.coral)
                Spacer()
                Text("Remove or replace this link").font(.callout).foregroundStyle(.mutedInk)
            }
            if previous {
                IconButton("Remove prerequisite", "xmark") { item.waitsFor.removeAll { $0 == id } }
            }
        }.padding(.leading, 11).padding(.trailing, previous ? 5 : 11).padding(.vertical, 7)
            .frame(minHeight: 43).background(.mutedInk.opacity(0.065), in: RoundedRectangle(cornerRadius: 9))
    }
}

struct TaskLinkPicker: View {
    @EnvironmentObject var model: Workspace
    let item: WorkItem
    let select: (UUID) -> Void
    @State private var text = ""
    @State private var candidates = [WorkItem]()
    @State private var selection = 0
    @FocusState private var focused: Bool

    var body: some View {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = Array(candidates.lazy.filter { task in
            query.isEmpty || task.title.localizedCaseInsensitiveContains(query)
                || task.tags.contains(where: { $0.localizedCaseInsensitiveContains(query) })
        }.prefix(50))
        VStack(alignment: .leading, spacing: 10) {
            Text("What needs to happen first?").font(.headline)
            TextField("Search tasks and tags", text: $text)
                .focused($focused).onChange(of: text) { _, _ in selection = 0 }
                .onKeyPress(.downArrow) { selection = min(max(0, visible.count - 1), selection + 1); return .handled }
                .onKeyPress(.upArrow) { selection = max(0, selection - 1); return .handled }
                .onSubmit { if visible.indices.contains(selection) { select(visible[selection].id) } }
            if visible.isEmpty {
                Text(query.isEmpty ? "There are no other tasks to link." : "No matching tasks")
                    .foregroundStyle(.mutedInk).frame(maxWidth: .infinity, minHeight: 90)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(visible.enumerated()), id: \.element.id) { index, task in
                                Button { select(task.id) } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(task.isDone ? Color.good : .mutedInk)
                                        Text(task.title).lineLimit(2).multilineTextAlignment(.leading)
                                        Spacer(minLength: 3)
                                        if let id = task.projectID, let project = model.projects.first(where: { $0.id == id }) {
                                            InfoTag(project.name, color: .project(project.tint), dense: true)
                                                .frame(maxWidth: 96, alignment: .trailing)
                                        }
                                    }.padding(8).background(selection == index ? Color.brand.opacity(0.11) : .clear,
                                                           in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
                                }.buttonStyle(.plain).id(index)
                            }
                        }
                    }.frame(height: 185)
                        .onChange(of: selection) { _, next in proxy.scrollTo(next) }
                        .onChange(of: text) { _, _ in proxy.scrollTo(0, anchor: .top) }
                }
            }
            Text("Tasks that depend on this one are hidden to prevent loops.")
                .font(.caption).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.padding(15).frame(width: 370)
            .task(id: model.stamp(WorkItem.self)) {
                let graph = model.dependencies
                let excluded = graph.downstream(of: item.id).union(item.waitsFor).union([item.id])
                candidates = graph.items.values.filter { !excluded.contains($0.id) }.sorted {
                    if $0.isDone != $1.isDone { return !$0.isDone }
                    let lhs = $0.projectID == item.projectID, rhs = $1.projectID == item.projectID
                    if lhs != rhs { return lhs }
                    return Planner.order($0, $1)
                }
                selection = 0
                focused = true
            }
    }
}
