import SwiftUI
import DaymarkCore

extension Workspace {
    @discardableResult
    func changeTasks(_ action: TaskMutation, tasks: [WorkItem]) -> Bool {
        do {
            let receipt = try Triage(database: db).change(action, on: tasks)
            guard receipt.count > 0 else { toast("No changes needed"); return true }
            reload()
            let count = receipt.count
            toast(count == 1 ? "Task updated" : "\(count) tasks updated") { [weak self] in
                self?.write { try Triage(database: $0).undo(receipt) }
            }
            return true
        } catch {
            reload()
            report(error)
            return false
        }
    }
}

/// Keep bulk tools on one line. Date and tag edits have their own review
/// step. Quick moves change the planned day, leaving any deadline intact.
struct TaskSelectionBar: View {
    @EnvironmentObject private var model: Workspace
    let visible: [WorkItem]
    @Binding var selected: Set<UUID>
    let close: () -> Void
    @State private var edit: Change?
    @State private var checklist: PaperReturnSelection?
    @State private var date = Date()
    @State private var newTags = ""

    enum Change: String, Identifiable {
        case plan = "Plan for a day", deadline = "Set deadline", tags = "Add tags"
        var id: String { rawValue }
    }
    private var tasks: [WorkItem] { visible.filter { selected.contains($0.id) } }

    var body: some View {
        let rows = tasks
        let count = rows.count
        let done = rows.filter(\.isDone).count
        HStack(spacing: 10) {
            Button(count == visible.count && count > 0 ? "Clear" : "Select all") {
                selected = count == visible.count ? [] : Set(visible.map(\.id))
            }.buttonStyle(.plain).foregroundStyle(.brand).disabled(visible.isEmpty)
            Text("\(count) selected").foregroundStyle(.mutedInk).monospacedDigit()
            Spacer(minLength: 4)
            Group {
                Menu("Move") {
                    Button("Inbox", systemImage: "tray") { apply(.plan(nil)) }
                    Button("Today", systemImage: "calendar") { apply(.plan(model.now)) }
                    Button("Tomorrow", systemImage: "sunrise") { apply(.plan(Planner().addingDays(1, to: model.now))) }
                    Button("Choose day…", systemImage: "calendar.badge.plus") { date = model.now; edit = .plan }
                    Divider()
                    Button("No project") { apply(.project(nil)) }
                    ForEach(model.projects.filter { !$0.archived }) { project in
                        Button(project.name) { apply(.project(project.id)) }
                    }
                }.fixedSize()
                Menu("Edit") {
                    Button("Add tags…", systemImage: "tag") { newTags = ""; edit = .tags }
                    let allTags = Set(rows.flatMap(\.tags)).sorted()
                    if !allTags.isEmpty {
                        Menu("Remove tag", systemImage: "tag.slash") {
                            ForEach(allTags, id: \.self) { tag in Button(tag) { apply(.removeTags([tag])) } }
                        }
                    }
                    if done == 0 {
                        Menu("Progress", systemImage: "rectangle.split.3x1") {
                            ForEach(TaskProgress.allCases, id: \.self) { stage in
                                Button(stage.label, systemImage: stage.symbol) { apply(.progress(stage)) }
                            }
                        }
                    }
                    Menu("Priority", systemImage: "flag") {
                        ForEach(0...3, id: \.self) { level in
                            Button(["None","Low","Medium","High"][level]) { apply(.priority(level)) }
                        }
                    }
                    Menu("Duration", systemImage: "timer") {
                        ForEach([5,10,15,20,25,30,45,60,90,120], id: \.self) { n in
                            Button(Display.minutes(n)) { apply(.duration(n)) }
                        }
                    }
                    Divider()
                    Button("Set deadline…", systemImage: "calendar.badge.clock") { date = model.now; edit = .deadline }
                    Button("Clear deadline") { apply(.deadline(nil)) }.disabled(!rows.contains { $0.deadline != nil })
                    Divider()
                    PaperReturnAction(rows: rows, selected: selected) { checklist = $0 }
                    Button("Save as template…", systemImage: "square.on.square") {
                        model.modal = .templates(rows, model.activeProjectID)
                    }
                }.fixedSize()
                if done > 0 && done != count {
                    Menu("Status") {
                        Button("Complete \(count - done) open") { apply(.completed(true)) }
                        Button("Reopen \(done) done") { apply(.completed(false)) }
                    }.fixedSize()
                } else {
                    Button(count > 0 && done == count ? "Reopen" : "Complete") { apply(.completed(done == 0)) }
                        .buttonStyle(.borderedProminent)
                }
            }.disabled(count == 0)
        }.padding(.horizontal, 12).frame(minHeight: 42).background(.wash, in: RoundedRectangle(cornerRadius: 10))
        .sheet(item: $checklist) { selection in
            PaperReturnComposer(day: selection.day, initial: selection.tasks)
        }
        .popover(item: $edit, arrowEdge: .bottom) { change in
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(change.rawValue).font(.headline)
                    Spacer()
                    InfoTag(count == 1 ? "1 task" : "\(count) tasks", color: .mutedInk)
                }
                if change == .tags {
                    TextField("Tags separated by commas", text: $newTags)
                    let preview = LibraryDocuments.tags(newTags)
                    if !preview.isEmpty {
                        TagFlow {
                            ForEach(preview.prefix(5), id: \.self) { tag in InfoTag(tag, symbol: "number", color: .tide) }
                            if preview.count > 5 { InfoTag("+\(preview.count - 5)") }
                        }
                    }
                } else {
                    DatePicker("Day", selection: $date, displayedComponents: .date).datePickerStyle(.field)
                    Text(change == .plan ? "The new plan clears start times and keeps deadlines." :
                            "The new deadline leaves planned days and start times in place.")
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    Button("Cancel") { edit = nil }.keyboardShortcut(.cancelAction)
                    Button("Apply") {
                        switch change {
                        case .deadline: apply(.deadline(date))
                        case .plan: apply(.plan(date))
                        case .tags: apply(.addTags(LibraryDocuments.tags(newTags)))
                        }
                    }.keyboardShortcut(.defaultAction)
                        .disabled(rows.isEmpty || (change == .tags && LibraryDocuments.tags(newTags).isEmpty))
                }
            }.padding(18).frame(width: 326)
        }
    }

    private func apply(_ action: TaskMutation) {
        edit = nil
        if model.changeTasks(action, tasks: tasks) { close() }
    }
}
