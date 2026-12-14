import SwiftUI
import DaymarkCore

/// The result retains a record identity. Resolve it again rather than storing
/// the title, a row index, or a closure over a workspace snapshot as a target.
@MainActor
struct SearchActions {
    struct Action: Identifiable {
        let id: String
        let key: Character
        let title: String
        let symbol: String
        let color: Color
        let perform: () -> Void
    }
    struct Fact: Identifiable {
        var id: String { symbol }
        let title: String
        let symbol: String
        let color: Color
    }
    let hit: WorkspaceSearch.Hit
    let revision: Int
    let title: String
    let facts: [Fact]
    let actions: [Action]

    init?(_ hit: WorkspaceSearch.Hit, in model: Workspace) {
        guard hit.kind.available(in: model) else { return nil }
        self.hit = hit
        revision = model.revision
        let id = hit.id
        var facts: [Fact] = []
        var actions: [Action] = []
        func fact(_ title: String, _ symbol: String, _ color: Color = .mutedInk) {
            facts.append(Fact(title: title, symbol: symbol, color: color))
        }
        func action(_ key: Character, _ title: String, _ symbol: String, _ color: Color = .mutedInk,
                    _ perform: @escaping () -> Void) {
            actions.append(Action(id: String(key), key: key, title: title, symbol: symbol, color: color, perform: perform))
        }
        func dated(_ date: Date, _ label: String = "") {
            fact(label + date.formatted(.dateTime.month(.abbreviated).day().year()), "calendar")
            if model.enabled(.planner) {
                action("s", "Show in Planner", "calendar", .coral) { model.go(.planner, date: date) }
            }
        }
        func linkedTask(_ taskID: UUID?) {
            guard model.enabled(.tasks), let taskID, let task = model.item(WorkItem.self, id: taskID) else { return }
            action("t", "Open linked task", "checkmark.circle", .brand) { model.editTask(task) }
        }
        func linkedNote(_ noteID: UUID?, label: String) {
            guard model.enabled(.library), let noteID, model.item(Note.self, id: noteID) != nil else { return }
            action("l", label, "doc.text", .good) { model.go(.library, id: noteID) }
        }
        var pin: BoardItem?
        var reference = WorkReference.Kind(rawValue: hit.kind.rawValue).map { WorkReference($0, id) }
        var link = DaymarkLink.Kind(rawValue: hit.kind.rawValue).map { DaymarkLink.record($0, id) }
        if let link {
            action("o", "Open \(hit.kind.name.lowercased())", hit.kind.image, hit.kind.tint) {
                model.modal = nil
                do { try model.open(link) } catch { model.report(error) }
            }
        }
        switch hit.kind {
        case .task:
            guard let item = model.item(WorkItem.self, id: id) else { return nil }
            title = item.title
            pin = BoardItem(taskID: id)
            fact(item.isDone ? "Completed" : item.progress.label, "circle", item.isDone ? .good : .brand)
            fact(Display.minutes(item.duration), "timer")
            if !item.isDone, model.enabled(.focus) {
                action("f", "Open Focus", "timer", .tide) { model.go(.focus, id: id) }
            }
            if let day = item.day { dated(day) }
            if let minute = item.minute { fact(Display.time(minute), "clock") }
            if model.enabled(.agents) {
                action("a", "Ask an agent…", "bubble.left", .iris) { model.go(.agents, id: id) }
                if model.items(AgentRun.self).contains(where: { $0.taskID == id }) {
                    action("w", "Worker status", "waveform", .iris) {
                        model.go(.agents, id: id, section: .workerStatus)
                    }
                }
            }
            if model.enabled(.library) {
                action("r", "Recall passages…", "text.quote", .good) { model.modal = .recall("", task: id) }
            }
            if !item.isDone || model.items(TaskHandoff.self).contains(where: { $0.taskID == id }) {
                action("h", "Task bookmark…", "bookmark", .tide) { model.modal = .handoff(id) }
            }
            action("g", "Dependencies", "arrow.triangle.branch", .brand) { model.openTaskMap(id) }
        case .project:
            guard let project = model.item(Project.self, id: id) else { return nil }
            title = project.name
            fact(project.archived ? "Archived" : "Active", "folder", .project(project.tint))
            if !project.archived {
                pin = BoardItem(.projects, id)
                if model.enabled(.tasks) {
                    action("t", "Project tasks", "checklist", .brand) { model.go(.tasks, id: id) }
                    action("n", "New task…", "plus", .brand) {
                        var item = WorkItem(title: "")
                        item.projectID = id
                        model.modal = .task(item, isNew: true)
                    }
                }
            }
            if model.enabled(.library) {
                action("r", "Recall passages…", "text.quote", .good) { model.modal = .recall("", project: id) }
            }
        case .milestone:
            guard let projectID = hit.projectID, let project = model.item(Project.self, id: projectID),
                  let milestone = project.milestones?.first(where: { $0.id == id }) else { return nil }
            title = milestone.title
            link = .record(.project, projectID)
            reference = WorkReference(.project, projectID)
            fact(project.name, "folder", .project(project.tint))
            fact(milestone.isDone ? "Completed" : "Open", "flag", .amber)
            action("o", "Open project", "folder", .tide) { model.go(.projects, id: projectID, date: milestone.day) }
            dated(milestone.day)
            linkedTask(milestone.taskID)
        case .note:
            guard let note = model.item(Note.self, id: id) else { return nil }
            title = note.title
            pin = BoardItem(.library, id)
            fact("Edited " + note.updatedAt.formatted(.dateTime.month(.abbreviated).day()), "pencil")
            if let tag = note.tags.first { fact(tag, "number", .tide) }
            if note.links.count > 0 { fact("\(note.links.count) direct", "link") }
            action("r", "Recall passages…", "text.quote", .good) { model.modal = .recall("", note: id) }
            linkedTask(note.taskID)
            if model.enabled(.agents) {
                action("a", "Ask an agent…", "bubble.left", .iris) { model.go(.agents, id: id) }
            }
        case .question:
            guard let value = model.item(ResearchQuestion.self, id: id) else { return nil }
            title = value.title
            pin = BoardItem(.research, id)
            fact(value.sourceIDs.count == 1 ? "1 source" : "\(value.sourceIDs.count) sources", "books.vertical", .coral)
            fact(value.highlights.count == 1 ? "1 highlight" : "\(value.highlights.count) highlights", "highlighter")
            linkedNote(value.synthesisID, label: "Open answer")
            linkedTask(value.taskID)
        case .run:
            guard let run = model.item(AgentRun.self, id: id) else { return nil }
            title = run.title
            fact(run.teamMemberName ?? run.agent, "person", .iris)
            fact(run.status.rawValue.capitalized, "waveform")
            fact(run.role.label, "person.text.rectangle")
            linkedTask(run.taskID)
            if let taskID = run.taskID, model.enabled(.tasks), model.item(WorkItem.self, id: taskID) != nil {
                action("w", "Worker status", "waveform", .iris) {
                    model.go(.agents, id: taskID, section: .workerStatus)
                }
            }
            if let parent = run.parentRunID, model.item(AgentRun.self, id: parent) != nil {
                action("b", "Previous reply", "arrow.turn.up.left", .iris) { model.go(.agents, id: parent) }
            }
        case .routine:
            guard let routine = model.item(Routine.self, id: id) else { return nil }
            title = routine.title
            fact(routine.enabled ? "Active" : "Paused", "clock", .amber)
            if routine.enabled, let next = routine.nextRun {
                fact(next.formatted(date: .abbreviated, time: .shortened), "calendar")
            }
            linkedTask(routine.taskID)
            if let last = routine.latestRunID, model.enabled(.agents), model.item(AgentRun.self, id: last) != nil {
                action("a", "Last agent run", "bubble.left", .iris) { model.go(.agents, id: last) }
            }
        case .view:
            guard let rule = model.taskView(id: id) else { return nil }
            title = rule.name
            pin = BoardItem(.tasks, id)
            if rule.pinned { fact("In sidebar", "sidebar.left", .brand) }
            if let tag = rule.tags.first { fact(tag, "number", .tide) }
            if let duration = rule.maxMinutes { fact("Up to " + Display.minutes(duration), "timer") }
            action("v", "Manage views", "rectangle.stack", .brand) { model.modal = .views }
        }
        if let reference, model.enabled(.workspaceMap), model.enabled(reference.kind.module) {
            action("m", hit.kind == .milestone ? "Map project" : "Workspace map",
                   "point.3.connected.trianglepath.dotted", .tide) { model.openMap(reference) }
        }
        if let pin {
            let shown = model.prefs.shown(pin)
            action("p", shown ? "Unpin from Dashboard" : "Pin to Dashboard",
                   shown ? "pin.slash" : "pin", .amber) {
                model.modal = nil
                model.adjustPin(pin, add: !shown)
            }
        }
        if let link {
            action("c", hit.kind == .milestone ? "Copy project link" : "Copy link", "link") {
                model.modal = nil
                model.copyLink(link)
            }
        }
        self.facts = facts
        self.actions = actions
    }
}
