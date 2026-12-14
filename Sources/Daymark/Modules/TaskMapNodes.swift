import SwiftUI
import DaymarkCore

struct TaskMapState: View {
    @EnvironmentObject private var model: Workspace
    let item: WorkItem
    var body: some View {
        if item.isDone {
            InfoTag("Done", symbol: "checkmark.circle", color: .good, dense: true)
        } else if model.dependencies.blocked(item) {
            InfoTag("Waiting", symbol: "link", color: .amber, dense: true)
        } else {
            InfoTag("Ready", symbol: "arrow.right.circle", color: .tide, dense: true)
        }
    }
}

struct TaskMapNode: View {
    @EnvironmentObject private var model: Workspace
    let item: WorkItem
    let prominent: Bool
    let height: CGFloat
    @State private var hovered = false
    var body: some View {
        Button { model.openTaskMap(item.id) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(item.title).font(.system(size: 13, weight: .medium)).lineLimit(2)
                    .multilineTextAlignment(.leading).foregroundStyle(item.isDone ? Color.mutedInk : .ink)
                HStack(spacing: 6) {
                    TaskMapState(item: item)
                    if prominent {
                        Image(systemName: "link").foregroundStyle(.iris).font(.caption)
                            .help("Part of the longest chain").accessibilityLabel("Longest chain")
                    }
                    Spacer(minLength: 0)
                    Text(Display.minutes(item.duration)).font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .foregroundStyle(.mutedInk)
                }
            }.padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
                .background(.paper, in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(hovered ? Color.brand :
                                prominent ? Color.iris.opacity(0.55) : .line, lineWidth: hovered ? 1.5 : 1))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help("Center on " + item.title)
            .onHover { hovered = $0 }
            .accessibilityHint("Show this task and its direct links")
    }
}

struct TaskMapStages: View {
    @EnvironmentObject private var model: Workspace
    let path: TaskPath
    let chain: Bool
    let readyOnly: Bool

    var body: some View {
        let ready = readyOnly && !chain
        let rows = chain ? path.chain.map { [$0] } : ready ? (path.ready.isEmpty ? [] : [path.ready]) : path.stages
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 13) {
                if rows.isEmpty {
                    EmptyPanel(ready ? "No tasks are ready" : "No remaining work", symbol: "checklist",
                               message: path.complete ? "This chain is complete." : "Check unavailable prerequisite links in Direct links.")
                        .frame(minHeight: 130).panel()
                } else if chain {
                    Text("One route to this task, ranked by estimated time. Calendar gaps and breaks are excluded.")
                        .font(.callout).foregroundStyle(.mutedInk)
                } else if !ready {
                    Text("Tasks in a stage can be tackled in any order once their prerequisites are done.")
                        .font(.callout).foregroundStyle(.mutedInk)
                }
                ForEach(rows.indices, id: \.self) { index in
                    let group = rows[index]
                    VStack(alignment: .leading, spacing: 8) {
                        if !chain {
                            HStack(spacing: 8) {
                                Text(ready ? "Ready now" : "Stage \(index + 1)").font(.headline)
                                InfoTag(group.count == 1 ? "1 task" : "\(group.count) tasks", color: .mutedInk, dense: true)
                                Spacer()
                                let sum = group.reduce(0) { $0 + (model.dependencies.items[$1]?.duration ?? 0) }
                                Text(Display.minutes(sum)).font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                            }.padding(.horizontal, 3)
                        }
                        LazyVStack(spacing: 0) {
                            ForEach(group, id: \.self) { id in
                                if let item = model.dependencies.items[id] {
                                    row(item, step: chain ? index + 1 : nil)
                                    if id != group.last { Divider().padding(.leading, 48) }
                                }
                            }
                        }.panel(padding: 0)
                    }
                }
            }.padding(.vertical, 6)
        }
    }

    private func row(_ item: WorkItem, step: Int?) -> some View {
        HStack(spacing: 10) {
            if let step {
                Text(String(step)).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(.iris).padding(.horizontal, 6).frame(minWidth: 24, minHeight: 24)
                    .background(.iris.opacity(0.10), in: Capsule())
            } else { TaskCheck(task: item) }
            Button { model.editTask(item) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.title).font(.system(size: 14, weight: .medium)).lineLimit(2)
                    TagFlow(gap: 6) {
                        TaskMapState(item: item)
                        if item.waitsFor.contains(where: { model.dependencies.items[$0] == nil }) {
                            InfoTag("Missing link", symbol: "exclamationmark.triangle", color: .coral, dense: true)
                        }
                        if let id = item.projectID, let project = model.projects.first(where: { $0.id == id }) {
                            InfoTag(project.name, symbol: "folder.fill", color: .project(project.tint), dense: true)
                        }
                        if let date = item.deadline {
                            InfoTag("Due " + date.formatted(.dateTime.month(.abbreviated).day()), symbol: "flag", color: .amber, dense: true)
                        }
                    }
                }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help("Edit " + item.title)
            Text(Display.minutes(item.duration)).monospacedDigit().font(.callout).foregroundStyle(.mutedInk)
            if model.enabled(.focus) {
                IconButton("Focus on " + item.title, "timer") { model.go(.focus, id: item.id) }
            }
            if item.id != path.targetID {
                IconButton("Center on " + item.title, "scope") { model.openTaskMap(item.id) }
            } else {
                Image(systemName: "scope").frame(width: 28, height: 28).foregroundStyle(.brand)
                    .accessibilityLabel("Selected task")
            }
        }.padding(.horizontal, 13).padding(.vertical, 11)
    }
}
