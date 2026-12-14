import SwiftUI
import DaymarkCore

struct ReminderReview: View {
    private enum Scope { case all, selected, copied }
    @EnvironmentObject private var model: Workspace
    @Bindable var flow: ReminderFlow
    let list: ReminderListChoice
    let review: ReminderImport.Review
    @State private var query = ""
    @State private var scope: Scope = .all
    @State private var confirmingChange = false

    var body: some View {
        let rows = review.rows.filter { value in
            if scope == .selected && !flow.selected.contains(value.id) { return false }
            if scope == .copied && value.match != .copied { return false }
            return query.isEmpty || value.reminder.title.localizedStandardContains(query)
        }
        let count = review.rows.lazy.filter { $0.match == .copied }.count
        return VStack(alignment: .leading, spacing: 12) {
            source
            if review.rows.isEmpty {
                EmptyPanel("All caught up", symbol: "checkmark.circle", message: "This list has no pending reminders.")
                    .panel()
            } else {
                settings
                HStack(spacing: 10) {
                    Picker("Reminders", selection: $scope) {
                        Text("All \(review.rows.count)").tag(Scope.all)
                        Text("Selected \(flow.selected.count)").tag(Scope.selected)
                        Text("Copied \(count)").tag(Scope.copied)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 310, alignment: .leading)
                    .onChange(of: scope) { query = "" }
                    Spacer(minLength: 0)
                    TextField("Find a reminder", text: $query).frame(maxWidth: 180)
                }
                if rows.isEmpty {
                    let empty = query.isEmpty ? scope == .selected ? "Nothing selected" : "No previous copies" : "No matching reminders"
                    EmptyPanel(empty, symbol: "checklist", message: query.isEmpty ? "Choose All to see this list." : "Try a shorter search.")
                        .panel()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { row in
                                VStack(spacing: 0) {
                                    ReminderReviewRow(row: row, timing: flow.timing, selected: $flow.selected)
                                    if row.id != rows.last?.id { Divider().padding(.leading, 38) }
                                }
                            }
                        }
                    }.id(scope).panel(padding: 4)
                }
                HStack(spacing: 15) {
                    let available = ReminderImport.selectionLimit - flow.selected.count
                    let eligible = rows.lazy.filter { $0.suggested && !flow.selected.contains($0.id) }
                    Button("Select new") {
                        let ids = Array(eligible.prefix(max(0, available)).map(\.id))
                        flow.selected.formUnion(ids)
                    }
                        .disabled(eligible.isEmpty || available <= 0)
                        .help("Include visible new reminders up to the limit. Select title matches and date warnings individually.")
                    Button("Clear all") { flow.selected = [] }
                        .disabled(flow.selected.isEmpty)
                        .help("Clear all choices, including hidden selections")
                    Spacer(minLength: 0)
                    if flow.cleared > 0 {
                        Label(flow.cleared == 1 ? "One changed item deselected" : "\(flow.cleared) changed items deselected",
                              systemImage: "arrow.clockwise").foregroundStyle(.amber)
                    } else if scope != .selected || !query.isEmpty {
                        let hidden = flow.selected.count - rows.lazy.filter { flow.selected.contains($0.id) }.count
                        if hidden > 0 {
                            Button("\(hidden) selected outside this view") { query = ""; scope = .selected }
                        } else if rows.contains(where: { $0.match == .sameTitle || $0.match == .repeatedTitle }) {
                            Text("Select title matches individually").foregroundStyle(.mutedInk)
                        }
                    }
                }
                .font(.callout).buttonStyle(.plain).foregroundStyle(.brand)
            }
        }
        .onChange(of: flow.cleared) {
            if flow.cleared > 0 { scope = .all; query = "" }
        }
        .confirmationDialog("Clear your selection to choose another list?", isPresented: $confirmingChange) {
            Button("Clear and choose a list") { flow.chooseList(model) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var source: some View {
        HStack(spacing: 12) {
            Button("Lists", systemImage: "chevron.left") {
                if flow.selected.isEmpty { flow.chooseList(model) }
                else { confirmingChange = true }
            }.fixedSize()
            VStack(alignment: .leading, spacing: 2) {
                Text(list.name).font(.title2.weight(.semibold)).lineLimit(1).help(list.name)
                if !list.account.isEmpty {
                    Text(list.account).font(.caption).foregroundStyle(.mutedInk).lineLimit(1).help(list.account)
                }
            }
            Spacer(minLength: 0)
            InfoTag("Reminders", symbol: "list.bullet.circle", color: .brand).fixedSize()
            IconButton("Refresh reminders and check for existing tasks", "arrow.clockwise") {
                flow.load(list, workspace: model)
            }
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 15) {
                if model.enabled(.projects) {
                    target
                    Divider().frame(height: 30)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Label("Use due dates as", systemImage: "calendar").font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
                    Picker("Use due dates as", selection: $flow.timing) {
                        ForEach(ReminderImport.Timing.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }.labelsHidden().pickerStyle(.segmented)
                }.frame(minWidth: 270, maxWidth: .infinity, alignment: .leading)
            }
            Text(hint).font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.panel(padding: 13)
    }

    private var hint: String {
        switch flow.timing {
        case .deadline: return "Deadlines leave tasks in the Inbox. Times and alerts stay in Reminders."
        case .planned: return "Planned days appear in Planner. Times and alerts stay in Reminders."
        case .omit: return "Tasks go to the Inbox. Dates, times and alerts stay in Reminders."
        }
    }

    private var target: some View {
        let projects = model.projects.filter { !$0.archived }
        let counts = Dictionary(grouping: projects, by: { $0.name.lowercased() })
        return VStack(alignment: .leading, spacing: 5) {
            Label("Project", systemImage: "folder").font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
            Picker("Project", selection: $flow.projectID) {
                Text("No project").tag(nil as UUID?)
                if let id = flow.projectID, !projects.contains(where: { $0.id == id }) {
                    Text("Unavailable").tag(Optional(id))
                }
                ForEach(projects) { project in
                    let repeated = (counts[project.name.lowercased()]?.count ?? 0) > 1
                    let title = repeated ? "\(project.name) (\(project.id.uuidString.prefix(6)))" : project.name
                    Text(title).lineLimit(1).truncationMode(.middle).tag(Optional(project.id))
                }
            }
            .labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
        }.frame(minWidth: 120, maxWidth: 185, alignment: .leading)
    }
}

private struct ReminderReviewRow: View {
    let row: ReminderImport.Row
    let timing: ReminderImport.Timing
    @Binding var selected: Set<UUID>
    @State private var comparing = false
    private var value: ReminderCandidate { row.reminder }
    private var included: Bool { selected.contains(row.id) }
    private var available: Bool { included || selected.count < ReminderImport.selectionLimit }
    private var name: String { value.title.isEmpty ? "Untitled reminder" : value.title }

    var body: some View {
        HStack(spacing: 9) {
            if row.canCopy {
                Toggle(isOn: Binding(get: { included }, set: { next in
                    if next && available { selected.insert(row.id) }
                    if !next { selected.remove(row.id) }
                })) { summary.padding(.leading, 5) }
                .toggleStyle(.checkbox).disabled(!available)
            } else {
                HStack(spacing: 11) {
                    Image(systemName: row.match == .copied ? "checkmark.circle.fill" : "minus.circle")
                        .font(.system(size: 14)).foregroundStyle(.mutedInk).frame(width: 15)
                    summary
                }
            }
            if !row.existing.isEmpty {
                Button("Compare") { comparing = true }
                    .buttonStyle(.plain).foregroundStyle(.brand).font(.callout).fixedSize()
                    .accessibilityLabel("Compare with existing tasks for " + name)
                    .popover(isPresented: $comparing) { ReminderMatches(row: row) }
            }
            dateLabel.fixedSize().frame(minWidth: 127, alignment: .trailing)
        }
        .padding(.vertical, 8).padding(.horizontal, 11).frame(minHeight: 50)
        .background(included ? Color.brand.opacity(0.055) : .clear, in: RoundedRectangle(cornerRadius: 12))
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).fontWeight(.medium).lineLimit(2).multilineTextAlignment(.leading)
                .foregroundStyle(row.canCopy ? Color.ink : .mutedInk)
            tags
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()).help(name)
    }

    @ViewBuilder private var tags: some View {
        if row.match != .new || value.priority > 0 || value.repeats || value.dateIssue {
            TagFlow(gap: 5) {
                switch row.match {
                case .copied: InfoTag("Already copied", symbol: "checkmark", color: .mutedInk, dense: true)
                case .sameTitle: InfoTag("Same title in Tasks", symbol: "doc.on.doc", color: .amber, dense: true)
                case .repeatedTitle: InfoTag("Same title in list", symbol: "doc.on.doc", color: .amber, dense: true)
                case .invalid: InfoTag(value.title.isEmpty ? "Needs a title" : "Title too long", color: .coral, dense: true)
                case .new: EmptyView()
                }
                if row.canCopy {
                    if value.dateIssue { InfoTag("Date unavailable", symbol: "calendar", color: .amber, dense: true) }
                    if value.priority > 0 {
                        InfoTag(["", "Low", "Medium", "High"][value.priority], symbol: "flag.fill",
                                color: value.priority == 3 ? .coral : value.priority == 2 ? .amber : .mutedInk, dense: true)
                    }
                    if value.repeats {
                        InfoTag("Copy once", symbol: "repeat", color: .tide, dense: true)
                    }
                }
            }
        }
    }

    @ViewBuilder private var dateLabel: some View {
        if let day = value.day {
            let date = day.formatted(date: .abbreviated, time: .omitted)
            VStack(alignment: .trailing, spacing: 4) {
                if !row.canCopy || timing == .omit {
                    Text(date).font(.callout).foregroundStyle(.mutedInk).strikethrough(row.canCopy)
                } else if timing == .deadline {
                    InfoTag("Due " + date, symbol: "flag", color: .iris, dense: true)
                } else {
                    InfoTag(date, symbol: "calendar", dense: true)
                }
                if let minute = value.minute {
                    Text(Display.time(minute) + (row.canCopy ? " omitted" : ""))
                        .font(.caption).monospacedDigit().foregroundStyle(.mutedInk)
                }
            }
        } else {
            Text("No date").font(.callout).foregroundStyle(.mutedInk)
        }
    }
}
