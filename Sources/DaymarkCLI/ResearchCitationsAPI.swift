import DaymarkCore
import Foundation

extension DaymarkAPI {
    private struct CitationReview: Encodable {
        let version: String
        let response: String
        let sources: [String?]
    }

    /// The answer text, source bodies, addresses, highlights and comments stay
    /// out of the report. Only an explicit excerpt request includes draft text.
    func inspectCitations(_ input: Parameters, question: ResearchQuestion) throws -> Object {
        var notes: [UUID: Note] = [:]
        for id in question.sourceIDs { notes[id] = try db.get(Note.self, id: id) }
        let revision: ResearchRevision?
        let text: String
        if input.has("answer") {
            text = input.string("answer").trimmingCharacters(in: .whitespacesAndNewlines)
            revision = nil
        } else {
            guard let answerID = question.synthesisID, let answer = try db.get(Note.self, id: answerID) else {
                throw DaymarkError("Provide a draft or choose a question with a saved answer.")
            }
            let updated = try ResearchRevision(answer: answer, question: question, notes: notes)
            revision = updated
            text = updated.text
        }
        guard !text.isEmpty, text.utf8.count <= ResearchSources.maxTextBytes else {
            throw DaymarkError("Enter an answer up to 512 KB.")
        }
        let result = ResearchCitations(text)
        guard !result.overflow else { throw DaymarkError("Use up to 2,000 numbered references.") }
        let excerpts = input.flag("excerpts")
        var used = Set<UUID>()
        var missing = 0
        for mark in result.marks {
            if let id = result.resolve(mark, in: question), notes[id] != nil { used.insert(id) }
            else { missing += 1 }
        }
        let rows = input.page(result.marks) { mark -> Object in
            var row: Object = ["line": mark.line, "marker": mark.label, "number": mark.number]
            if let id = result.resolve(mark, in: question), let source = notes[id] {
                row["sourceID"] = id.uuidString
                row["sourceTitle"] = String(source.title.prefix(300))
                row["status"] = revision?.changed.contains(id) == true ? "edited" : "linked"
            } else {
                row["status"] = mark.unresolved ? "unresolved" : "missing"
            }
            row["page"] = mark.page
            if excerpts { row["excerpt"] = result.excerpt(mark) }
            return row
        }
        let version = try Wire.digest(question)
        var report: Object = ["version": version, "draft": revision == nil, "references": rows,
                              "sourcesCited": used.count, "unresolved": missing,
                              "renumbered": revision?.remapped ?? 0, "changedSources": revision?.changed.count ?? 0]
        if revision == nil && missing == 0 {
            let signatures = question.sourceIDs.map { notes[$0].map(ResearchBibliography.fingerprint) }
            report["digest"] = try Wire.digest(CitationReview(version: version, response: text, sources: signatures))
        }
        return report
    }
}
