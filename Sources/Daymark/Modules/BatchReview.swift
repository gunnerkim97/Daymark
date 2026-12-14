import SwiftUI
import DaymarkCore

struct BatchReview: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.isEnabled) private var enabled
    let plan: BatchPlan
    @Binding var selected: Set<Int>
    let issue: String?
    let back: () -> Void
    let cancel: () -> Void
    let refresh: () -> Void
    let update: (BatchPlan, Int) -> Void
    let accept: () -> Void

    private enum Filter { case all, selected, skipped }
    @State private var filter: Filter = .all
    @State private var expanded = Set<Int>()
    @State private var editing: BatchRow?
    @State private var cursor: Int?
    @State private var changed = false
    @State private var confirmReset = false
    @FocusState private var focused: Bool

    private var visible: [BatchRow] {
        plan.rows.filter {
            switch filter {
            case .all: return true
            case .selected: return selected.contains($0.line)
            case .skipped: return !selected.contains($0.line)
            }
        }
    }

    var body: some View {
        Group {
            if let editing {
                BatchEditRow(row: editing, plan: plan, cancel: { self.editing = nil }) { revised in
                    update(revised, editing.line)
                    changed = true
                    self.editing = nil
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    cards
                    if let issue {
                        HStack(spacing: 10) {
                            BatchWarning(issue: issue)
                            Spacer(minLength: 4)
                            Button("Refresh", action: refresh).keyboardShortcut("r", modifiers: .command)
                        }
                    }
                    Divider()
                    footer
                }
                .confirmationDialog("Return to the original list?", isPresented: $confirmReset, titleVisibility: .visible) {
                    Button("Return to list", role: .destructive, action: back)
                } message: {
                    Text("This resets edits and selections made during review.")
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("Review tasks").font(.title2.weight(.semibold))
            Spacer(minLength: 4)
            Picker("Show", selection: $filter) {
                Text("All \(plan.rows.count)").tag(Filter.all)
                Text("Selected \(selected.count)").tag(Filter.selected)
                Text("Skipped \(plan.rows.count - selected.count)").tag(Filter.skipped)
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            .onChange(of: filter) { cursor = visible.first?.line; focused = true }
            Menu {
                Button("Select all available") {
                    selected = Set(plan.rows.filter { $0.problem == nil }.map(\.line))
                }.keyboardShortcut("a", modifiers: .command)
                Button("Clear selection") { selected = [] }
                Button("Use suggested selection") { selected = Set(plan.rows.filter(\.selected).map(\.line)) }
                Divider()
                Button("Refresh matches", action: refresh)
            } label: { Image(systemName: "ellipsis.circle").font(.system(size: 16)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Selection and refresh").accessibilityLabel("Selection and refresh")
        }
    }

    private var cards: some View {
        let rows = visible
        let ids = rows.map(\.line)
        let colors = Dictionary(uniqueKeysWithValues: model.projects.map { ($0.id, Color.project($0.tint)) })
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 9) {
                    ForEach(rows) { row in
                        BatchCard(row: row, tint: row.projectID.flatMap { colors[$0] } ?? .iris,
                                  included: selected.contains(row.line),
                                  highlighted: focused && cursor == row.line,
                                  expanded: expanded.contains(row.line),
                                  toggle: { toggle(row) },
                                  reveal: { reveal(row) },
                                  edit: { cursor = row.line; editing = row })
                            .id(row.line)
                    }
                }.padding(2)
            }
            .scrollIndicators(.never)
            .overlay {
                if rows.isEmpty {
                    EmptyPanel(filter == .selected ? "No tasks selected" : "Nothing skipped",
                               symbol: filter == .selected ? "square" : "checkmark.square",
                               message: "Choose All to review the entire list.")
                }
            }
            .focusable().focusEffectDisabled().focused($focused)
            .task(id: enabled) {
                guard enabled else { return }
                if !ids.contains(cursor ?? -1) { cursor = ids.first }
                // AppKit releases the previous text editor after this page
                // appears. Assign focus once that transition has settled.
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled else { return }
                focused = true
                if let cursor { proxy.scrollTo(cursor) }
            }
            .onChange(of: ids) { old, new in
                if let cursor, !new.contains(cursor) {
                    let index = old.firstIndex(of: cursor) ?? 0
                    self.cursor = new.indices.contains(index) ? new[index] : new.last
                } else if cursor == nil { cursor = new.first }
            }
            .onChange(of: cursor) { if let cursor { proxy.scrollTo(cursor) } }
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .space, .return]) { key in
                guard key.modifiers.intersection([.command, .option, .control]).isEmpty,
                      let index = rows.firstIndex(where: { $0.line == cursor }) else { return .ignored }
                let row = rows[index]
                switch key.key {
                case .upArrow: cursor = rows[max(index - 1, 0)].line
                case .downArrow: cursor = rows[min(index + 1, rows.count - 1)].line
                case .leftArrow: expanded.remove(row.line)
                case .rightArrow: expanded.insert(row.line)
                case .space: toggle(row)
                case .return: editing = row
                default: return .ignored
                }
                return .handled
            }
        }
    }

    private func toggle(_ row: BatchRow) {
        guard row.problem == nil else { editing = row; return }
        focused = true
        cursor = row.line
        if selected.contains(row.line) { selected.remove(row.line) }
        else { selected.insert(row.line) }
    }

    private func reveal(_ row: BatchRow) {
        focused = true
        cursor = row.line
        if expanded.contains(row.line) { expanded.remove(row.line) }
        else { expanded.insert(row.line) }
    }

    private var footer: some View {
        let total = plan.rows.filter { selected.contains($0.line) }.reduce(0) { $0 + $1.duration }
        let defaultSelection = Set(plan.rows.filter(\.selected).map(\.line))
        let action = selected.isEmpty ? "Add tasks" : selected.count == 1 ? "Add 1 task" : "Add \(selected.count) tasks"
        return HStack(spacing: 12) {
            Button("List", systemImage: "chevron.left") {
                if changed || selected != defaultSelection { confirmReset = true }
                else { back() }
            }
            .buttonStyle(.plain).foregroundStyle(.brand)
            Spacer(minLength: 4)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    BatchShortcut(key: "Space", label: "Select")
                    BatchShortcut(key: "↩", label: "Edit")
                }.fixedSize()
                EmptyView()
            }
            Spacer(minLength: 4)
            if !selected.isEmpty {
                Label(Display.minutes(total), systemImage: "timer")
                    .monospacedDigit().foregroundStyle(.mutedInk).help("Estimated time for selected tasks")
            }
            Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
            Button(action, action: accept)
                .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                .help("Add selected tasks (⌘Return)")
                .disabled(selected.isEmpty || !model.enabled(.tasks))
        }
    }
}

