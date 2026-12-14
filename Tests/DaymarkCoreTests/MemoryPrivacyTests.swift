import XCTest
@testable import DaymarkCore

final class MemoryPrivacyTests: XCTestCase {
    private struct Switches: Record {
        static let kind = "preferences"
        var id = UUID()
        var disabled: [String]
        init(_ disabled: [String]) { self.disabled = disabled }
    }

    private func open(_ configure: (inout MemoryPolicy) -> Void = { _ in }) throws -> MemoryService {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Privacy.sqlite"))
        let service = MemoryService(database: db)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.allowTools = true
        policy.providers = Set(MemoryProvider.allCases)
        policy.embedding = .init(provider: .off)
        configure(&policy)
        try service.configure(policy)
        return service
    }

    private func exported(_ service: MemoryService) throws -> String {
        String(decoding: try service.export(), as: UTF8.self)
    }

    func testPrivateAliasAndCopiedCorrectionFollowTheCurrentGrant() throws {
        let service = try open { $0.embedding = .init(provider: .appleEnglish) }
        let db = service.database
        let visible = Note(title: "Materials", body: "Morning uses Clay.")
        var diary = DiaryEntry(day: Date())
        diary.text = "Canarycorn uses Chalk."
        try db.save(visible)
        try db.save(diary)
        try service.configure(MemoryPolicy.current(db).allow(db.memoryPermission(for: .init(diary))))
        let from = try XCTUnwrap(service.entities(named: "Morning").first)
        let to = try XCTUnwrap(service.entities(named: "Canarycorn").first)
        let alias = try service.merge(from, into: to)
        let current = try XCTUnwrap(service.aliases().first)
        XCTAssertEqual(current.label, "Canarycorn")
        XCTAssertEqual(try db.get(MemoryAlias.self, id: alias.id)?.target.name, "")
        let claim = try XCTUnwrap(service.timeline().first { $0.statement == "Canarycorn uses Clay" })
        let correction = try service.correct(claim, object: "Copper", details: "New supplier")
        XCTAssertTrue(try exported(service).contains("Canarycorn"))
        XCTAssertTrue(try service.prepareVectors()?.texts.contains(where: { $0.contains("Canarycorn") }) == true)

        diary.text += "\nNew draft"
        try db.save(diary)
        let reopened = MemoryService(database: try Database(url: db.url))
        let tools = MemoryService(database: db, access: .tools)
        XCTAssertTrue(try tools.entities(named: "Canarycorn").isEmpty)
        XCTAssertTrue(try tools.expand(to.id).isEmpty)
        XCTAssertThrowsError(try tools.fact(claim.id))
        XCTAssertThrowsError(try tools.aliases())
        XCTAssertThrowsError(try reopened.sourceDetail(.init(correction)))
        XCTAssertFalse(try exported(reopened).contains("Canarycorn"))
        XCTAssertFalse(try reopened.prepareVectors()?.texts.contains(where: { $0.contains("Canarycorn") }) == true)
        XCTAssertEqual(try reopened.entities(named: "Morning").first?.id, from.id)
        XCTAssertThrowsError(try reopened.removeAlias(current))
        try service.configure(MemoryPolicy.current(db).excluding(.init(diary)))
        _ = try reopened.synchronize(rebuild: true)
        let hidden = try XCTUnwrap(reopened.aliases().first)
        XCTAssertNil(hidden.label)
        XCTAssertFalse(try exported(reopened).contains("Canarycorn"))
        try reopened.removeAlias(hidden)
        XCTAssertTrue(try reopened.aliases().isEmpty)
    }

