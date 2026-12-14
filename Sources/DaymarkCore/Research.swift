import Foundation

/// A question references ordinary Library notes. Removing a question never removes its sources.
public struct ResearchQuestion: Record {
    public static let kind = "researchQuestion"
    public var id = UUID()
    public var title: String
    public var taskID: UUID?
    public var sourceIDs = [UUID]()
    public var reviewedIDs = Set<UUID>()
    public var highlights = [ResearchHighlight]()
    public var synthesisID: UUID?
    public internal(set) var bibliography: ResearchBibliography?
    public var createdAt = Date()
    public var updatedAt = Date()

    public init(title: String, taskID: UUID? = nil) {
        self.title = title
        self.taskID = taskID
    }

    public func reviewedCount(in notes: [UUID: Note]) -> Int {
        sourceIDs.reduce(into: 0) { count, id in
            if notes[id] != nil && reviewedIDs.contains(id) { count += 1 }
        }
    }

    /// A draft only. The composer owns preview, context selection and submission.
    public func request(in notes: [UUID: Note], includeTask: Bool = true) -> AgentRequest {
        let available = sourceIDs.filter { notes[$0] != nil }
        let sorted = available.filter(reviewedIDs.contains) + available.filter { !reviewedIDs.contains($0) }
        let prompt = """
        \(title)

        Answer using only the material I selected. Cite each finding with its source title and any visible page number. Distinguish bibliographic records from full text. Identify disagreement, missing evidence and one useful next step.
        """
        return AgentRequest(prompt: prompt, role: .researcher, taskID: includeTask ? taskID : nil,
                            noteIDs: Array(sorted.prefix(AgentService.noteLimit)))
    }
}

public struct ResearchHighlight: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let sourceID: UUID
    public let sourceTitle: String
    public let sourceURL: String?
    public let quote: String
    public let comment: String
    public let location: Int
    public let page: Int?
    public let createdAt: Date

    /// Derive the quote directly from the selected text rather than accepting a free-form attribution.
    public init(source: Note, range: NSRange, comment: String = "") throws {
        guard range.location >= 0, range.length > 0, range.length <= 4800,
              range.location <= source.body.utf16.count - range.length,
              let selection = Range(range, in: source.body) else { throw DaymarkError("Select a short passage in the source.") }
        let text = source.body[selection].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty && text.count <= 1200 else { throw DaymarkError("Choose a passage of 1 to 1,200 characters.") }
        guard comment.count <= 1200 else { throw DaymarkError("Keep your comment under 1,200 characters.") }
        self.id = UUID()
        self.sourceID = source.id
        self.sourceTitle = source.title
        self.sourceURL = LibraryDocuments.website(source.sourceURL)?.absoluteString
        self.quote = text
        self.comment = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        self.location = range.location
        self.createdAt = Date()
        if source.origin == ResearchSources.pdfOrigin {
            let prefix = source.body[..<selection.lowerBound]
            let marker = prefix.range(of: "— Page ", options: .backwards)
            self.page = marker.flatMap { Int(prefix[$0.upperBound...].prefix(while: \.isNumber)) }
        } else { self.page = nil }
    }
}

public struct ResearchService: Sendable {
    public static let sourceLimit = 100
    public let database: Database
    public init(database: Database) { self.database = database }

    private func store(_ question: ResearchQuestion) throws {
        var record = question
        record.title = record.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !record.title.isEmpty, record.title.count <= 300 else { throw DaymarkError("Use a question of 1 to 300 characters.") }
        guard record.sourceIDs.count <= Self.sourceLimit else { throw DaymarkError("Each question can hold up to 100 sources.") }
        record.updatedAt = Date()
        try database.save(record)
    }

    private func check(_ original: ResearchQuestion) throws {
        guard let record = try database.get(ResearchQuestion.self, id: original.id),
              try Database.decoder().decode(ResearchQuestion.self, from: Database.encoder().encode(original)) == record
        else { throw DaymarkError("This question changed elsewhere. Reopen it to see the latest version.") }
    }

