import Foundation
import DaymarkCore

// Ground truth credits a passage using both the source ID and the span a
// downstream reader needs. It is never passed to a search implementation.
private struct Study: Decodable {
    struct Source: Decodable {
        let id, title, body: String
        let state, replace: String?
        var eligible: Bool { state == nil && replace == nil }
    }
    struct Question: Decodable {
        let kind, query: String
        let gold: [String: String]
    }
    let title: String
    let merge: [[String]]
    let notes: [Source]
    let questions: [Question]

    func check() throws {
        guard Set(notes.map(\.id)).count == notes.count else { throw DaymarkError("Duplicate fixture ID.") }
        for question in questions {
            guard (question.kind == "unknown") == question.gold.isEmpty else {
                throw DaymarkError("Supply the expected sources for each answerable question.")
            }
            for (key, span) in question.gold {
                guard !span.isEmpty, notes.contains(where: { $0.eligible && $0.id == key && $0.body.contains(span) })
                else { throw DaymarkError("Invalid supporting span for \(key).") }
            }
        }
    }
}

private struct Reading {
    let source: String
    let evidence: String
    let shown: String
    let detail: String

    func relevant(_ question: Study.Question) -> Bool {
        guard let span = question.gold[source] else { return false }
        return evidence.contains(span) && shown.contains(span)
    }
}

private struct SampleWorkspace {
    struct Line: Decodable {
        let id, source, location, claim: String
        let quote: String?
    }
    let project: Project
    let task: WorkItem
    let authorized: [Note]
    let fixtures: [UUID: Study.Source]
    let reader: MemoryService

    static func fixtureID(_ i: Int) -> UUID {
        UUID(uuidString: "AA620000-0000-4000-B000-" + String(format: "%012d", i))!
    }

    init(_ study: Study, database: Database, port: UInt16) async throws {
        let original = MemoryService(database: database)
        let epoch = Date(timeIntervalSince1970: 1_650_000_000)
        var primary = Project(name: study.title)
        primary.id = Self.fixtureID(1)
        primary.createdAt = epoch
        var secondary = Project(name: "Unrelated catalog")
        secondary.id = Self.fixtureID(2)
        secondary.createdAt = epoch
        var selected = WorkItem(title: "Compile handover")
        selected.id = Self.fixtureID(3)
        selected.projectID = primary.id
        selected.createdAt = epoch
        var other = WorkItem(title: "Review commitments")
        other.id = Self.fixtureID(4)
        other.projectID = secondary.id
        other.createdAt = epoch

        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.library, .tasks, .projects]
        policy.allowTools = true
        policy.toolProjectID = primary.id
        policy.embedding = .init(provider: .off)
        if port > 0 {
            policy.embedding = .init(provider: .server, service: .qwen3)
            policy.embedding.service.endpoint = "http://127.0.0.1:\(port)/v1"
            policy.indexOnLoopback = true
        }

        var library = [Note]()
        var mapping = [UUID: Study.Source]()
        var ids = [String: UUID]()
        try database.transaction {
            try database.save(primary)
            try database.save(secondary)
            try database.save(selected)
            try database.save(other)
            for (i, source) in study.notes.enumerated() {
                var note = Note(title: source.title, body: source.body)
                note.id = Self.fixtureID(1000 + i)
                note.createdAt = epoch.addingTimeInterval(Double(i))
                note.updatedAt = note.createdAt
                note.taskID = source.state == "neighbor" ? other.id : selected.id
                if source.state == "private" { note.tags = ["private"] }
                if source.state == "privateKO" { note.tags = ["비공개"] }
                if source.state == "excluded" { policy.exclusions.insert(.init(note)) }
                try database.save(note)
                if source.eligible { library.append(note) }
                mapping[note.id] = source
                ids[source.id] = note.id
            }
        }
        try original.configure(policy)
        _ = try original.synchronize()
        for pair in study.merge {
            guard pair.count == 2,
                  let from = try original.entities(named: pair[0], project: primary.id).first(where: { $0.kind == .concept }),
                  let to = try original.entities(named: pair[1], project: primary.id).first(where: { $0.kind == .concept })
            else { throw DaymarkError("Fixture alias needs two independently sourced concepts.") }
            try original.merge(from, into: to, project: primary.id)
        }
        func facts(_ label: String) throws -> [MemoryFact] {
            guard let id = ids[label] else { throw DaymarkError("Unknown fixture ID.") }
            return try original.sourceDetail(.init(kind: Note.kind, id: id), project: primary.id).facts
        }
        for note in study.notes {
            if note.state == "deleted", let id = ids[note.id] {
                try database.delete(Note.self, id: id)
            }
            if let replacement = note.replace {
                guard let current = try facts(replacement).first(where: { $0.predicate.rawValue == "records" })
                else { throw DaymarkError("Missing replacement.") }
                for previous in try facts(note.id) {
                    try original.review(previous, as: .replace, replacement: current)
                }
            } else if note.state == "rejected" {
                for previous in try facts(note.id) { try original.review(previous, as: .reject) }
            }
        }

