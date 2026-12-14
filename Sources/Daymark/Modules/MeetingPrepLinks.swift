import SwiftUI
import DaymarkCore

/// These tasks are context. They remain separate from new commitments.
struct MeetingPrepContext: View {
    @EnvironmentObject private var model: Workspace
    let note: Note
    let links: MeetingPrepLinks
    let select: ((UUID) -> Void)?
    let addAction: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Meeting plan", systemImage: "list.clipboard").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("Add action…", systemImage: "plus", action: addAction)
                    .disabled((note.meeting?.actions.count ?? 0) >= MeetingRecord.maximumActions)
                    .help("Add follow-up actions to this note")
            }
            if model.enabled(.projects), let id = links.projectID {
                group("Project") {
                    if let project = model.item(Project.self, id: id), !project.archived {
                        Button { model.go(.projects, id: id) } label: {
                            InfoTag(project.name, symbol: "folder", color: .project(project.tint))
                        }.buttonStyle(.plain).accessibilityLabel("Open project " + project.name)
                    } else {
                        InfoTag("Project unavailable", symbol: "folder", color: .amber)
                    }
                }
            }
            if model.enabled(.tasks), !links.taskIDs.isEmpty {
                group("Tasks") {
                    ForEach(links.taskIDs, id: \.self) { id in
                        if let task = model.item(WorkItem.self, id: id) {
                            Button { model.editTask(task) } label: {
                                InfoTag(task.title, symbol: task.isDone ? "checkmark.circle.fill" : "checklist",
                                        color: task.isDone ? .good : .tide)
                            }.buttonStyle(.plain).accessibilityLabel("Open task " + task.title)
                                .accessibilityValue(task.progressLabel)
                        } else { InfoTag("Task unavailable", symbol: "circle.dashed", color: .amber) }
                    }
                }
            }
            if !note.links.isEmpty {
                group("Reading") {
                    ForEach(note.links.prefix(MeetingPrep.limit), id: \.self) { id in
                        if let reading = model.item(Note.self, id: id) {
                            Button {
                                if let select { select(id) } else { model.go(.library, id: id) }
                            } label: {
                                if let decision = reading.decision {
                                    let state = model.decisions.state(of: reading)
                                    InfoTag("v\(decision.number)  " + reading.title, symbol: "checkmark.seal",
                                            color: state == .current ? .good : .mutedInk)
                                } else { InfoTag(reading.title, symbol: "doc.text", color: .iris) }
                            }.buttonStyle(.plain).accessibilityLabel("Read " + reading.title)
                            if reading.decision != nil && model.decisions.state(of: reading) != .current {
                                DecisionStatus(note: reading, index: model.decisions)
                            }
                        } else { InfoTag("Note unavailable", symbol: "doc", color: .amber) }
                    }
                    if note.links.count > MeetingPrep.limit {
                        InfoTag("+\(note.links.count - MeetingPrep.limit) related notes", color: .mutedInk)
                    }
                }
            }
        }.panel(padding: 12)
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                .frame(width: 57, alignment: .leading).padding(.top, 4)
            TagFlow { content() }
        }
    }
}

struct MeetingPrepLinkEditor: View {
    @EnvironmentObject private var model: Workspace
    @Binding var draft: MeetingDraft
    let links: MeetingPrepLinks

    var body: some View {
        HStack(spacing: 8) {
            Text("Agenda").fontWeight(.medium).frame(width: 100, alignment: .leading)
            if let id = links.projectID, model.enabled(.projects) {
                InfoTag(model.item(Project.self, id: id)?.name ?? "Missing project", symbol: "folder", color: .brand)
            }
            if !links.taskIDs.isEmpty && model.enabled(.tasks) {
                InfoTag(links.taskIDs.count == 1 ? "1 task" : "\(links.taskIDs.count) tasks",
                        symbol: "checklist", color: .tide).fixedSize()
            }
            Spacer(minLength: 0)
            Menu("Manage…") {
                if let id = links.projectID, model.enabled(.projects) {
                    let name = model.item(Project.self, id: id)?.name ?? "Missing project"
                    Button("Unlink " + name) { draft.removeAgendaProject() }
                }
                if model.enabled(.tasks) {
                    ForEach(links.taskIDs, id: \.self) { id in
                        let title = model.item(WorkItem.self, id: id)?.title ?? "Missing task"
                        Button("Unlink " + title) { draft.removeAgendaTask(id) }
                    }
                }
                Divider()
                Button("Remove plan and keep agenda text") { draft.clearAgendaLinks() }
            }.fixedSize().help("Manage project and task links. Related notes are listed below.")
        }
    }
}

/// Align plain timed prompts without keeping a second copy of the question.
/// Edited Markdown and wiki links continue through the regular Library reader.
struct MeetingPrepAgenda: View {
    let source: String
    let rows: [(minutes: Int, prompt: String)]
    @State private var raw = false

    init?(_ meeting: MeetingRecord) {
        guard meeting.preparation != nil, meeting.agenda.utf8.count <= 12_000 else { return nil }
        let lines = meeting.agenda.components(separatedBy: "\n\n")
        guard (2...4).contains(lines.count) else { return nil }
        var result = [(Int, String)]()
        for line in lines {
            let parts = line.components(separatedBy: " min**  ")
            guard parts.count == 2, let minutes = Int(parts[0].dropFirst(2)), (1...180).contains(minutes),
                  parts[0] == "**\(minutes)", !parts[1].isEmpty,
                  !parts[1].contains(where: { $0.isNewline || "*_`[]<>".contains($0) }) else { return nil }
            result.append((minutes, parts[1]))
        }
        source = meeting.agenda
        rows = result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Agenda", systemImage: "list.bullet").font(.system(size: 14, weight: .semibold))
            if raw { ReadingSource(text: source).id(source) }
            else {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(rows.indices, id: \.self) { index in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("\(rows[index].minutes) min").monospacedDigit().fontWeight(.semibold)
                                .frame(width: 58, alignment: .leading)
                            Text(rows[index].prompt).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }.font(.system(size: 14)).textSelection(.enabled)
            }
            Button(raw ? "Show formatted text" : "Show source",
                   systemImage: raw ? "text.alignleft" : "chevron.left.forwardslash.chevron.right") { raw.toggle() }
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk).buttonStyle(.plain)
                .frame(minHeight: 24)
        }
    }
}