    private func change(_ original: ResearchQuestion, _ body: (inout ResearchQuestion) throws -> Void) throws {
        try database.transaction {
            try check(original)
            var record = original
            try body(&record)
            try store(record)
        }
    }

    @discardableResult
    public func saveQuestion(title: String, taskID: UUID?, sourceID: UUID? = nil,
                             replacing original: ResearchQuestion? = nil) throws -> UUID {
        try database.transaction {
            if let original { try check(original) }
            if let taskID, try database.get(WorkItem.self, id: taskID) == nil {
                throw DaymarkError("Choose an available task or clear the link.")
            }
            var question = original ?? ResearchQuestion(title: title)
            question.title = title
            question.taskID = taskID
            if let sourceID {
                guard try database.get(Note.self, id: sourceID) != nil else { throw DaymarkError("This note is no longer available.") }
                if !question.sourceIDs.contains(sourceID) { question.sourceIDs.append(sourceID) }
            }
            try store(question)
            return question.id
        }
    }

    public func delete(_ question: ResearchQuestion) throws {
        try database.transaction {
            try check(question)
            try database.delete(ResearchQuestion.self, id: question.id)
        }
    }

    public func attach(_ ids: [UUID], to question: ResearchQuestion) throws {
        try change(question) { record in
            for id in ids where !record.sourceIDs.contains(id) {
                guard id != record.synthesisID, try database.get(Note.self, id: id) != nil else {
                    throw DaymarkError("A source was removed or is the answer itself. Check the selected notes.")
                }
                record.sourceIDs.append(id)
            }
        }
    }

    /// Import and attach share one transaction. A stale question cannot leave orphan notes.
    public func addSource(_ note: Note, to question: ResearchQuestion) throws {
        try change(question) { record in
            guard !(note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) else {
                throw DaymarkError("Add some source text before saving.")
            }
            guard note.body.utf8.count <= ResearchSources.maxTextBytes else {
                throw DaymarkError("Choose a smaller source or paste an excerpt.")
            }
            if let url = note.sourceURL {
                for id in record.sourceIDs where try database.get(Note.self, id: id)?.sourceURL == url {
                    throw DaymarkError("This address is already in the source list.")
                }
            }
            var source = note
            if let taskID = record.taskID, try database.get(WorkItem.self, id: taskID) != nil { source.taskID = taskID }
            if !source.tags.contains("research") { source.tags.append("research") }
            try LibraryDocuments.save(source, replacing: nil, in: database)
            record.sourceIDs.append(source.id)
        }
    }

    public func detach(_ id: UUID, from question: ResearchQuestion) throws {
        try change(question) { record in
            record.sourceIDs.removeAll { $0 == id }
            record.reviewedIDs.remove(id)
            record.highlights.removeAll { $0.sourceID == id }
        }
    }

    public func review(_ id: UUID, in question: ResearchQuestion, reviewed: Bool) throws {
        try change(question) { record in
            guard record.sourceIDs.contains(id), try database.get(Note.self, id: id) != nil else {
                throw DaymarkError("This source was removed.")
            }
            if reviewed { record.reviewedIDs.insert(id) } else { record.reviewedIDs.remove(id) }
        }
    }

    public func highlight(_ source: Note, in question: ResearchQuestion, range: NSRange, comment: String) throws {
        try change(question) { record in
            guard record.sourceIDs.contains(source.id), let latest = try database.get(Note.self, id: source.id),
                  latest.body == source.body, latest.title == source.title, latest.sourceURL == source.sourceURL else {
                throw DaymarkError("The source changed. Reopen it and select the passage again.")
            }
            let highlight = try ResearchHighlight(source: latest, range: range, comment: comment)
            guard !record.highlights.contains(where: {
                $0.sourceID == source.id && $0.location == range.location && $0.quote == highlight.quote
            }) else { throw DaymarkError("This passage is already highlighted.") }
            guard record.highlights.count < 300 else { throw DaymarkError("This question already has 300 highlights.") }
            record.highlights.append(highlight)
        }
    }

