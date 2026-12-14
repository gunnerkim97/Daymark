import DaymarkCore
import SwiftUI

/// Build a plain prompt with a small, explicitly chosen set of source
/// labels. Preparing a request never opens a profile or starts a run.
struct ProposalRequestSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var goal = ""
    @State private var query = ""
    @State private var picked = Set<String>()
    @State private var reviewed: ProposalPrompt?
    @State private var problem: String?
    @State private var composing = false

    private enum Source: Identifiable {
        case task(WorkItem), note(Note), project(Project)
        var id: String {
            switch self {
            case .task(let value): return "task." + value.id.uuidString
            case .note(let value): return "note." + value.id.uuidString
            case .project(let value): return "project." + value.id.uuidString
            }
        }
        var title: String {
            switch self {
            case .task(let value): return value.title
            case .note(let value): return value.title
            case .project(let value): return value.name
            }
        }
        var kind: ModuleID {
            switch self {
            case .task: return .tasks
            case .note: return .library
            case .project: return .projects
            }
        }
    }

    private var available: [Source] {
        var rows = [Source]()
        if model.enabled(.tasks) {
            rows += model.tasks.filter { !$0.isDone }.map(Source.task)
        }
        if model.enabled(.library) {
            rows += model.items(Note.self).filter {
                $0.meeting == nil && $0.decision == nil && $0.digest == nil
            }.map(Source.note)
        }
        if model.enabled(.projects) {
            rows += model.projects.filter { !$0.archived }.map(Source.project)
        }
        return rows
    }

    var body: some View {
        let records = available
        let selected = records.filter { picked.contains($0.id) }
        let available = selected.count == picked.count && model.enabled(.proposals)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(reviewed == nil ? "Prepare a request" : "Review the prompt").font(.title2.bold())
                Spacer(minLength: 4)
                InfoTag("Local draft", symbol: "lock", color: .tide)
            }
            if !available {
                ProposalBanner(message: "A selected source is unavailable. Close this request and choose the records again.")
                Spacer()
            } else if let reviewed {
                prompt(reviewed)
            } else {
                setup(records, selected: selected)
            }
            if let problem { ProposalBanner(message: problem) }
            Divider()
            HStack(spacing: 10) {
                if reviewed != nil && available {
                    Button("Edit request") { reviewed = nil }
                }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                if available {
                    if reviewed == nil {
                        Button("Preview prompt") { prepare(selected) }.buttonStyle(.borderedProminent)
                            .disabled(goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } else if model.enabled(.agents) {
                        Button("Open in Agents…") { composing = true }
                            .buttonStyle(.borderedProminent)
                            .help("Continue to the agent composer. You can still edit or cancel there.")
                    }
                }
            }
        }
        .padding(22).frame(width: 538, height: 500)
        .sheet(isPresented: $composing) {
            if let reviewed, available, model.enabled(.agents) {
                AgentComposer(draft: AgentRequest(prompt: reviewed.text))
            } else {
                Button("Close") { composing = false }.padding(22)
            }
        }
    }

    private func setup(_ records: [Source], selected: [Source]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What should the agent propose?").font(.headline)
            TextField("Move the print review earlier and prepare the handoff", text: $goal, axis: .vertical)
                .lineLimit(2...3).textFieldStyle(.roundedBorder)
                .accessibilityLabel("Goal for this proposal")
            HStack {
                Text("Optional sources").font(.headline)
                Spacer()
                Text("\(selected.count) of 12 chosen").font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
            }
            Text("Share selected titles and IDs, task dates, times, minutes and priorities, plus versions for tasks and notes. Note bodies and task notes stay private.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if records.isEmpty {
                Text("You can prepare a request for new work without attaching anything.")
                    .font(.callout).foregroundStyle(.mutedInk)
                Spacer()
            } else {
                TextField("Find an open task, project or plain note", text: $query)
                    .textFieldStyle(.roundedBorder).accessibilityLabel("Search proposal sources")
                let matches = records.lazy.filter { item in
                    !picked.contains(item.id) && (query.isEmpty || item.title.localizedStandardContains(query))
                }.prefix(40)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(selected) { item in source(item, checked: true) }
                        if !selected.isEmpty { Divider() }
                        ForEach(Array(matches)) { item in source(item, checked: false) }
                        if matches.isEmpty && !query.isEmpty {
                            Text("No other matches").foregroundStyle(.mutedInk).padding(8)
                        }
                    }
                }.panel(padding: 8)
            }
        }
    }

    private func source(_ item: Source, checked: Bool) -> some View {
        Button {
            if checked { picked.remove(item.id) }
            else { picked.insert(item.id) }
            problem = nil
        } label: {
            HStack(spacing: 8) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(checked ? Color.brand : .mutedInk)
                Image(systemName: item.kind.symbol).foregroundStyle(item.kind.color).frame(width: 17)
                Text(verbatim: item.title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }.padding(.horizontal, 7).padding(.vertical, 5)
                .background(checked ? Color.brand.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!checked && picked.count == 12)
            .help(item.kind.title + "  " + item.title)
            .accessibilityLabel(item.kind.title + "  " + item.title)
            .accessibilityValue(checked ? "Selected" : "Unselected")
    }

    private func prompt(_ value: ProposalPrompt) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Select the text below for another client or open it in Agents. Sending a request can disclose this text to the provider and incur charges. Check the destination first.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(verbatim: value.text).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.panel(padding: 12)
            Label("When the run finishes, choose Paste proposal and load its JSON answer with From run.",
                  systemImage: "tray.and.arrow.down")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func prepare(_ selected: [Source]) {
        var tasks = [WorkItem](), notes = [Note](), projects = [Project]()
        for source in selected {
            switch source {
            case .task(let value): tasks.append(value)
            case .note(let value): notes.append(value)
            case .project(let value): projects.append(value)
            }
        }
        do {
            reviewed = try ProposalPrompt(goal: goal, tasks: tasks, projects: projects, notes: notes,
                                          includeTasks: model.enabled(.tasks), includeProjects: model.enabled(.projects),
                                          day: model.now)
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}
