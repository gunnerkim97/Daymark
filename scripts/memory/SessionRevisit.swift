import DaymarkCore
import Foundation
import Darwin

/// Every prior outcome is also supplied to lexical Recall as a note so
/// both methods receive the same hand-selected wording.
private typealias Outcome = (subject: String, predicate: String, value: String, kind: MemoryClass, text: String)
private let key: [Int: Outcome] = [
    9: ("Printer", "requires", "three millimetres of bleed", .semantic,
        "Printer requires three millimetres of bleed at the outer edges."),
    22: ("Press team", "decided", "warm uncoated cover stock", .decision,
         "We chose warm uncoated cover stock to retain shadow detail."),
    36: ("Gloss test", "failed because", "glare obscured the river", .negative,
         "A glossy test failed because glare obscured the river in daylight."),
    48: ("편집팀", "선호", "한영 병기", .preference, "편집팀은 사진 설명에 한영 병기를 선호합니다."),
    61: ("Proof review", "works by", "checking the spine against a folded dummy", .procedural,
         "Check the spine against a folded dummy before release."),
    75: ("Trial run", "completed", "four bound samples", .episodic, "The trial run produced four bound samples."),
    94: ("제작팀", "예정", "최종 색상표 발송", .prospective, "제작팀은 최종 색상표를 인쇄소에 발송할 예정입니다.")
]
private let queries = [
    ("handoff", "Brief the next editor about production choices, risks and next steps.", Set(key.keys)),
    ("Korean", "다음 담당자가 제작 과정을 이어가려면 무엇을 알아야 하나요?", Set(key.keys)),
    ("literal", "warm uncoated cover stock", Set([22]))
]

