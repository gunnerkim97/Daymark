import SwiftUI
import DaymarkCore

enum RoadmapFilter: String, CaseIterable, Identifiable {
    case dates = "Key dates"
    case attention = "At risk"
    case unscheduled = "Unscheduled"
    case scheduled = "Planned"
    case done = "Done"

    var id: Self { self }
    var empty: String {
        switch self {
        case .dates: return "Add a milestone or give a task a deadline to see it here."
        case .attention: return "No missed plans, date conflicts or missing links."
        case .unscheduled: return "Every open task has a planned day."
        case .scheduled: return "There are no open tasks with a planned day."
        case .done: return "Finished tasks and milestones will appear here."
        }
    }
}

private struct AgendaItem: Identifiable {
    let row: RoadmapProject
    let entry: RoadmapEntry
    var id: String { "\(row.id)-\(entry.id)" }

    static func items(_ rows: [RoadmapProject], filter: RoadmapFilter) -> [Self] {
        let items = rows.flatMap { row -> [Self] in
            let entries: [RoadmapEntry]
            switch filter {
            case .dates: entries = row.keyDates
            case .attention: entries = row.attention
            case .unscheduled: entries = row.unscheduled.map(RoadmapEntry.task)
            case .scheduled: entries = row.scheduled.map(RoadmapEntry.task)
            case .done:
                entries = row.milestones.filter(\.isDone).map(RoadmapEntry.milestone) + row.completed.map(RoadmapEntry.task)
            }
            return entries.map { Self(row: row, entry: $0) }
        }
        return items.sorted { lhs, rhs in
            switch (filter, lhs.entry, rhs.entry) {
            case (.done, _, _): return lhs.completedAt > rhs.completedAt
            case (.unscheduled, .task(let a), .task(let b)), (.scheduled, .task(let a), .task(let b)):
                return WorkItem.plannedOrder(a, b)
            default: return RoadmapEntry.byDate(lhs.entry, rhs.entry)
            }
        }
    }

    private var completedAt: Date {
        switch entry {
        case .milestone(let value): return value.completedAt ?? .distantPast
        case .deadline(let task), .task(let task): return task.completedAt ?? .distantPast
        }
    }
}

struct RoadmapAgenda: View {
    @EnvironmentObject private var model: Workspace
    @Binding var choice: RoadmapFilter?
    let rows: [RoadmapProject]
    let detail: Bool
    let width: CGFloat
    let edit: (RoadmapDraft) -> Void
    @State private var page = 0
    private let size = 8
    private var filter: RoadmapFilter {
        if let choice { return choice }
        if rows.contains(where: { !$0.deadlines.isEmpty || $0.milestones.contains { !$0.isDone } }) { return .dates }
        if rows.contains(where: { !$0.attention.isEmpty }) { return .attention }
        if rows.contains(where: { !$0.unscheduled.isEmpty }) { return .unscheduled }
        if rows.contains(where: { !$0.scheduled.isEmpty }) { return .scheduled }
        if rows.contains(where: { !$0.completed.isEmpty || !$0.milestones.isEmpty }) { return .done }
        return .dates
    }

    var body: some View {
        let selected = filter
        let items = AgendaItem.items(rows, filter: selected)
        let number = min(page, max(0, (items.count - 1) / size))
        let start = number * size
        let shown = items.dropFirst(start).prefix(size)
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                picker(selected)
                Spacer(minLength: 4)
                summary(selected, count: items.count)
            }
            if items.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: selected == .attention ? "checkmark.circle" : "calendar")
                        .foregroundStyle(selected == .attention ? Color.good : .mutedInk)
                    Text(selected.empty).font(.callout).foregroundStyle(.mutedInk)
                        .fixedSize(horizontal: false, vertical: true)
                }.padding(.vertical, 10)
            } else {
                let reserveLink = model.enabled(.tasks) && shown.contains { $0.entry.linksTask }
                VStack(spacing: 0) {
                    ForEach(shown) { item in
                        if item.id != shown.first?.id { Divider() }
                        RoadmapEntryButton(row: item.row, entry: item.entry, showProject: !detail,
                                           compact: width < 580, reserveLink: reserveLink, edit: edit)
                    }
                }
            }
            if items.count > size {
                HStack {
                    Spacer()
                    Button("Previous") { page = max(0, number - 1) }.disabled(number == 0)
                    Text("\(start + 1)–\(start + shown.count) of \(items.count)")
                        .monospacedDigit().foregroundStyle(.mutedInk)
                    Button("Next") { page = number + 1 }.disabled(start + shown.count >= items.count)
                }
            }
        }
        .panel(padding: 16)
        .onChange(of: selected) { page = 0 }
        .onChange(of: rows.map(\.id)) { page = 0 }
    }

    @ViewBuilder private func picker(_ selected: RoadmapFilter) -> some View {
        let control = Picker("Show", selection: Binding(get: { selected }, set: { choice = $0 })) {
            ForEach(RoadmapFilter.allCases) { item in Text(item.rawValue).tag(item) }
        }.labelsHidden()
        if width >= 700 {
            control.pickerStyle(.segmented).fixedSize()
        } else {
            control.pickerStyle(.menu).frame(width: 154)
        }
    }

    @ViewBuilder private func summary(_ selected: RoadmapFilter, count: Int) -> some View {
        switch selected {
        case .scheduled, .unscheduled:
            let minutes = rows.reduce(0) {
                $0 + (selected == .unscheduled ? $1.unscheduledMinutes : $1.remainingMinutes - $1.unscheduledMinutes)
            }
            Text("\(Display.minutes(minutes)) estimated").font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
        case .attention:
            InfoTag("\(count) to review", symbol: "exclamationmark.triangle", color: count == 0 ? .mutedInk : .amber)
        case .dates:
            Text(count == 1 ? "1 open item" : "\(count) open items").font(.callout).foregroundStyle(.mutedInk)
        case .done:
            Text("\(count) finished").font(.callout).foregroundStyle(.mutedInk)
        }
    }
}

