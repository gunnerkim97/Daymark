import SwiftUI
import DaymarkCore

extension Workspace {
    /// Changing a project or saved view from inside Tasks keeps its layout.
    func showTaskGroup(_ id: UUID? = nil) {
        let board = page == .tasks && location.section == .progressBoard
        go(.tasks, id: id, section: board ? .progressBoard : .main)
    }

    var taskViews: [TaskViewRule] {
        items(TaskViewRule.self).filter { !$0.isStarter }.sorted {
            if $0.pinned != $1.pinned { return $0.pinned }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    func taskView(id: UUID?) -> TaskViewRule? {
        guard let id else { return nil }
        return TaskViewRule.starters.first { $0.id == id } ?? item(TaskViewRule.self, id: id)
    }
}

extension TaskViewRule {
    var taskViewSymbol: String {
        if isStarter {
            if state == .waiting { return "link" }
            if maxMinutes != nil { return "timer" }
            if planned == .unset { return "tray" }
            return "calendar"
        }
        return pinned ? "pin.fill" : "line.3.horizontal.decrease.circle"
    }

    var taskViewTint: Color {
        if overdue || due != .any { return .coral }
        if state == .waiting { return .amber }
        if state == .ready { return .good }
        if state == .repeating { return .iris }
        if minPriority > 0 { return .amber }
        if maxMinutes != nil { return .tide }
        return .brand
    }
}

/// Toolbar-sized menu. Leave the task page responsible for combining a
/// selected view with any temporary search, board or ordering controls.
struct TaskViewPicker: View {
    @EnvironmentObject private var model: Workspace
    let selected: TaskViewRule?
    let seed: TaskViewRule
    @State private var destination: TaskViewPickerRoute?

    init(selected: TaskViewRule?, seed: TaskViewRule = .init()) {
        self.selected = selected
        self.seed = seed
    }

    var body: some View {
        let saved = model.taskViews
        Menu {
            Button("New view…", systemImage: "plus") { destination = .create }
            Button("Manage views…", systemImage: "rectangle.stack") { destination = .manage }
            if let selected {
                Button(selected.isStarter ? "Customize view…" : "Edit view…", systemImage: "pencil") { destination = .edit }
                Button("Clear view", systemImage: "xmark") { model.showTaskGroup() }
            }
            if !saved.isEmpty {
                Section("Saved") {
                    ForEach(saved.prefix(12)) { rule in choice(rule) }
                    if saved.count > 12 { Button("Show all \(saved.count) views…") { destination = .manage } }
                }
            }
            Section("Starters") { ForEach(TaskViewRule.starters) { rule in choice(rule) } }
        } label: {
            Image(systemName: selected == nil ? "rectangle.stack" : "rectangle.stack.fill")
                .foregroundStyle(selected == nil ? Color.mutedInk : Color.brand)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize().frame(width: 28, height: 28)
        .accessibilityLabel("Saved views")
        .help("Open, create or manage saved task views")
        .sheet(item: $destination) { intent in
            TaskViewManager(selected: intent == .create ? nil : selected, seed: seed, editing: intent != .manage)
        }
    }

    private func choice(_ rule: TaskViewRule) -> some View {
        let warning = rule.issue(projects: model.projects) != nil
        return Button {
            model.showTaskGroup(rule.id)
        } label: {
            Label(rule.name, systemImage: warning ? "exclamationmark.triangle" : selected?.id == rule.id ? "checkmark" : rule.taskViewSymbol)
        }
    }
}

private enum TaskViewPickerRoute: String, Identifiable {
    case create, manage, edit
    var id: String { rawValue }
}

struct TaskViewSummary: View {
    @EnvironmentObject private var model: Workspace
    let rule: TaskViewRule
    @State private var editing = false

    var body: some View {
        let compact = rule.issue(projects: model.projects)
        HStack(spacing: 8) {
            Image(systemName: rule.taskViewSymbol).foregroundStyle(rule.taskViewTint).frame(width: 18)
            Text(rule.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                .truncationMode(.middle).frame(maxWidth: 164, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false).help(rule.name)
            if let compact {
                InfoTag("Check project", symbol: "exclamationmark.triangle", color: .coral).help(compact)
            } else {
                TaskViewConditions(rule: rule)
            }
            Spacer(minLength: 0)
            Button(rule.isStarter ? "Customize" : "Edit") { editing = true }.buttonStyle(.plain).foregroundStyle(.brand)
            IconButton("Clear view", "xmark") { model.showTaskGroup() }
        }
        .padding(.leading, 11).padding(.trailing, 5).padding(.vertical, 5)
        .background(.paper, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.line).allowsHitTesting(false))
        .sheet(isPresented: $editing) { TaskViewManager(selected: rule, editing: true) }
    }
}

extension TaskViewDate {
    func label(deadline: Bool) -> String {
        switch self {
        case .any: return "Any"
        case .set: return deadline ? "Has deadline" : "Has a day"
        case .unset: return deadline ? "No deadline" : "No day"
        case .today: return "Today"
        case .tomorrow: return "Tomorrow"
        case .past: return "Before today"
        case .future: return "After today"
        case .nextSeven: return "Next 7 days"
        case .thisWeek: return "This week"
        case .nextWeek: return "Next week"
        }
    }
}

struct TaskViewConditions: View {
    @EnvironmentObject private var model: Workspace
    let rule: TaskViewRule
    @State private var showing = false

    private struct Part: Identifiable {
        let value: String
        let icon: String
        let color: Color
        var id: String { icon + value }
        var tag: some View { InfoTag(value, symbol: icon, color: color, dense: true) }
    }

    private var parts: [Part] {
        var rows = [Part]()
        func add(_ value: String, _ icon: String, _ color: Color) {
            rows.append(Part(value: value, icon: icon, color: color))
        }
        func addDate(_ date: TaskViewDate, _ deadline: Bool) {
            guard date != .any else { return }
            let label = date.label(deadline: deadline)
            let title = date == .unset || date == .set ? label : (deadline ? "Due " : "Planned ") + label.lowercased()
            add(title, deadline ? "flag" : "calendar", deadline ? .coral : .brand)
        }
        if let stage = TaskProgress(rawValue: rule.state.rawValue) { add(stage.label, stage.symbol, stage.tint) }
        if rule.state == .waiting { add("Waiting", "link", .amber) }
        if rule.state == .ready { add("Ready", "checkmark.circle", .good) }
        if rule.state == .repeating { add("Repeating", "repeat", .iris) }
        if rule.state == .done { add("Done", "checkmark.circle", .good) }
        if rule.state == .all { add("All states", "circle.grid.2x2", .mutedInk) }
        if rule.overdue { add("Overdue", "exclamationmark.triangle", .coral) }
        if rule.todayList { add("Today list", "sun.max", .brand) }
        if let id = rule.projectID {
            if let project = model.projects.first(where: { $0.id == id }) {
                add(project.name, "folder.fill", .project(project.tint))
                if project.archived { add("Archived", "archivebox", .mutedInk) }
            } else { add("Missing project", "exclamationmark.triangle", .coral) }
        } else if rule.unassigned { add("No project", "folder", .mutedInk) }
        addDate(rule.planned, false)
        addDate(rule.due, true)
        if let minutes = rule.maxMinutes { add("≤ " + Display.minutes(minutes), "timer", .tide) }
        if rule.minPriority > 0 {
            add(["Any", "Low or higher", "Medium or higher", "High"][min(3, rule.minPriority)], "flag.fill", .amber)
        }
        if !rule.tags.isEmpty {
            if rule.tags.count > 1 || rule.tagMode == .exclude {
                add(rule.tagMode == .all ? "All tags" : rule.tagMode == .exclude ? "Exclude" : "Any tag", "tag", .tide)
            }
            for tag in rule.tags { add(tag, "number", .tide) }
        }
        if !rule.text.isEmpty { add(rule.text, "magnifyingglass", .iris) }
        if rule.state == .open { add("Open", "circle", .mutedInk) }
        return rows
    }

    var body: some View {
        let entries = parts
        Button { showing = true } label: {
            ViewThatFits(in: .horizontal) {
                line(entries, count: 3)
                line(entries, count: 2)
                line(entries, count: 1)
                InfoTag("\(entries.count) filters", symbol: "slider.horizontal.3", color: .mutedInk, dense: true)
            }
        }
        .buttonStyle(.plain).help("Show all filters")
        .accessibilityLabel("Show filters for \(rule.name)")
        .popover(isPresented: $showing) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(rule.name).font(.headline).lineLimit(1)
                    Spacer()
                    Button("Done") { showing = false }.keyboardShortcut(.cancelAction)
                }
                if let issue = rule.issue(projects: model.projects) {
                    Text(issue).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
                }
                ScrollView {
                    TagFlow { ForEach(entries) { $0.tag } }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: min(200, CGFloat(24 * entries.count)))
            }.padding(15).frame(width: 324)
        }
    }

    private func line(_ parts: [Part], count: Int) -> some View {
        HStack(spacing: 5) {
            ForEach(parts.prefix(count)) { $0.tag }
            if parts.count > count { InfoTag("+\(parts.count - count)", color: .mutedInk, dense: true) }
        }.fixedSize()
    }
}