    func testAliasChainsAndSplitsNeedAnIndependentTargetInTheirOwnProject() throws {
        let service = try open()
        let db = service.database
        let first = Project(name: "Route")
        let other = Project(name: "Shelter")
        try db.save(first)
        try db.save(other)
        func add(_ name: String, in project: Project) throws -> MemoryEntry {
            let entry = try MemoryEntry(subject: name, predicate: "uses", object: name + " chart",
                                        category: .semantic, projectID: project.id)
            try service.add(entry)
            return entry
        }
        _ = try add("East", in: first)
        let west = try add("West", in: first)
        let south = try add("South", in: first)
        _ = try add("South", in: other)
        let a = try XCTUnwrap(service.entities(named: "East", project: first.id).first)
        let b = try XCTUnwrap(service.entities(named: "West", project: first.id).first)
        let c = try XCTUnwrap(service.entities(named: "South", project: first.id).first)
        _ = try service.merge(a, into: b, project: first.id)
        // A pre-change rule contains a snapshot of the target's old name.
        try db.save(MemoryAlias(entityID: b.id, project: first.id, source: nil,
                                target: MemoryEntity(.concept, "Obsolete name", key: c.id)))
        XCTAssertEqual(try service.entities(named: "East", project: first.id).first?.name, "South")
        XCTAssertFalse(try exported(service).contains("Obsolete name"))
        try service.remove(south)
        XCTAssertEqual(try service.entities(named: "East", project: first.id).first?.name, "West")
        XCTAssertTrue(try service.aliases(project: other.id).isEmpty)
        XCTAssertNil(try service.aliases(project: first.id).first?.label)

        let fact = try XCTUnwrap(service.sourceDetail(.init(west)).facts.first)
        let split = try service.split(fact.subject, in: fact, source: .init(west), name: "Depot")
        let separated = try XCTUnwrap(service.aliases().first { $0.id == split.id })
        XCTAssertEqual(separated.label, "Depot")
        XCTAssertTrue(separated.split)
        try service.remove(west)
        XCTAssertNil(try service.aliases().first { $0.id == split.id }?.label)
        XCTAssertTrue(try service.entities(named: "Depot").isEmpty)
        XCTAssertEqual(try service.entities(named: "East", project: first.id).first?.id, a.id)
    }

    func testUnavailableParentsCannotTurnAssignedRecordsIntoGlobalRecords() throws {
        let service = try open()
        let db = service.database
        let project = Project(name: "Workshop")
        var task = WorkItem(title: "Confidential material")
        task.projectID = project.id
        var note = Note(title: "Inventory", body: "Cedar uses Granite.")
        note.taskID = task.id
        var publicNote = Note(title: "Packing", body: "Label the crates.")
        publicNote.links = [note.id]
        let question = ResearchQuestion(title: "Which bolts?", taskID: task.id)
        var routine = Routine(title: "Morning check", action: .dayPlan, schedule: .daily(minute: 370))
        routine.taskID = task.id
        var report = RoutineRun(routineID: routine.id, startedAt: Date(), scheduled: false)
        report.finishedAt = Date()
        report.status = .succeeded
        var focus = FocusSession(task: task, minutes: 1)
        focus.finish()
        let file = try MemoryFile(name: "Blueprint", text: "Use poplar.", projectID: project.id)
        let entry = try MemoryEntry(subject: "Shelf", predicate: "uses", object: "Steel", category: .semantic, projectID: project.id)
        try db.save(project)
        try db.save(task)
        try db.save(note)
        try db.save(publicNote)
        try db.save(question)
        try db.save(routine)
        try db.save(report)
        try db.save(focus)
        try db.save(file)
        try service.add(entry)
        let visible = Set([task.id, note.id, question.id, routine.id, report.id, focus.id, file.id, entry.id, project.id])
        func indexed() throws -> Set<UUID> { Set(try service.sources().map { $0.key.id }) }
        XCTAssertEqual(try indexed(), visible.union([publicNote.id]))
        XCTAssertFalse(try service.sourceDetail(.init(publicNote)).facts.contains { $0.object.name == note.title })

        var switches = Switches(["projects"])
        try db.save(switches)
        XCTAssertEqual(try indexed(), [publicNote.id])
        switches.disabled = ["tasks"]
        try db.save(switches)
        XCTAssertEqual(try indexed(), [publicNote.id, project.id, file.id, entry.id])
        switches.disabled = []
        try db.save(switches)
        task.tags = ["비공개"]
        try db.save(task)
        XCTAssertEqual(try indexed(), [publicNote.id, project.id, file.id, entry.id])
        task.tags = []
        try db.save(task)
        XCTAssertEqual(try indexed(), visible.union([publicNote.id]))
        try db.delete(Project.self, id: project.id)
        XCTAssertEqual(try indexed(), [publicNote.id])
        try db.save(project)
        XCTAssertEqual(try indexed(), visible.union([publicNote.id]))
        try service.configure(MemoryPolicy.current(db).excluding(.init(project)))
        XCTAssertEqual(try indexed(), [publicNote.id])
        XCTAssertFalse(try exported(service).contains("Granite"))
    }