private struct BatchCard: View {
    let row: BatchRow
    let tint: Color
    let included: Bool
    let highlighted: Bool
    let expanded: Bool
    let toggle: () -> Void
    let reveal: () -> Void
    let edit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Button(action: toggle) {
                    HStack(alignment: .top, spacing: 11) {
                        Image(systemName: row.problem != nil ? "square.and.pencil" : included ? "checkmark.square.fill" : "square")
                            .font(.system(size: 16))
                            .foregroundStyle(included ? Color.brand : .mutedInk)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 7) {
                            Text(verbatim: row.title)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(included ? Color.ink : .mutedInk)
                                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            BatchTags(row: row, tint: tint)
                            if let issue = row.problem { BatchWarning(issue: issue) }
                            if row.checked || row.duplicate != nil {
                                TagFlow {
                                    if row.checked {
                                        InfoTag(included ? "Add as open" : "Already checked", symbol: "checkmark.circle",
                                                color: included ? .good : .mutedInk, dense: true)
                                    }
                                    if let match = row.duplicate {
                                        InfoTag(row.matches == 0 ? "Repeated in list" : match, symbol: "square.on.square", color: .amber, dense: true).help(match)
                                    }
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(included ? "Selected" : "Skipped")
                .accessibilityHint(row.problem == nil ? "Press Space to include or skip this task." : "Edit to resolve the warning.")
                .help("Line \(row.line)\n\(row.source)")
                HStack(spacing: 4) {
                    if !row.steps.isEmpty {
                        Button(action: reveal) {
                            HStack(spacing: 5) {
                                Image(systemName: "checklist")
                                Text("\(row.steps.filter(\.isDone).count)/\(row.steps.count)").monospacedDigit()
                                Image(systemName: expanded ? "chevron.up" : "chevron.down").imageScale(.small)
                            }
                            .font(.callout).foregroundStyle(.mutedInk).frame(height: 28)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel((expanded ? "Hide" : "Show") + " \(row.steps.count) steps")
                        .help("Show checklist steps")
                    }
                    IconButton("Edit line \(row.line)", "pencil", action: edit)
                }.padding(.top, -5)
            }
            if expanded && !row.steps.isEmpty {
                Divider().padding(.leading, 27)
                ForEach(Array(row.steps.enumerated()), id: \.offset) { _, step in
                    Label(step.title, systemImage: step.isDone ? "checkmark.circle.fill" : "circle")
                        .font(.callout).foregroundStyle(step.isDone ? Color.good : .mutedInk)
                        .lineLimit(2).help(step.title).padding(.leading, 27)
                }
            }
        }
        .panel(padding: 13)
        .overlay {
            if highlighted {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .strokeBorder(.brand.opacity(0.75), lineWidth: 1.5).allowsHitTesting(false)
            }
        }
    }
}

struct BatchTags: View {
    let row: BatchRow
    let tint: Color
    var body: some View {
        TagFlow(gap: 5) {
            if !row.shortcuts { InfoTag("As written", color: .mutedInk, dense: true) }
            if let day = row.day {
                InfoTag(day.formatted(.dateTime.year().month().day()), symbol: "calendar", dense: true)
            } else {
                InfoTag("Inbox", symbol: "tray", color: .mutedInk, dense: true)
            }
            if let minute = row.minute { InfoTag(Display.time(minute), symbol: "clock", dense: true) }
            InfoTag(Display.minutes(row.duration), symbol: "timer", color: .mutedInk, dense: true)
            if let due = row.deadline {
                InfoTag("Due " + due.formatted(.dateTime.year().month().day()), symbol: "flag", color: .coral, dense: true)
            }
            if row.repetition != .never {
                InfoTag(row.repetition.rawValue.capitalized, symbol: "repeat", color: .iris, dense: true)
            }
            if row.priority > 0 {
                InfoTag(["", "Low", "Medium", "High"][row.priority], symbol: "flag.fill",
                        color: row.priority == 3 ? .coral : .amber, dense: true)
            }
            if let project = row.projectName { InfoTag(project, symbol: "folder.fill", color: tint, dense: true) }
            ForEach(Array(row.tags.prefix(3).enumerated()), id: \.offset) { _, text in
                InfoTag(text, symbol: "number", color: .tide, dense: true)
            }
            if row.tags.count > 3 { InfoTag("+\(row.tags.count - 3)", color: .tide, dense: true) }
        }
    }
}