        let report = try original.synchronize()
        let vectors = try await original.embedLocally(batches: 250)
        print("CORPUS", study.title, "notes", study.notes.count, "eligible", library.count,
              "relationships", report.index.edges, "vector inputs", vectors?.newVectors ?? 0)
        reader = MemoryService(database: try Database(url: database.url), access: .tools)
        project = primary
        task = selected
        authorized = library
        fixtures = mapping
    }

    func legacy(_ text: String) throws -> [Reading] {
        let hits = try RecallSearch.find(text, notes: authorized, tasks: [task], projects: [project],
                                         scope: .project(project.id), limit: 6)
        return try hits.items.map { hit in
            let citation = hit.citation
            let quote = citation.quote
            guard let item = fixtures[citation.noteID], item.eligible, !quote.isEmpty,
                  item.body.contains(quote) || item.title.contains(quote) else {
                throw DaymarkError("Recall returned a quote outside the approved source.")
            }
            return Reading(source: item.id, evidence: quote, shown: quote, detail: hit.kind.rawValue)
        }
    }

    func checked(_ result: MemoryBriefing, query: String) throws -> [Reading] {
        let lines = try result.context.split(separator: "\n").dropFirst().map {
            try JSONDecoder().decode(Line.self, from: Data($0.utf8))
        }
        let receipt = result.receipt
        guard receipt.project == project.id, result.facts.count == lines.count, !result.changed,
              receipt.estimatedTokens == (result.context.utf8.count + 2) / 3,
              receipt.estimatedTokens <= receipt.budget,
              try reader.explain(receipt.id).context == result.context else {
            throw DaymarkError("Budget, scope or replay failed.")
        }
        var readings = [Reading]()
        for (index, fact) in result.facts.enumerated() {
            let selection = receipt.selections[index]
            let line = lines[index]
            guard let proof = fact.evidence.first, fact.active(at: Date()), fact.project == project.id,
                  line.id == selection.id, line.id == fact.id, line.source == proof.source.key,
                  line.location == proof.location, line.claim == fact.statement,
                  line.quote.map({ proof.quote.hasPrefix($0) }) ?? true,
                  try reader.evidence(fact.id, revision: fact.revision).contains(proof) else {
                throw DaymarkError("Broken citation for \(query).")
            }
            var source = proof.source.kind
            guard !proof.quote.isEmpty else { throw DaymarkError("Empty quotation.") }
            if let note = fixtures[proof.source.id] {
                guard note.eligible, proof.source.kind == Note.kind else {
                    throw DaymarkError("Ineligible source returned for \(query).")
                }
                source = note.id
                let body = note.body.components(separatedBy: "\n")
                let validLine = body.enumerated().contains { i, raw in
                    proof.location == "body line \(i + 1)" && raw == proof.quote
                }
                guard validLine || (proof.location == "taskID" && proof.quote == task.id.uuidString)
                else { throw DaymarkError("Incorrect location or quote for \(note.id).") }
            } else {
                let validTask = proof.source == .init(task) &&
                    ((proof.location == "title" && proof.quote == task.title) ||
                     (proof.location == "projectID" && proof.quote == project.id.uuidString))
                let validProject = proof.source == .init(project) && proof.location == "archived" && proof.quote == "false"
                guard validTask || validProject else { throw DaymarkError("Unexpected metadata citation.") }
            }
            let signal = selection.signals
            let scores = String(format: "%.2f/%.2f/%.2f", signal.lexical, signal.semantic, signal.graph)
            readings.append(Reading(source: source, evidence: proof.quote, shown: line.claim + "\n" + (line.quote ?? ""),
                                    detail: fact.predicate.rawValue + "/" + scores))
        }
        return readings
    }
}

