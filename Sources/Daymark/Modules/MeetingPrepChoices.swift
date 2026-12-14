import SwiftUI
import DaymarkCore

struct MeetingPrepChoices: View {
    enum Group: String, CaseIterable {
        case tasks = "Open tasks", decisions = "Decisions", notes = "Notes"
    }

    @EnvironmentObject private var model: Workspace
    @Binding var input: MeetingPrep
    let excluding: UUID
    @State private var group = Group.tasks
    @State private var search = ""
    @State private var related = [Note]()
    @State private var suggested = Set<UUID>()

    private struct Scope: Equatable {
        let revision: Int
        let project: UUID?
        let tasks: [UUID]
    }

    private var groups: [Group] { Group.allCases.filter { $0 != .tasks || model.enabled(.tasks) } }
    private var current: Group { groups.contains(group) ? group : .decisions }
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let decisions = input.noteIDs.filter { model.item(Note.self, id: $0)?.decision != nil }.count
            HStack(spacing: 12) {
                Picker("Agenda links", selection: Binding(get: { current }, set: { group = $0; search = "" })) {
                    ForEach(groups, id: \.self) { item in
                        let count = item == .tasks ? input.taskIDs.count : item == .decisions ? decisions : input.noteIDs.count - decisions
                        Text(item.rawValue + (count > 0 ? "  ✓ \(count)" : ""))
                            .accessibilityLabel("\(item.rawValue), \(count) selected").tag(item)
                    }
                }.labelsHidden().pickerStyle(.segmented).help("Checkmarks show how many links you selected in each section.")
                TextField("Find a title", text: $search).frame(minWidth: 130, maxWidth: .infinity)
                    .accessibilityLabel("Search \(current.rawValue.lowercased())")
            }
            if current == .tasks {
                let tasks = Array(model.tasks.lazy.filter { item in
                    !item.isDone && (input.projectID == nil || item.projectID == input.projectID) &&
                    (query.isEmpty || item.title.localizedStandardContains(query))
                }.prefix(101))
                choices(tasks, selection: $input.taskIDs, empty: "No open tasks") { item in
                    VStack(alignment: .leading, spacing: 4) {
                        title(item.title)
                        TagFlow {
                            InfoTag(item.progressLabel, symbol: "checklist", color: .tide, dense: true)
                            if let due = item.deadline {
                                InfoTag("Due " + due.formatted(date: .abbreviated, time: .omitted), symbol: "flag",
                                        color: due < Calendar.current.startOfDay(for: model.now) ? .coral : .mutedInk, dense: true)
                            }
                            if input.projectID == nil, model.enabled(.projects), let id = item.projectID,
                               let project = model.item(Project.self, id: id) {
                                InfoTag(project.name, symbol: "folder", color: .project(project.tint), dense: true)
                            }
                        }
                    }
                }
            } else {
                let index = current == .decisions ? model.decisions : nil
                let source = index?.latest ?? model.items(Note.self)
                let matches: (Note) -> Bool = { note in
                    guard note.id != excluding else { return false }
                    if let index {
                        guard index.state(of: note) == .current else { return false }
                    } else if note.decision != nil { return false }
                    return query.isEmpty || note.title.localizedStandardContains(query) ||
                        note.decision?.topic.localizedStandardContains(query) == true
                }
                let first = Array(related.lazy.filter(matches).prefix(101))
                let notes = first + source.lazy.filter { !suggested.contains($0.id) && matches($0) }.prefix(101 - first.count)
                choices(notes, selection: $input.noteIDs, empty: current == .decisions ? "No current decisions" : "No other notes") { note in
                    VStack(alignment: .leading, spacing: 4) {
                        title(note.title)
                        TagFlow {
                            if suggested.contains(note.id) {
                                InfoTag("Linked work", symbol: "link", color: .tide, dense: true)
                            }
                            if let value = note.decision {
                                InfoTag(value.topic, symbol: "checkmark.seal", color: .good, dense: true)
                                InfoTag("v\(value.number)", color: .mutedInk, dense: true)
                                if let day = value.reviewOn {
                                    InfoTag("Review " + day.formatted(date: .abbreviated, time: .omitted),
                                            symbol: "calendar", color: .amber, dense: true)
                                }
                            } else {
                                InfoTag(note.origin, symbol: "doc.text", color: .iris, dense: true)
                                InfoTag(note.updatedAt.formatted(date: .abbreviated, time: .omitted),
                                        symbol: "clock", color: .mutedInk, dense: true)
                            }
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: Scope(revision: model.revision, project: model.enabled(.projects) ? input.projectID : nil,
                        tasks: model.enabled(.tasks) ? input.taskIDs : [])) {
            related = []
            suggested = []
            let request = input
            guard model.enabled(.tasks), request.projectID != nil || !request.taskIDs.isEmpty else { return }
            do {
                let revision = model.revision
                try await model.prepareSearchRecords(Note.self, for: revision)
                try await model.prepareSearchRecords(WorkItem.self, for: revision)
                let notes = model.items(Note.self)
                let tasks = model.tasks
                let job = Task.detached { request.suggestedReading(notes: notes, tasks: tasks) }
                let matches = await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
                try Task.checkCancellation()
                related = matches
                suggested = Set(matches.map(\.id))
            } catch is CancellationError { return }
            catch { model.report(error) }
        }
    }

    private func title(_ value: String) -> some View {
        Text(value).lineLimit(2).fontWeight(.medium).multilineTextAlignment(.leading).help(value)
    }

    @ViewBuilder private func choices<Item: Record, Row: View>(
        _ items: [Item], selection: Binding<[UUID]>, empty: String, @ViewBuilder row: @escaping (Item) -> Row
    ) -> some View {
        if items.isEmpty {
            EmptyPanel(query.isEmpty ? empty : "No matching titles", symbol: "link",
                       message: query.isEmpty ? "You can prepare an agenda with just the question." : "Try a shorter search or a different section.")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    if selection.wrappedValue.count == MeetingPrep.limit {
                        Text(current == .tasks ? "Eight tasks selected" : "Eight notes and decisions selected")
                            .font(.caption).foregroundStyle(.mutedInk)
                    }
                    ForEach(items.prefix(100)) { item in
                        let selected = selection.wrappedValue.contains(item.id)
                        Button {
                            if selected { selection.wrappedValue.removeAll { $0 == item.id } }
                            else { selection.wrappedValue.append(item.id) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.system(size: 17))
                                    .foregroundStyle(selected ? Color.brand : .mutedInk)
                                row(item).frame(maxWidth: .infinity, alignment: .leading)
                            }.padding(.horizontal, 11).padding(.vertical, 8)
                                .background(.paper, in: RoundedRectangle(cornerRadius: 11))
                                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(selected ? Color.brand : .line))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityValue(selected ? "Selected" : "Not selected")
                            .disabled(!selected && selection.wrappedValue.count >= MeetingPrep.limit)
                    }
                    if items.count > 100 { Text("Search to narrow the results.").font(.caption).foregroundStyle(.mutedInk) }
                }.padding(1)
            }.id(current).scrollIndicators(.never)
        }
    }
}