    func testStableRecordRenameReprojectsOnlyAffectedAliases() throws {
        let service = try open()
        let db = service.database
        let a = WorkItem(title: "Morning")
        var b = WorkItem(title: "Sunrise")
        let c = WorkItem(title: "Evening")
        let d = WorkItem(title: "Sunset")
        for item in [a, b, c, d] { try db.save(item) }
        for (first, second) in [(a, b), (c, d)] {
            let one = try XCTUnwrap(service.entities(named: first.title).first)
            let two = try XCTUnwrap(service.entities(named: second.title).first)
            _ = try service.merge(one, into: two)
        }
        b.title = "Daybreak"
        try db.save(b)
        let delta = try service.synchronize()
        XCTAssertFalse(delta.rebuilt)
        XCTAssertEqual(delta.changedSources, 2)
        XCTAssertEqual(try service.entities(named: a.title).first?.name, b.title)
        XCTAssertEqual(try service.entities(named: c.title).first?.name, d.title)
        XCTAssertEqual(Set(try service.aliases().compactMap(\.label)), [b.title, d.title])
        XCTAssertFalse(try exported(service).contains("Sunrise"))
    }

    func testDirectEvidenceKeepsEarlierReviewKeysAndCorrectionsCheckSplitOrigins() throws {
        let service = try open()
        let db = service.database
        let project = Project(name: "Route")
        try db.save(project)
        let direct = try MemoryEntry(subject: "Forecast", predicate: "uses", object: "Snow",
                                     category: .semantic, projectID: project.id)
        try service.add(direct)
        let directClaim = try XCTUnwrap(service.sourceDetail(.init(direct)).facts.first)
        let proof = try XCTUnwrap(directClaim.evidence.first)
        let oldKey = MemoryKey.fingerprint(MemoryKey.make("o", directClaim.id, proof.id))
        XCTAssertEqual(oldKey, directClaim.revision)
        try service.review(directClaim, as: .reject)
        _ = try service.synchronize(rebuild: true)
        XCTAssertEqual(try service.fact(directClaim.id).trust, .rejected)

        var note = Note(title: "Time", body: "Morning uses Clay.")
        try db.save(note)
        let fact = try XCTUnwrap(service.sourceDetail(.init(note)).facts.first { $0.statement == "Morning uses Clay" })
        let split = try service.split(fact.subject, in: fact, source: .init(note), name: "Dawn")
        let separated = try XCTUnwrap(service.timeline().first { $0.subject.id == split.target.id })
        let correction = try service.correct(separated, object: "Metal", details: "Updated sample")
        XCTAssertEqual(try service.sourceDetail(.init(correction)).facts.first?.statement, "Dawn uses Metal")
        note.body = "Evening uses Clay."
        try db.save(note)
        XCTAssertThrowsError(try service.sourceDetail(.init(correction)))
        XCTAssertFalse(try exported(service).contains("Dawn"))
    }

    func testFeedDigestNeedsItsCurrentOwnerAndRestoresOnReattachment() throws {
        let service = try open()
        let db = service.database
        let job = Routine(title: "Weekly reading", action: .feed, schedule: .daily(minute: 300))
        let entry = RoutineEntry(key: "1", title: "Field guide", detail: "Cedar", url: URL(string: "https://example.invalid/1"))
        let note = try XCTUnwrap(RoutineDigest.feed(job, entries: [entry], at: Date()).note)
        try db.save(job)
        try db.save(note)
        XCTAssertThrowsError(try service.sourceDetail(.init(note)))
        var run = RoutineRun(routineID: job.id, startedAt: Date(), scheduled: false)
        run.finishedAt = Date()
        run.status = .succeeded
        run.noteID = note.id
        try db.save(run)
        XCTAssertTrue(try service.sourceDetail(.init(note)).facts.contains { $0.readerText.contains("Field guide") })
        try db.delete(RoutineRun.self, id: run.id)
        XCTAssertThrowsError(try service.sourceDetail(.init(note)))
        try db.save(run)
        XCTAssertTrue(try exported(service).contains("Field guide"))
        try service.configure(MemoryPolicy.current(db).excluding(.init(job)))
        XCTAssertFalse(try exported(service).contains("Field guide"))
    }

