import SwiftUI
import DaymarkCore

struct ProjectsPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var draft: RoadmapDraft?
    @State private var search = ""
    @State private var anchor: Date?
    @State private var filter: RoadmapFilter?

    var body: some View {
        let index = RoadmapIndex(projects: model.projects, tasks: model.tasks,
                                 sessions: model.enabled(.focus) ? model.items(FocusSession.self) : [], now: model.now)
        let selected = index.projects.first { $0.id == model.selection }
        let matches = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows = selected.map { [$0] } ?? index.projects.filter {
            matches.isEmpty || $0.project.name.localizedCaseInsensitiveContains(matches)
        }
        GeometryReader { geometry in
            let width = geometry.size.width
            VStack(alignment: .leading, spacing: 12) {
                if let selected {
                    detailToolbar(selected, width: width)
                } else if !index.projects.isEmpty {
                    overviewToolbar(rows: rows, width: width)
                }
                if index.projects.isEmpty {
                    empty
                } else if rows.isEmpty {
                    VStack(spacing: 10) {
                        EmptyPanel("No matching projects", symbol: "magnifyingglass", message: "Try another project name.")
                        Button("Clear search") { search = "" }
                    }.frame(maxWidth: .infinity).frame(height: 175).panel()
                } else {
                    ScrollViewReader { scroll in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                if let selected {
                                    RoadmapOverview(row: selected) { choice in
                                        filter = choice
                                        scroll.scrollTo("agenda", anchor: .top)
                                    }
                                }
                                RoadmapTimeline(anchor: $anchor, rows: rows, width: width, detail: selected != nil) { draft = $0 }
                                RoadmapAgenda(choice: $filter, rows: rows, detail: selected != nil, width: width) { draft = $0 }
                                    .id("agenda")
                                if let selected, model.enabled(.library) {
                                    RoadmapNotes(row: selected)
                                }
                            }.padding(.bottom, 10).frame(width: width, alignment: .leading)
                        }.id(selected?.id).scrollClipDisabled().clipped()
                    }
                }
            }
        }
        .sheet(item: $draft) { value in
            RoadmapMilestoneEditor(value) { result in
                anchor = result.day
                filter = result.isDone ? .done : .dates
            }.environmentObject(model).foregroundStyle(.ink).tint(.brand)
        }
        .onChange(of: model.location, initial: true) {
            anchor = model.selectedDate
            filter = nil
        }
    }

    @ViewBuilder private func archiveMenu(compact: Bool) -> some View {
        let archived = model.projects.filter(\.archived)
        if !archived.isEmpty {
            Menu {
                ForEach(archived) { project in
                    Button(project.name) { model.modal = .project(project) }
                }
            } label: {
                if compact {
                    Image(systemName: "archivebox")
                } else {
                    Label("Archived", systemImage: "archivebox")
                }
            }
            .fixedSize().help("Edit an archived project to restore it").accessibilityLabel("Archived projects")
        }
    }

    private func overviewToolbar(rows: [RoadmapProject], width: CGFloat) -> some View {
        ModuleToolbar {
            TextField("Find project", text: $search).textFieldStyle(.roundedBorder)
                .frame(minWidth: 95, maxWidth: 236)
                .accessibilityLabel("Filter by project name")
            Spacer(minLength: 0)
            archiveMenu(compact: width < 700)
            if model.enabled(.tasks) {
                if width < 710 {
                    IconButton("Plan from outline", "list.bullet.indent") { model.modal = .projectPlan(nil) }
                } else {
                    Button("Plan from outline", systemImage: "list.bullet.indent") { model.modal = .projectPlan(nil) }
                        .fixedSize()
                }
            }
            if !rows.isEmpty {
                if rows.count == 1, let row = rows.first {
                    Button("Add milestone", systemImage: "diamond") { draft = RoadmapDraft(row) }
                        .help("Add a milestone to \(row.project.name)")
                } else {
                    Menu {
                        ForEach(rows) { row in
                            Button(row.project.name) { draft = RoadmapDraft(row) }
                        }
                    } label: {
                        Label("Add milestone", systemImage: "diamond")
                    }.fixedSize().help("Add a milestone to a project")
                }
            }
            Button("New project", systemImage: "plus") { model.modal = .project(Project(name: "")) }
                .buttonStyle(.borderedProminent).fixedSize()
        }
    }

    private func detailToolbar(_ row: RoadmapProject, width: CGFloat) -> some View {
        ModuleToolbar {
            Button("All projects", systemImage: "chevron.left") { model.go(.projects) }
            Spacer(minLength: 0)
            if width < 600 {
                IconButton("Edit project", "pencil") { model.modal = .project(row.project) }
            } else {
                Button("Edit project", systemImage: "pencil") { model.modal = .project(row.project) }
            }
            Button("Add milestone", systemImage: "diamond") { draft = RoadmapDraft(row) }
                .buttonStyle(.borderedProminent).help("Add milestone")
        }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            EmptyPanel("Plan a project", symbol: "folder.badge.plus",
                       message: "Compare planned work, deadlines and milestones across days.")
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                archiveMenu(compact: false)
                if model.enabled(.tasks) {
                    Button("Plan from outline", systemImage: "list.bullet.indent") { model.modal = .projectPlan(nil) }
                }
                Button("Create project") { model.modal = .project(Project(name: "")) }.buttonStyle(.borderedProminent)
            }
        }.frame(maxWidth: .infinity).frame(height: 230).panel()
    }
}

