#if DEBUG
import SwiftUI
import DaymarkCore

extension RenderFixtures {
    static func citationPane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        let stop = Note(title: "Old landing", body: "The north landing closed for repairs.")
        let notebook = Note(title: "Field notes", body: "Only the south landing has an unobstructed view.")
        var table = Note(title: "Winter ferry timetable", body: "Eastbound services leave at 06:40 and 07:10.")
        var question = ResearchQuestion(title: "Which crossing should open the photo essay?")
        question.sourceIDs = [stop.id, table.id, notebook.id]
        let published = "The first ferry leaves at 06:40 [2]. The old jetty would make a good foreground [1]. A wider shot is possible at the south landing [3, p. 4]."
        let answer = Note(title: "Opening", body: published)
        do {
            let db = model.db
            try db.save(stop)
            try db.save(notebook)
            try db.save(table)
            try db.save(question)
            let service = ResearchService(database: db)
            let saved = try service.synthesize(answer.body, for: question)
            guard let current = try db.get(ResearchQuestion.self, id: question.id) else { return nil }
            try service.detach(stop.id, from: current)
            guard let latest = try db.get(ResearchQuestion.self, id: question.id) else { return nil }
            table.body = "The winter service now starts at 07:10. The following departure is at 07:40.\n\nThe 06:40 crossing resumes in April."
            try db.save(table)
            if name == "citeEvidence" { return (AnyView(ResearchEvidence(note: table, highlights: [])), .zero) }
            var draft = try ResearchDraft(question: latest, notes: [table.id: table, notebook.id: notebook], answer: saved)
            if name == "citeDraft" {
                draft.text = "The winter ferry leaves at 07:10 [1]. I’ll use the south landing for the wider shot [2]."
                draft.remapped = 0
                draft.changed = []
            }
            return (AnyView(ResearchAnswer(draft: draft)), .zero)
        } catch { print(error); return nil }
    }
}
#endif