    func testLinkedRenameChangesReviewAndReceiptRevision() async throws {
        let service = try open()
        let db = service.database
        var task = WorkItem(title: "Amber")
        var note = Note(title: "Sketch", body: "Draft")
        note.taskID = task.id
        try db.save(task)
        try db.save(note)
        let tools = MemoryService(database: db, access: .tools)
        let response = try await tools.retrieve(.init("Amber"))
        let prior = try XCTUnwrap(response.facts.first { $0.predicate.rawValue == "concerns" })
        task.title = "Aquamarine"
        try db.save(task)
        let revised = try tools.fact(prior.id)
        XCTAssertEqual(revised.object.name, task.title)
        XCTAssertNotEqual(revised.revision, prior.revision)
        XCTAssertThrowsError(try tools.evidence(prior.id, revision: prior.revision))
        XCTAssertThrowsError(try service.review(prior, as: .confirm))
        XCTAssertFalse(try tools.explain(response.receipt.id).context.contains(task.title))
    }

    func testDuplicateCitedProposalsSurviveRemovingOneWithoutInflatingSupport() throws {
        let service = try open()
        let db = service.database
        let note = Note(title: "Report", body: "Meeting notes")
        try db.save(note)
        let evidence = try XCTUnwrap(service.timeline().first?.evidence.first)
        func proposal() throws -> MemoryEntry {
            try MemoryEntry(subject: "Inspector", predicate: "chose", object: "Glass",
                            category: .decision, method: .model, citation: evidence)
        }
        let a = try proposal(), b = try proposal()
        try service.add(a)
        _ = try service.synchronize()
        try service.add(b)
        let unrelated = try MemoryEntry(subject: "Room", predicate: "requires", object: "Lamp", category: .semantic)
        try service.add(unrelated)
        let fact = try XCTUnwrap(service.sourceDetail(.init(a)).facts.first)
        XCTAssertEqual(try service.sourceDetail(.init(b)).facts.first, fact)
        XCTAssertEqual(fact.evidenceCount, 1)
        XCTAssertEqual(try service.evidence(fact.id).count, 1)
        XCTAssertTrue(try service.evidence(fact.id, limit: 1, offset: 1).isEmpty)
        _ = try service.synchronize(rebuild: true)
        XCTAssertEqual(try service.fact(fact.id), fact)
        try service.remove(b)
        XCTAssertEqual(try service.sourceDetail(.init(a)).facts.first?.id, fact.id)
        XCTAssertEqual(try service.evidence(fact.id).first?.source, .init(note))
        try db.delete(Note.self, id: note.id)
        XCTAssertThrowsError(try service.fact(fact.id))
        XCTAssertThrowsError(try service.sourceDetail(.init(a)))
    }

    func testPrivateGeneratedAttachmentsAndParentConversations() throws {
        let service = try open()
        let db = service.database
        var note = Note(title: "Letters", body: "Canarypaper uses Fountain pen.")
        try db.save(note)
        var parent = AgentRun(title: "Index", agent: "Example", provider: .omlx)
        parent.status = .completed
        parent.noteIDs = [note.id]
        parent.output = "Canarypaper uses Fountain pen."
        var reply = AgentRun(title: "Reply", agent: "Example", provider: .omlx)
        reply.status = .completed
        reply.parentRunID = parent.id
        reply.output = "Canarypaper chose Blue ink."
        try db.save(parent)
        try db.save(reply)
        var grants = try MemoryPolicy.current(db).allow(db.memoryPermission(for: .init(reply)))
        try service.configure(grants)
        XCTAssertThrowsError(try service.sourceDetail(.init(reply)))
        grants = try MemoryPolicy.current(db).allow(db.memoryPermission(for: .init(parent)))
        try service.configure(grants)
        XCTAssertTrue(try exported(service).contains("Blue ink"))
        note.tags = ["#private"]
        try db.save(note)
        XCTAssertFalse(try exported(service).contains("Canarypaper"))
        note.tags = []
        try db.save(note)
        XCTAssertTrue(try exported(service).contains("Blue ink"))
        parent.output = "Updated review"
        try db.save(parent)
        XCTAssertThrowsError(try service.sourceDetail(.init(reply)))
        XCTAssertFalse(try exported(service).contains("Blue ink"))
    }

