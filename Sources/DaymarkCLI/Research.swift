import DaymarkCore
import Foundation

extension Command {
    static var research: [Command] {
        let source = Field("source", "UUID of a Library note.", required: true)
        let sources = Field("sources", "List of existing Library note UUIDs.", .array)
        return [
            Command("research list", "Find local research questions by task or title.", .read, [.task,.query] + Field.paging),
            Command("research show", "Read a question, ordered source references and highlights.", .read, [.id]),
            Command("research add", "Create a question and link existing notes.", .write, [.title,.task,sources]),
            Command("research attach", "Attach local notes to a question, without fetching any URLs.", .write,
                    [.id,.version,Field("sources","List of note UUIDs.", .array, required: true)]),
            Command("research review", "Mark a source as reviewed or unread.", .write,
                    [.id,.version,source,Field("reviewed", "Defaults to true.", .boolean)]),
            Command("research highlight", "Save a unique verbatim passage found in a linked note with a separate comment.", .write,
                    [.id,.version,source,Field("quote","Exact source passage.", required: true),Field("comment","Optional comment.")]),
            Command("research citations", "Check numbered references in a draft or the latest answer. Excerpts are opt-in.", .read,
                    [.id, Field("answer", "Draft text, otherwise inspect the current saved answer."),
                     Field("excerpts", "Include a short passage surrounding each reference.", .boolean)] + Field.paging),
            Command("research answer", "Save a new synthesis note with source links and citations.", .write,
                    [.id,.version,Field("answer","Answer text. Number sources in the same order as research show.", required: true),
                     Field("digest", "Optional digest from research citations. Checks the draft, question and source versions."),
                     Field("highlights","Include highlighted passages. Defaults to true.", .boolean)])
        ]
    }
}

extension DaymarkAPI {
    func research(_ name: String, _ input: Parameters) throws -> Object {
        let service = ResearchService(database: db)
        func result(_ q: ResearchQuestion, details: Bool) throws -> Object {
            var data = try Wire.object(q)
            data["version"] = try Wire.digest(q)
            data["reviewedIDs"] = q.reviewedIDs.map(\.uuidString).sorted()
            data["sourceCount"] = q.sourceIDs.count
            data["highlightCount"] = q.highlights.count
            if details {
                data["sources"] = try q.sourceIDs.enumerated().map { index, id -> Object in
                    var row: Object = ["id": id.uuidString, "citation": index + 1, "reviewed": q.reviewedIDs.contains(id)]
                    if let note = try db.get(Note.self, id: id) {
                        row["title"] = note.title; row["url"] = note.sourceURL
                        row["origin"] = note.origin; row["version"] = try Wire.digest(note)
                    } else { row["removed"] = true }
                    return row
                }
            } else { data["highlights"] = nil }
            return data
        }

        if name == "research list" {
            let task = try input.optionalID("task")
            let query = input.string("query")
            let rows = try db.all(ResearchQuestion.self).filter {
                (task == nil || task == $0.taskID) && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query))
            }
            return try input.page(rows) { try result($0, details: false) }
        }
        if name == "research citations" {
            return try inspectCitations(input, question: fetch(ResearchQuestion.self, input.id()))
        }
        if name == "research show" { return try result(fetch(ResearchQuestion.self, input.id()), details: true) }
        return try db.transaction {
            let id = name == "research add"
                ? try service.saveQuestion(title: input.string("title"), taskID: input.optionalID("task"))
                : try input.id()
            let question = try fetch(ResearchQuestion.self, id)
            try input.checkVersion(question)
            switch name {
            case "research add", "research attach":
                if input.has("sources") { try service.attach(input.ids("sources"), to: question) }
            case "research review":
                try service.review(input.id("source"), in: question, reviewed: input.flag("reviewed", true))
            case "research highlight":
                let note = try fetch(Note.self, input.id("source"))
                let quote = input.string("quote")
                guard let match = note.body.range(of: quote, options: .literal),
                      note.body.range(of: quote, options: .literal, range: match.upperBound..<note.body.endIndex) == nil else {
                    throw DaymarkError("The quote must occur once in the source. Provide a longer, unique passage.")
                }
                try service.highlight(note, in: question, range: NSRange(match, in: note.body), comment: input.string("comment"))
            case "research answer":
                if input.has("digest") {
                    let inspection = try inspectCitations(input, question: question)
                    guard let digest = inspection["digest"] as? String, input.string("digest") == digest else {
                        throw DaymarkError("The answer or its sources changed. Check the citations again.")
                    }
                }
                try service.synthesize(input.string("answer"), for: question, includeHighlights: input.flag("highlights", true))
            default: throw DaymarkError("Unknown research action.")
            }
            return try result(fetch(ResearchQuestion.self, id), details: true)
        }
    }
}