private struct RoadmapOverview: View {
    @EnvironmentObject private var model: Workspace
    let row: RoadmapProject
    let choose: (RoadmapFilter) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                Image(systemName: "folder.fill").font(.title3).foregroundStyle(row.color)
                Text(row.project.name).font(.system(size: 18, weight: .semibold)).lineLimit(2).help(row.project.name)
                Spacer(minLength: 8)
                if model.enabled(.tasks) {
                    Button("Open in Tasks") { model.go(.tasks, id: row.id) }
                        .buttonStyle(.plain).foregroundStyle(.brand).fixedSize()
                }
            }
            if !row.project.details.isEmpty {
                Text(row.project.details).lineLimit(3).foregroundStyle(.mutedInk)
                    .fixedSize(horizontal: false, vertical: true).help(row.project.details)
            }
            TagFlow(gap: 8) {
                if model.enabled(.tasks), model.tasks.contains(where: { $0.projectID == row.id && !$0.waitsFor.isEmpty }) {
                    Button { model.openTaskMap(project: row.id) } label: {
                        InfoTag("Dependency map", symbol: "point.3.connected.trianglepath.dotted", color: .iris)
                    }.buttonStyle(.plain)
                }
                if model.enabled(.agents), let id = row.project.sourceRunID, let run = model.item(AgentRun.self, id: id) {
                    Button { model.go(.agents, id: id) } label: {
                        InfoTag("Source run", symbol: "arrow.up.right", color: .brand)
                    }.buttonStyle(.plain).help(run.title)
                }
                Button { choose(.scheduled) } label: {
                    InfoTag("\(Display.minutes(row.remainingMinutes - row.unscheduledMinutes)) planned", symbol: "calendar", color: row.color)
                }.buttonStyle(.plain).help("Show open tasks with a planned day")
                Button { choose(.unscheduled) } label: {
                    InfoTag("\(Display.minutes(row.unscheduledMinutes)) unscheduled", symbol: "tray", color: row.unscheduled.isEmpty ? .mutedInk : .amber)
                }.buttonStyle(.plain).help("Show tasks without a planned day")
                if model.enabled(.focus) {
                    InfoTag("\(Display.minutes(row.focusMinutes)) focused", symbol: "timer", color: .iris)
                        .help("Time from finished focus sessions linked to tasks in this project")
                }
                if !row.attention.isEmpty {
                    Button { choose(.attention) } label: {
                        InfoTag("\(row.attention.count) at risk", symbol: "exclamationmark.triangle", color: .coral)
                    }.buttonStyle(.plain).help("Show date conflicts, missed plans and missing links")
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 16)
    }
}

private struct RoadmapNotes: View {
    @EnvironmentObject private var model: Workspace
    let row: RoadmapProject

    var body: some View {
        let taskIDs = Set(row.tasks.map(\.id))
        let notes = model.items(Note.self).filter { note in note.taskID.map { taskIDs.contains($0) } == true }
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Linked notes").font(.headline)
                ForEach(notes.sorted { $0.updatedAt > $1.updatedAt }) { note in
                    Button { model.go(.library, id: note.id) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "doc.text").foregroundStyle(.tide)
                            Text(note.title).fontWeight(.medium).lineLimit(1)
                            Spacer()
                            if let task = row.tasks.first(where: { $0.id == note.taskID }) {
                                InfoTag(task.title, symbol: "link", color: row.color)
                            }
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                        }.frame(height: 32).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Open \(note.title) in Library")
                }
            }.panel(padding: 16)
        }
    }
}