    func testResearchOnlyContributesTheCurrentAuthoredAnswer() throws {
        let service = try open()
        let db = service.database
        var source = Note(title: "Canarybook", body: "Canarypassage uses Lime.")
        var question = ResearchQuestion(title: "Which route?")
        question.sourceIDs = [source.id]
        let range = NSRange(location: 0, length: source.body.utf16.count)
        question.highlights = [try ResearchHighlight(source: source, range: range)]
        try db.save(source)
        try db.save(question)
        let answer = try ResearchService(database: db).synthesize("Use the ferry.", for: question)
        XCTAssertTrue(answer.body.contains("Canarybook"))
        XCTAssertTrue(answer.body.contains("Canarypassage"))
        XCTAssertTrue(try service.sourceDetail(.init(answer)).facts.contains { $0.readerText.contains("Use the ferry.") })
        source.tags = ["private"]
        try db.save(source)
        let after = try exported(service)
        XCTAssertTrue(after.contains("Use the ferry."))
        XCTAssertFalse(after.contains("Canarybook"))
        XCTAssertFalse(after.contains("Canarypassage"))
        try service.configure(MemoryPolicy.current(db).excluding(.init(question)))
        XCTAssertThrowsError(try service.sourceDetail(.init(answer)))
        XCTAssertFalse(try exported(service).contains("Which route?"))
        XCTAssertFalse(try exported(service).contains("Use the ferry."))
    }

    func testEditedRoutineSummariesCannotExposePrivateTasks() throws {
        let service = try open()
        let db = service.database
        let now = Date()
        let routine = Routine(title: "Morning plan", action: .dayPlan, schedule: .daily(minute: 450))
        var hidden = WorkItem(title: "Canarybox")
        hidden.day = now
        hidden.tags = ["no-memory"]
        var digest = try XCTUnwrap(RoutineDigest.tasks(routine, items: [hidden], at: now).note)
        XCTAssertTrue(digest.body.contains("Canarybox"))
        try db.save(routine)
        try db.save(hidden)
        try db.save(digest)
        XCTAssertFalse(try exported(service).contains("Canarybox"))
        digest.body += "\nPersonal note"
        XCTAssertNil(digest.digest)
        try db.save(digest)
        XCTAssertFalse(try exported(service).contains("Canarybox"))
    }

    func testEscapedCredentialPatternsAndOrdinaryMultilineText() throws {
        let service = try open()
        let db = service.database
        let hidden = [
            "One line.\napi_key: synthetic_fixture",
            "JSON \"password\": \"synthetic_fixture\"",
            "One\tclient_secret=synthetic_fixture",
            "First paragraph\u{0}synthetic_fixture"
        ]
        for text in hidden {
            try db.save(Note(title: "Restricted", body: text))
            XCTAssertThrowsError(try service.add(MemoryEntry(subject: "Team", predicate: "uses", object: "Pine",
                                                            category: .semantic, details: text)))
        }
        let ordinary = Note(title: "회의", body: "다음 회의 준비\nBring the \"finished\" sample.")
        try db.save(ordinary)
        XCTAssertEqual(try service.sources().map(\.key), [.init(ordinary)])
        XCTAssertFalse(try exported(service).contains("synthetic_fixture"))
    }

    func testForgettingPersistsAcrossMergeUndoAndRebuild() throws {
        let service = try open()
        for (subject, object) in [("Mercury", "Brass"), ("Mercury", "Air"), ("Mars", "Sun")] {
            try service.add(MemoryEntry(subject: subject, predicate: "uses", object: object, category: .semantic))
        }
        let old = try XCTUnwrap(service.timeline().first { $0.object.name == "Brass" })
        let target = try XCTUnwrap(service.entities(named: "Mars").first)
        try service.review(old, as: .forget)
        let alias = try service.merge(old.subject, into: target)
        XCTAssertTrue(try service.entities(named: "Brass").isEmpty)
        let merged = try XCTUnwrap(service.timeline().first { $0.statement == "Mars uses Air" })
        try service.review(merged, as: .forget)
        try service.removeAlias(alias)
        _ = try service.synchronize(rebuild: true)
        XCTAssertEqual(try service.timeline().map(\.statement), ["Mars uses Sun"])
    }