    public func removeHighlight(_ id: UUID, from question: ResearchQuestion) throws {
        try change(question) { $0.highlights.removeAll { $0.id == id } }
    }

    /// Each revision is a new note so edits in Library can never be overwritten by a fresh answer.
    @discardableResult
    public func synthesize(_ text: String, for question: ResearchQuestion, includeHighlights: Bool = true,
                           reviewedSources: [UUID: String]? = nil) throws -> Note {
        var answer = Note(title: "Answer to “" + question.title + "”")
        try change(question) { record in
            let response = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !response.isEmpty, response.utf8.count <= ResearchSources.maxTextBytes else {
                throw DaymarkError("Enter a short answer before saving.")
            }
            let citations = ResearchCitations(response)
            guard !citations.overflow else { throw DaymarkError("Use up to 2,000 numbered references in one answer.") }
            guard citations.marks.allSatisfy({ citations.resolve($0, in: record) != nil }) else {
                throw DaymarkError("Resolve unknown source numbers before saving this answer.")
            }
            let used = Set(citations.marks.compactMap { citations.resolve($0, in: record) })
            var notes: [UUID: Note] = [:]
            var parts = [response]
            var references: [String] = []
            var passages: [String] = []
            for (index, id) in record.sourceIDs.enumerated() {
                let source = try database.get(Note.self, id: id)
                notes[id] = source
                if let reviewedSources, reviewedSources[id] != source.map(ResearchBibliography.fingerprint) {
                    throw DaymarkError("A source changed while you were writing. Review the references again.")
                }
                if used.contains(id), source == nil {
                    throw DaymarkError("A cited source is missing. Choose a different source or remove its citation.")
                }
                let highlights = record.highlights.filter { $0.sourceID == id }
                // A source deleted outside Research must never renumber citations in a draft.
                let number = index + 1
                let title = source?.title ?? highlights.first?.sourceTitle ?? "Missing source"
                let url = LibraryDocuments.website(source?.sourceURL ?? highlights.first?.sourceURL)?.absoluteString
                var citation = "[\(number)] \(title)"
                if source == nil { citation += " (source removed)" }
                if let url { citation += "\n" + url }
                references.append(citation)
                if let source { answer.links.append(source.id) }
                if includeHighlights {
                    for mark in highlights {
                        let locator = mark.page.map { ", p. \($0)" } ?? ""
                        let quote = mark.quote.replacingOccurrences(of: "\n", with: "\n> ")
                        var passage = "> \(quote) [\(number)\(locator)]"
                        if let source, source.title != mark.sourceTitle || source.sourceURL != mark.sourceURL || !source.body.contains(mark.quote) {
                            passage += "\n\nEarlier version of " + mark.sourceTitle
                            if let url = mark.sourceURL { passage += "\n" + url }
                        }
                        if !mark.comment.isEmpty { passage += "\n\n" + mark.comment }
                        passages.append(passage)
                    }
                }
            }
            if !passages.isEmpty { parts.append("## Highlights\n\n" + passages.joined(separator: "\n\n")) }
            if !references.isEmpty { parts.append("## Sources\n\n" + references.joined(separator: "\n\n")) }
            if let previous = record.synthesisID, try database.get(Note.self, id: previous) != nil {
                answer.links.append(previous)
            }
            answer.body = parts.joined(separator: "\n\n")
            answer.tags = ["research", "answer"]
            answer.origin = "Research"
            if let taskID = record.taskID, try database.get(WorkItem.self, id: taskID) != nil { answer.taskID = taskID }
            try LibraryDocuments.save(answer, replacing: nil, in: database)
            record.synthesisID = answer.id
            record.bibliography = ResearchBibliography(answer: answer, response: response,
                                                       order: record.sourceIDs, notes: notes)
        }
        return answer
    }
}