private struct Totals {
    var yes = 0, unknown = 0, abstained = 0
    var first = 0, full = 0, exact = 0, inThree = 0
    var required = 0, found = 0, returned = 0, unknownReturned = 0
    var tokens = 0, reference = 0
    var times = [Double]()

    mutating func count(_ readings: [Reading], question: Study.Question, receipt: MemoryReceipt?) {
        if let receipt {
            tokens += receipt.estimatedTokens
            reference += receipt.baselineTokens
            times.append(receipt.milliseconds)
        }
        if question.gold.isEmpty {
            unknown += 1
            unknownReturned += readings.count
            if readings.isEmpty { abstained += 1 }
            return
        }
        yes += 1
        let matches = Set(readings.filter { $0.relevant(question) }.map(\.source))
        if readings.first?.relevant(question) == true { first += 1 }
        if matches.count == question.gold.count {
            full += 1
            if matches.count == readings.count { exact += 1 }
        }
        inThree += Set(readings.prefix(3).filter { $0.relevant(question) }.map(\.source)).count
        required += question.gold.count
        found += matches.count
        returned += readings.count
    }

    func report(_ mode: String, kind: String) {
        var fields = [mode, kind, "first=\(first)/\(yes)", "complete=\(full)/\(yes)", "exact=\(exact)/\(yes)",
                      "recall3=\(inThree)/\(required)", "recall=\(found)/\(required)", "precision=\(found)/\(returned)",
                      "empty=\(abstained)/\(unknown)", "unknownLines=\(unknownReturned)", "checked=\(returned + unknownReturned)"]
        if !times.isEmpty {
            let ms = times.sorted()
            fields.append("tokens=\(tokens)/\(reference)")
            fields.append(String(format: "p50=%.2f p95=%.2f", ms[ms.count / 2], ms[(ms.count * 95 - 1) / 100]))
        }
        print(fields.joined(separator: " "))
    }
}

@main private struct MemoryValidation {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count == 4, let port = UInt16(args[1]),
              (port == 0 && args[3] == "text") || (port > 0 && args[3] == "llama"),
              let scratch = ProcessInfo.processInfo.environment["TMPDIR"] else {
            throw DaymarkError("Run scripts/memory/validate.sh with the isolated study fixture.")
        }
        let directory = URL(fileURLWithPath: scratch, isDirectory: true)
        let data = try Data(contentsOf: directory.appendingPathComponent("cases.json"))
        let study = try JSONDecoder().decode(Study.self, from: data)
        try study.check()
        let db = try Database(url: directory.appendingPathComponent(UUID().uuidString + ".sqlite"))
        let workspace = try await SampleWorkspace(study, database: db, port: port)
        let configurations: [(String, MemoryBudget, Int, Bool)] = [
            ("recall", .normal, 0, false),
            ("direct", .normal, 0, false),
            ("compact", .compact, 2, false),
            ("normal", .normal, 2, false),
            ("deep", .normal, 4, false),
            ("handoff", .normal, 2, true)
        ]
        for (name, budget, hops, session) in configurations {
            var groups = [String: Totals]()
            for (index, question) in study.questions.enumerated() {
                var receipt: MemoryReceipt?
                let readings: [Reading]
                if name == "recall" {
                    readings = try workspace.legacy(question.query)
                } else {
                    let request = MemoryRequest(question.query, budget: budget, limit: 6, hops: hops, session: session)
                    let result = try await workspace.reader.retrieve(request)
                    if port != 0 && result.receipt.model == nil {
                        throw DaymarkError(result.receipt.fallback ?? "Missing semantic retrieval.")
                    }
                    receipt = result.receipt
                    readings = try workspace.checked(result, query: question.query)
                }
                let details = readings.map {
                    $0.source + ($0.relevant(question) ? "+" : "-") + $0.detail
                }
                print("CASE", name, index + 1, question.kind, "[\(question.query)]",
                      question.gold.keys.sorted().joined(separator: ","), details.joined(separator: " "))
                for key in ["all", question.kind] {
                    groups[key, default: Totals()].count(readings, question: question, receipt: receipt)
                }
            }
            for key in groups.keys.sorted() { groups[key]?.report(name, kind: key) }
        }
    }
}