    func testForgettingASplitDoesNotSuppressOtherSourcesWithTheOriginalName() throws {
        let service = try open()
        let a = try MemoryEntry(subject: "Morning", predicate: "uses", object: "Clay", category: .semantic)
        let b = try MemoryEntry(subject: "Morning", predicate: "uses", object: "Clay", category: .semantic)
        try service.add(a)
        try service.add(b)
        let claim = try XCTUnwrap(service.timeline().first)
        let rule = try service.split(claim.subject, in: claim, source: .init(a), name: "Dawn")
        let separated = try XCTUnwrap(service.sourceDetail(.init(a)).facts.first)
        try service.review(separated, as: .forget)
        _ = try service.synchronize(rebuild: true)
        let survivor = try service.fact(claim.id)
        XCTAssertEqual(survivor.evidenceCount, 1)
        XCTAssertEqual(survivor.evidence.first?.source, .init(b))
        try service.removeAlias(rule)
        XCTAssertEqual(try service.fact(claim.id), survivor)
    }

    func testInactiveAliasSummaryAndAutomaticBriefingWriteBoundary() throws {
        let service = try open {
            $0.allowProposals = true
            $0.autoBrief = true
        }
        let db = service.database
        let a = try MemoryEntry(subject: "Amber", predicate: "uses", object: "Clay", category: .semantic)
        let b = try MemoryEntry(subject: "Opal", predicate: "uses", object: "Chalk", category: .semantic)
        try service.add(a)
        try service.add(b)
        let from = try XCTUnwrap(service.entities(named: "Amber").first)
        let to = try XCTUnwrap(service.entities(named: "Opal").first)
        _ = try service.merge(from, into: to)
        try service.remove(a)
        let inactive = try XCTUnwrap(service.aliases().first)
        XCTAssertNil(inactive.label)
        try service.removeAlias(inactive)
        let assistant = MemoryService(database: db, access: .assistant)
        XCTAssertEqual(try assistant.timeline().count, 1)
        let proposal = try MemoryEntry(subject: "Team", predicate: "prefers", object: "Doors",
                                       category: .preference, method: .worker)
        XCTAssertThrowsError(try assistant.add(proposal))
        try db.save(Switches(["agents"]))
        XCTAssertThrowsError(try assistant.timeline())
        XCTAssertEqual(try service.timeline().count, 1)
    }

    func testReplacementCannotExtendAnExpiredStatementOrReverseItsMeaning() throws {
        let service = try open()
        let ended = MemoryKey.second(Date().addingTimeInterval(-120))
        let previous = try MemoryEntry(subject: "Case", predicate: "uses", object: "Paper", category: .decision,
                                       starts: ended.addingTimeInterval(-60), ends: ended, negated: true)
        let next = try MemoryEntry(subject: "Case", predicate: "uses", object: "Paper", category: .decision)
        try service.add(previous)
        try service.add(next)
        let older = try XCTUnwrap(service.timeline(filter: .former).first)
        let newer = try XCTUnwrap(service.timeline(filter: .current).first)
        XCTAssertEqual(older.statement, "Negated claim “Case uses Paper”")
        try service.review(older, as: .replace, replacement: newer)
        let replaced = try service.fact(older.id)
        XCTAssertEqual(replaced.validUntil, ended)
        XCTAssertFalse(replaced.active(at: ended.addingTimeInterval(1)))
        XCTAssertTrue(replaced.active(at: ended.addingTimeInterval(-1)))
    }