extension RoadmapEntry {
    var linksTask: Bool {
        if case .milestone(let mark) = self { return mark.taskID != nil }
        return false
    }
}

struct RoadmapEntryButton: View {
    @EnvironmentObject private var model: Workspace
    let row: RoadmapProject
    let entry: RoadmapEntry
    let showProject: Bool
    let compact: Bool
    let reserveLink: Bool
    let edit: (RoadmapDraft) -> Void
    var close: () -> Void = {}
    @State private var hovering = false

    private var available: Bool {
        if case .milestone = entry { return true }
        return model.enabled(.tasks)
    }
    private var descriptor: (String, String, Color) {
        switch entry {
        case .milestone: return ("Milestone", "diamond.fill", .iris)
        case .deadline: return ("Deadline", "flag.fill", .amber)
        case .task(let task):
            if task.isDone { return ("Finished", "checkmark.circle.fill", .good) }
            if task.day == nil { return ("Unscheduled", "tray", .mutedInk) }
            return ("Planned", "calendar", row.color)
        }
    }
    private var date: Date? {
        if case .milestone(let item) = entry { return item.completedAt ?? item.day }
        return entry.date
    }

    var body: some View {
        HStack(spacing: 6) {
            Button {
                close()
                switch entry {
                case .milestone(let value): edit(RoadmapDraft(row, original: value))
                case .deadline(let task), .task(let task): model.editTask(task)
                }
            } label: {
                HStack(spacing: 10) {
                    if !compact {
                        VStack(spacing: 4) {
                            Image(systemName: descriptor.1).font(.system(size: 13, weight: .medium))
                            Text(descriptor.0).font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(descriptor.2)
                        .frame(width: 77, height: 44)
                        .background(descriptor.2.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            if compact {
                                Image(systemName: descriptor.1).foregroundStyle(descriptor.2).help(descriptor.0)
                            }
                            Text(entry.title).lineLimit(compact ? 2 : 1).multilineTextAlignment(.leading)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(hovering && available ? .brand : .ink)
                        }
                        TagFlow(gap: 5) {
                            if showProject {
                                InfoTag(row.project.name, symbol: "folder", color: row.color, dense: true)
                            }
                            metadata
                        }
                    }
                    Spacer(minLength: 2)
                    VStack(alignment: .trailing, spacing: 3) {
                        if let date {
                            Text(RoadmapDate.brief(date, relativeTo: row.today)).font(.system(size: 12.5, weight: .medium))
                                .lineLimit(1).monospacedDigit()
                        }
                        switch entry {
                        case .task(let task), .deadline(let task):
                            if !task.isDone {
                                HStack(spacing: 6) {
                                    if let minute = task.minute { Text(Display.time(minute)) }
                                    Text(Display.minutes(task.duration)).frame(width: 54, alignment: .trailing)
                                }.font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                            }
                        case .milestone: EmptyView()
                        }
                    }.fixedSize()
                }.padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(!available)
            .onHover { hovering = $0 }
            .help(available ? "Open \(entry.title)" : entry.title)
            // A linked milestone uses a second action. Keep the date and
            // the outer control on their own axes for every visible row.
            actions.frame(width: reserveLink ? 62 : 28, alignment: .trailing)
        }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            if case .milestone(let mark) = entry {
                if let task = row.task(for: mark), model.enabled(.tasks) {
                    IconButton("Open linked task", "link") {
                        close()
                        model.editTask(task)
                    }.help("Open \(task.title)")
                }
                IconButton(mark.isDone ? "Reopen milestone" : "Complete milestone", mark.isDone ? "checkmark.circle.fill" : "circle") {
                    close()
                    if model.write({ try RoadmapService(database: $0).setCompleted(mark, in: row.project, done: !mark.isDone) }) {
                        model.toast(mark.isDone ? "Milestone reopened" : "Milestone complete")
                    }
                }
            } else {
                Image(systemName: "chevron.right").font(.caption.weight(.medium)).foregroundStyle(.mutedInk)
                    .frame(width: 28).opacity(available ? 1 : 0).accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private var metadata: some View {
        switch entry {
        case .milestone(let value):
            if let issue = row.issue(for: value) {
                InfoTag(issue.label, symbol: "exclamationmark.triangle", color: issue.color, dense: true).layoutPriority(1)
            }
            if let task = row.task(for: value), !compact || row.issue(for: value) == nil {
                Text(task.title).lineLimit(1).font(.callout).foregroundStyle(.mutedInk).help(task.title)
            }
        case .deadline(let task), .task(let task):
            if let issue = row.issue(for: task) {
                InfoTag(issue.label, symbol: "exclamationmark.triangle", color: issue.color, dense: true).layoutPriority(1)
            }
            if !task.isDone {
                if case .deadline = entry, let plan = task.day {
                    InfoTag("Planned \(RoadmapDate.brief(plan, relativeTo: row.today, inline: true))", symbol: "calendar", dense: true)
                } else if case .task = entry, let due = task.deadline {
                    InfoTag("Due \(RoadmapDate.brief(due, relativeTo: row.today, inline: true))", symbol: "flag", color: .amber, dense: true)
                }
            }
        }
    }
}
