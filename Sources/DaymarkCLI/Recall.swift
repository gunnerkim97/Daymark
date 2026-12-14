import Foundation
import DaymarkCore

extension Command {
    static var recall: [Command] {
        [
            Command("graph recall", "Search verbatim passages in local notes. Quoted phrases stay together. Optional linked context is separate.", .read, [
                Field("query", "Words, quoted phrases and #tag prefixes. Up to 240 UTF-16 units.", required: true),
                .note, .task, Field("project", "Project UUID. Choose only one scope."),
                Field("linked", "Add up to six one-hop passages. Task, project and tag boundaries still apply.", .boolean),
                Field("limit", "Passages per page. Default 8.", .integer, bounds: 1...24),
                Field("offset", "Starting passage offset.", .integer, bounds: 0...10_000_000)
            ]),
            Command("graph passage", "Verify a citation against the current local note. Request surrounding text explicitly.", .read, [
                Field("anchor", "Complete citation.anchor from graph recall.", required: true),
                Field("context", "Nearby characters on each side. Default 0.", .integer, bounds: 0...800)
            ])
        ]
    }
}

extension DaymarkAPI {
    func recall(_ name: String, _ p: Parameters) throws -> Object {
        if name == "graph passage" {
            return try Wire.object(RecallInspection(anchor: p.string("anchor"), in: db, context: p.integer("context")))
        }
        let scope = try RecallScope(noteID: p.optionalID("note"), taskID: p.optionalID("task"), projectID: p.optionalID("project"))
        let notes: [Note], tasks: [WorkItem], projects: [Project]
        switch scope {
        case .library:
            notes = try db.all(Note.self)
            tasks = []
            projects = []
        case .note(let id):
            notes = try p.flag("linked") ? db.all(Note.self) : [fetch(Note.self, id)]
            tasks = []
            projects = []
        case .task(let id):
            (notes, tasks) = try db.transaction { (try db.all(Note.self), [try fetch(WorkItem.self, id)]) }
            projects = []
        case .project(let id):
            (notes, tasks, projects) = try db.transaction {
                (try db.all(Note.self), try db.all(WorkItem.self), [try fetch(Project.self, id)])
            }
        }
        return try Wire.object(RecallSearch.find(p.string("query"), notes: notes, tasks: tasks, projects: projects,
                                              scope: scope, includeLinks: p.flag("linked"),
                                              limit: p.integer("limit", 8), offset: p.integer("offset")))
    }
}
