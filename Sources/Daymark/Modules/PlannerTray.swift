import SwiftUI
import DaymarkCore

struct PlannerTray: View {
    @EnvironmentObject private var model: Workspace
    let date: Date
    let actions: PlannerActions
    let docked: Bool
    @State private var search = ""
    @State private var target = false

    var body: some View {
        let candidates = model.tasks.filter {
            !$0.isDone && $0.minute == nil && ($0.day == nil || $0.belongs(to: date) || ($0.day ?? date) < date)
        }
        let items = candidates.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
            .sorted(by: Planner.order)
        let selected = items.filter { $0.belongs(to: date) }
        let earlier = items.filter { ($0.day ?? date) < date && !$0.belongs(to: date) }
        let inbox = items.filter { $0.day == nil }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Text("Unscheduled").font(.system(size: 15, weight: .semibold))
                Text("\(candidates.count)").font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(.mutedInk)
                Spacer(minLength: 0)
                IconButton("Add an untimed task", "plus") { actions.add(date, nil, 30) }
            }.padding(.leading, 16).padding(.trailing, 10).padding(.top, 12).padding(.bottom, 5)
            if candidates.count > 8 || !search.isEmpty {
                TextField("Find a task", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 12).padding(.bottom, 10)
            }
            if items.isEmpty {
                EmptyPanel(search.isEmpty ? "All clear" : "No results", symbol: search.isEmpty ? "checkmark.circle" : "magnifyingglass",
                           message: search.isEmpty ? "Tasks without a start time will appear here." : "Try another title.")
                    .padding(.horizontal, 16)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        section(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()), tasks: selected)
                        section("Earlier dates", tasks: earlier)
                        section("Inbox", tasks: inbox)
                    }.padding(.horizontal, 8).padding(.bottom, 12)
                }
            }
            if target || (model.prefs.showTips && !items.isEmpty) {
                Text(target ? "Drop to remove the time" : (docked ? "Drag to the calendar or click a task to set its time." : "Click a task to set its time."))
                    .font(.system(size: 12))
                    .foregroundStyle(target ? Color.brand : .mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16).padding(.vertical, 13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .top) { Rectangle().fill(.line).frame(height: 0.8) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .overlay {
            if target { RoundedRectangle(cornerRadius: 17).strokeBorder(.brand, lineWidth: 2).allowsHitTesting(false) }
        }
        .plannerDrop(hover: { target = $0 != nil }) { id, _ in
            if let item = model.item(WorkItem.self, id: id), item.minute != nil { actions.move(id, item.day, nil) }
        }
    }

    @ViewBuilder private func section(_ title: String, tasks: [WorkItem]) -> some View {
        if !tasks.isEmpty {
            HStack(spacing: 6) {
                Text(title)
                Spacer(minLength: 2)
                Text(Display.minutes(tasks.reduce(0) { $0 + max(1, min($1.duration, 1440)) })).monospacedDigit()
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
            .padding(.horizontal, 8).padding(.top, 13).padding(.bottom, 6)
            ForEach(tasks) { item in
                PlannerTrayRow(item: item, actions: actions)
            }
        }
    }
}

private struct PlannerTrayRow: View {
    @EnvironmentObject private var model: Workspace
    let item: WorkItem
    let actions: PlannerActions
    @State private var hover = false
    var body: some View {
        let project = item.projectID.flatMap { model.item(Project.self, id: $0) }
        Button { actions.position(item) } label: {
            HStack(alignment: .top, spacing: 8) {
                Circle().fill(project.map { Color.project($0.tint) } ?? Color.mutedInk.opacity(0.65))
                    .frame(width: 8, height: 8).padding(.top, 4)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).lineLimit(2).multilineTextAlignment(.leading).font(.system(size: 13, weight: .medium))
                    HStack(spacing: 6) {
                        Text(Display.minutes(item.duration)).monospacedDigit()
                        if let due = item.deadline {
                            HStack(spacing: 3) {
                                Image(systemName: "flag").font(.system(size: 10))
                                Text(due, format: .dateTime.month(.abbreviated).day())
                            }.foregroundStyle(item.isOverdue(asOf: model.now) ? Color.coral : .mutedInk)
                        } else if let project {
                            InfoTag(project.name, symbol: "folder.fill", color: .project(project.tint), dense: true)
                        }
                    }
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.mutedInk)
                }
                Spacer(minLength: 0)
                Image(systemName: "clock.badge").foregroundStyle(.brand).font(.system(size: 13))
                    .opacity(hover ? 1 : 0).accessibilityHidden(true)
            }
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(hover ? Color.wash : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Choose a date, time and duration")
        .accessibilityAction(named: "Edit task") { actions.edit(item) }
        .onHover { hover = $0 }
        .help("Schedule \(item.title)")
        .contextMenu { PlannerTaskMenu(item: item, actions: actions) }
        .plannerDrag(item)
    }
}