@main
enum SessionRevisit {
    static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("revisit.sqlite")
        let db = try Database(url: path)
        var project = Project(name: "River book")
        project.id = UUID(uuidString: "50000000-0000-4000-8000-000000000001")!
        var task = WorkItem(title: "Prepare the next proof")
        task.projectID = project.id
        try db.save(project)
        try db.save(task)
        let service = AgentService(database: db)
        let memory = MemoryService(database: db)
        let profile = try service.saveProfile(AgentProfile(provider: .geminiCLI, model: "offline-fixture"))
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.projects, .tasks, .statements]
        policy.autoBrief = true
        policy.offerConsolidation = true
        policy.embedding = .init(provider: .off)
        try memory.configure(policy)
        func grant() throws {
            guard let consent = try service.memoryOptions(profileID: profile.id, taskID: task.id) else {
                throw DaymarkError("Missing project access.")
            }
            try service.approveBriefings(consent)
        }
        func request(_ query: String) -> AgentRequest {
            AgentRequest(prompt: query, profileID: profile.id, taskID: task.id)
        }
        try grant()
        let opening = try await service.sessionReview(request(queries[0].1))
        print("Session 1 evidence count", opening.memory?.facts.count ?? -1)
        var history = [String]()
        var notes = [Note]()
        var original = [UUID: (Int, String)]()
        var noteIndex = [UUID: Int]()
        for number in 1...99 {
            let item: Outcome = key[number] ?? ("Archive box \(number)", "contains", "interview sheet \(number)", .episodic,
                                                "Interview sheet \(number) was filed in archive box \(number).")
            var run = AgentRun(title: "Session \(number)", agent: "Fixture", provider: profile.provider,
                               request: request("Review session \(number) for the river book."))
            run.status = .completed
            run.output = """
                \(item.text)
                PRIVATE_TRANSCRIPT \(number) — discussion notes and draft comments.
                The photographer’s production notebook is being checked against the archive.
                A marked proof and the conversation remain in the original session.
                """
            run.summary = item.text
            run.finishedAt = Date()
            try db.save(run)
            history.append(run.prompt + "\n" + run.output)
            guard let review = try service.handoffReview(run.id) else { throw DaymarkError("Missing handoff.") }
            let entry = try service.proposeHandoff(review, subject: item.subject, predicate: item.predicate, object: item.value,
                                                   category: item.kind, details: item.text)
            original[entry.id] = (number, item.text)
            var note = Note(title: run.title, body: item.text)
            note.taskID = task.id
            notes.append(note)
            noteIndex[note.id] = number
        }
        // Simulate the human confirmation step for this synthetic fixture.
        let proposals = try memory.timeline(project: project.id, filter: .pending, limit: 100)
        guard proposals.count == 99 else { throw DaymarkError("Expected 99 handoffs.") }
        for candidate in proposals {
            guard candidate.trust == .proposal else { throw DaymarkError("Unexpected candidate.") }
            try memory.review(candidate, as: .confirm)
        }
        let other = Project(name: "Neighbor")
        try db.save(other)
        for pair in [(project.id, "UNCONFIRMED"), (other.id, "OTHER_PROJECT")] {
            try memory.add(MemoryEntry(subject: "Press team", predicate: "decided", object: pair.1,
                                       category: .decision, projectID: pair.0, method: pair.0 == project.id ? .model : .person))
        }
        let bytes = history.joined(separator: "\n\n").utf8.count
        print("Prior prompt and reply bytes", bytes, "estimated tokens", (bytes + 2) / 3)
        print("Lexical Recall on 99 equivalent single-outcome notes")
        for (label, query, gold) in queries {
            let result = try RecallSearch.find(query, notes: notes, tasks: [task], projects: [project],
                                               scope: .project(project.id), limit: 12)
            let found = Set(result.items.compactMap { noteIndex[$0.citation.noteID] })
            print(label, "relevant", found.intersection(gold).count, "returned", found.count, "gold", gold.count)
        }
        for budget in MemoryBudget.allCases {
            policy = try MemoryPolicy.current(db)
            policy.budget = budget
            try memory.configure(policy)
            try grant()
            let reopened = try Database(url: path)
            let agent = AgentService(database: reopened)
            let engine = MemoryService(database: reopened)
            let start = ProcessInfo.processInfo.systemUptime
            _ = try await agent.sessionReview(request(queries[0].1))
            let cold = (ProcessInfo.processInfo.systemUptime - start) * 1_000
            var timings = [Double]()
            print("Session 100 budget", budget.rawValue, "cold ms", String(format: "%.2f", cold))
            for (label, query, gold) in queries {
                guard let reply = try await agent.sessionReview(request(query)).memory else {
                    throw DaymarkError("Missing session review.")
                }
                var found = Set<Int>()
                var checked = 0
                for fact in reply.facts {
                    guard let proof = fact.evidence.first, let source = original[proof.source.id],
                          proof.quote == source.1, fact.trust == .confirmed,
                          try engine.evidence(fact.id, revision: fact.revision, project: project.id).contains(proof)
                    else { throw DaymarkError("Unverified outcome or mismatched citation.") }
                    checked += 1
                    found.insert(source.0)
                }
                guard !["PRIVATE_TRANSCRIPT", "OTHER_PROJECT", "UNCONFIRMED"].contains(where: reply.context.contains),
                      reply.receipt.estimatedTokens <= budget.rawValue else { throw DaymarkError("Scope or budget failed.") }
                print(label, "relevant", found.intersection(gold).count, "returned", found.count, "gold", gold.count,
                      "citations", checked, "estimate", reply.receipt.estimatedTokens, "outcomes", found.sorted())
                for _ in 0..<10 {
                    let begin = ProcessInfo.processInfo.systemUptime
                    _ = try await agent.sessionReview(request(query))
                    timings.append((ProcessInfo.processInfo.systemUptime - begin) * 1_000)
                }
            }
            timings.sort()
            print("Warm n", timings.count, "p50 ms", String(format: "%.2f", timings[14]),
                  "p95 ms", String(format: "%.2f", timings[28]))
            if budget == .normal {
                for query in ["warm uncoated cover stock", "warm uncoated"] {
                    try await compareLookup(request(query), project: project.id, agent: agent, memory: engine)
                }
            }
        }
        try await holdout(folder)
        var usage = rusage()
        if getrusage(RUSAGE_SELF, &usage) == 0 { print("Process peak resident MiB", usage.ru_maxrss / 1_048_576) }
    }

    /// Same project and indexed data. No receipt writes for either preview.
    /// Search can show pending claims explicitly labeled for human review.
    private static func compareLookup(_ request: AgentRequest, project: UUID, agent: AgentService,
                                      memory: MemoryService) async throws {
        let variants: [(String, Int?)] = [("Search", 2), ("Search without expansion", 0), ("Agent preview", nil)]
        for (label, hops) in variants {
            var search = MemoryRequest(request.prompt, project: project, budget: .compact, hops: hops ?? 2)
            search.recordReceipt = false
            search.allowLocalServer = false
            var milliseconds = [Double]()
            var briefing: MemoryBriefing?
            for _ in 0..<10 {
                let begin = ProcessInfo.processInfo.systemUptime
                if hops == nil {
                    briefing = try await agent.sessionReview(request).memory
                } else {
                    briefing = try await memory.retrieve(search)
                }
                milliseconds.append((ProcessInfo.processInfo.systemUptime - begin) * 1_000)
            }
            guard let result = briefing, result.context.contains("warm uncoated cover stock"),
                  !["PRIVATE_TRANSCRIPT", "OTHER_PROJECT"].contains(where: result.context.contains),
                  result.facts.allSatisfy({ fact in
                      fact.project == project && (fact.trust == .confirmed ||
                          (hops != nil && fact.trust == .proposal && fact.object.name == "UNCONFIRMED"))
                  }) else { throw DaymarkError("Unexpected lookup result.") }
            print(label, request.prompt, "returned", result.facts.count,
                  "proposals", result.facts.filter { $0.trust == .proposal }.count,
                  "tokens", result.receipt.estimatedTokens, "p50 ms", String(format: "%.2f", milliseconds.sorted()[4]))
        }
    }

    /// Separate domain and predicate names from the tuning fixture. No
    /// matching words in the handover question. A second query is literal.
    private static func holdout(_ folder: URL) async throws {
        let db = try Database(url: folder.appendingPathComponent("release.sqlite"))
        let project = Project(name: "Release")
        let other = Project(name: "Separate release")
        var task = WorkItem(title: "Coordinate signoff")
        task.projectID = project.id
        try db.save(project)
        try db.save(other)
        try db.save(task)
        let engine = MemoryService(database: db)
        let agent = AgentService(database: db)
        let profile = try agent.saveProfile(AgentProfile(provider: .codex, model: "offline-fixture"))
        var policy = MemoryPolicy()
        policy.providers = [.projects, .tasks, .statements]
        policy.autoBrief = true
        policy.enabled = true
        policy.embedding = .init(provider: .off)
        try engine.configure(policy)
        let records: [Outcome] = [
            ("Library", "requires version", "SDK 5.2", .semantic, "Compatibility depends on SDK 5.2."),
            ("Migration", "accomplished", "rollback verification", .episodic, "The rollback verification passed.")
        ]
        for item in records {
            for id in [project.id, other.id] {
                let value = id == project.id ? item.value : "OUTSIDE " + item.value
                try engine.add(MemoryEntry(subject: item.subject, predicate: item.predicate, object: value,
                                           category: item.kind, details: item.text, projectID: id, method: .model))
            }
        }
        try engine.add(MemoryEntry(subject: "Abandoned test", predicate: "completed", object: "NEGATED", category: .episodic,
                                   projectID: project.id, negated: true, method: .model))
        for item in try engine.timeline(filter: .pending) { try engine.review(item, as: .confirm) }
        try engine.add(MemoryEntry(subject: "Runtime", predicate: "requires", object: "UNCONFIRMED", category: .semantic,
                                   projectID: project.id, method: .model))
        guard let consent = try agent.memoryOptions(profileID: profile.id, taskID: task.id) else {
            throw DaymarkError("Missing release access.")
        }
        try agent.approveBriefings(consent)
        for prompt in ["Prepare tomorrow’s handover.", "SDK 5.2"] {
            let request = AgentRequest(prompt: prompt, profileID: profile.id, taskID: task.id)
            let brief = try await agent.sessionReview(request)
            guard let retrieved = brief.memory, retrieved.facts.allSatisfy({ $0.project == project.id }),
                  !["OUTSIDE", "NEGATED", "UNCONFIRMED"].contains(where: retrieved.context.contains) else {
                throw DaymarkError("Invalid holdout outcome.")
            }
            print("Holdout", prompt, "retrieved", retrieved.facts.map(\.object.name), "tokens", retrieved.receipt.estimatedTokens)
        }
    }
}