    func testSelectedReplyCannotCrossItsAttachmentsProject() throws {
        let project = Project(name: "Harbor"), other = Project(name: "Hill")
        let service = try open { $0.toolProjectID = project.id }
        let db = service.database
        var a = WorkItem(title: "Dock"), b = WorkItem(title: "Path")
        a.projectID = project.id
        b.projectID = other.id
        var note = Note(title: "Bridge", body: "Outside this project")
        note.taskID = b.id
        var reply = AgentRun(title: "Review", agent: "Example", provider: .omlx)
        reply.taskID = a.id
        reply.noteIDs = [note.id]
        reply.status = .completed
        reply.output = "Canarypath uses Maple."
        try db.save(project)
        try db.save(other)
        try db.save(a)
        try db.save(b)
        try db.save(note)
        try db.save(reply)
        try service.configure(MemoryPolicy.current(db).allow(db.memoryPermission(for: .init(reply))))
        let tools = MemoryService(database: db, access: .tools)
        XCTAssertTrue(try tools.entities(named: "Canarypath").isEmpty)
        note.taskID = a.id
        try db.save(note)
        XCTAssertEqual(try tools.entities(named: "Canarypath").count, 1)
        note.taskID = b.id
        try db.save(note)
        XCTAssertTrue(try tools.entities(named: "Canarypath").isEmpty)
    }

    func testRestoredWorkspaceRejectsAnOldCatalogWithMatchingRowCounts() throws {
        let service = try open()
        let db = service.database
        var note = Note(title: "Supplies", body: "Privatepaper uses Ink.")
        try db.save(note)
        let old = try XCTUnwrap(service.entities(named: "Privatepaper").first)
        let folder = db.url.deletingLastPathComponent()
        let source = try Database(url: folder.appendingPathComponent("Snapshot.sqlite"))
        try source.save(MemoryPolicy.current(db))
        note.body = "Sample uses Clay."
        try source.save(note)
        let copy = folder.appendingPathComponent("Restored.sqlite")
        try source.backup(to: copy)
        let restored = try Database(url: copy)
        // Simulate restoring the workspace under a previously used name.
        // The saved policy, row IDs, sequences and per-kind counts match.
        try FileManager.default.copyItem(at: MemoryCatalog.directory(db), to: MemoryCatalog.directory(restored))
        let opened = MemoryService(database: restored)
        XCTAssertTrue(try opened.synchronize().rebuilt)
        XCTAssertTrue(try opened.expand(old.id).isEmpty)
        XCTAssertEqual(try opened.entities(named: "Sample").count, 1)
        XCTAssertFalse(try exported(opened).contains("Privatepaper"))
    }

    func testProjectRestrictedToolsCannotUseGlobalMetricsOrCrossProjectPaths() async throws {
        let publicProject = Project(name: "Open")
        let other = Project(name: "Closed")
        let service = try open { $0.toolProjectID = publicProject.id }
        let db = service.database
        try db.save(publicProject)
        try db.save(other)
        let tools = MemoryService(database: db, access: .tools)
        let a = try MemoryEntry(subject: "Dock", predicate: "uses", object: "Bridge",
                                category: .semantic, projectID: publicProject.id)
        let b = try MemoryEntry(subject: "Bridge", predicate: "uses", object: "Private route",
                                category: .semantic, projectID: other.id)
        try service.add(a)
        let before = try await tools.retrieve(.init("Bridge"))
        try service.add(b)
        let closed = try XCTUnwrap(service.sourceDetail(.init(b)).facts.first)
        let start = try XCTUnwrap(tools.entities(named: "Dock").first)
        let after = try await tools.retrieve(.init("Bridge"))
        XCTAssertEqual(before.receipt.selections.map(\.signals), after.receipt.selections.map(\.signals))
        XCTAssertEqual(before.receipt.baselineTokens, after.receipt.baselineTokens)
        XCTAssertTrue(try tools.path(from: start.id, to: closed.object.id).isEmpty)
        XCTAssertTrue(try tools.expand(closed.object.id).isEmpty)
        XCTAssertTrue(try tools.similar(to: closed.id).isEmpty)
        XCTAssertThrowsError(try tools.synchronize())
        XCTAssertThrowsError(try tools.evidence(closed.id))
        XCTAssertNil(try tools.stats().catalogBytes)
        let outside = try await service.retrieve(.init("Private route", project: other.id))
        XCTAssertThrowsError(try tools.explain(outside.receipt.id))
        XCTAssertEqual(try tools.receipts().count, 2)
    }
}
