import XCTest
@testable import DaymarkCore

private actor SessionTransport: AgentTransporting {
    private(set) var messages = [String]()

    func send(profile: AgentProfile, key: String?, message: String,
              progress: @escaping @Sendable (String) -> Void) async throws -> AgentResponse {
        messages.append(message)
        progress("Preparing a fixture")
        return AgentResponse(text: "Proofreader chose the matte cover.\nTeam prefers Indigo.",
                             model: "fixture", usage: AgentUsage(inputTokens: 513, outputTokens: 32))
    }
}

private struct SessionSecrets: AgentSecrets {
    let duringLookup: (@Sendable (AgentProfile) throws -> Void)?
    func read(_ profile: AgentProfile) throws -> String? {
        try duringLookup?(profile)
        return "test-only"
    }
    func set(_ key: String?, for profile: AgentProfile) throws {}
}

final class AgentMemoryTests: XCTestCase {
    private struct Fixture {
        let db: Database
        let agent: AgentService
        let memory: MemoryService
        let transport: SessionTransport
        let project: Project
        let task: WorkItem
        let profile: AgentProfile
        var request: AgentRequest {
            AgentRequest(prompt: "Review cover decisions for the exhibition.", profileID: profile.id, taskID: task.id)
        }

        func options() throws -> AgentMemoryOptions {
            try XCTUnwrap(agent.memoryOptions(profileID: profile.id, taskID: task.id))
        }

        func approve() throws {
            try agent.approveBriefings(options())
        }

        func updatePolicy(_ apply: (inout MemoryPolicy) -> Void) throws {
            var policy = try MemoryPolicy.current(db)
            apply(&policy)
            try memory.configure(policy)
        }
    }

    private func fixture(provider: AgentProvider = .omlx, duringLookup: (@Sendable (Database, AgentProfile) throws -> Void)? = nil) throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("workspace.sqlite"))
        let transport = SessionTransport()
        let secrets = SessionSecrets { profile in try duringLookup?(db, profile) }
        let agent = AgentService(database: db, secrets: secrets, transport: transport)
        let profile = try agent.saveProfile(AgentProfile(provider: provider, model: "fixture"),
                                            apiKey: provider.requiresKey ? "test-only" : nil)
        let project = Project(name: "Exhibition")
        var task = WorkItem(title: "Choose a cover")
        task.projectID = project.id
        try db.save(project)
        try db.save(task)
        let memory = MemoryService(database: db)
        XCTAssertNil(try agent.memoryOptions(profileID: profile.id, taskID: task.id))
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.projects, .tasks, .library, .sessions, .statements]
        policy.embedding = .init(provider: .off)
        policy.autoBrief = true
        policy.offerConsolidation = true
        try memory.configure(policy)
        return Fixture(db: db, agent: agent, memory: memory, transport: transport, project: project, task: task, profile: profile)
    }

    private func expectBlocked(_ request: AgentRequest, by agent: AgentService, tools: Bool = false) async {
        do {
            _ = try await agent.sessionReview(request, fromTools: tools)
            XCTFail("A session with missing or stale permission was allowed")
        } catch {}
    }

    func testProjectPrioritiesReachTheAuthorizedPreviewWithoutCreatingAGrant() async throws {
        let f = try fixture()
        let entry = try MemoryEntry(subject: "Cover", predicate: "uses", object: "Rose paper",
                                    category: .decision, projectID: f.project.id)
        try f.memory.add(entry)
        var trial = try await f.memory.tryPriorities(project: f.project.id, query: f.request.prompt)
        let row = try XCTUnwrap(trial.rows.first { $0.fact.object.name == "Rose paper" })
        try trial.set(.prefer, for: row.id)
        try f.memory.savePriorities(trial)
        await expectBlocked(f.request, by: f.agent)
        try f.approve()
        let preview = try await f.agent.sessionReview(f.request)
        let selection = try XCTUnwrap(preview.memory?.receipt.selections.first { $0.id == row.id })
        XCTAssertTrue(selection.reasons.contains("Preferred in project briefings"))
        XCTAssertFalse(preview.message.contains("Preferred in project briefings"))
        XCTAssertTrue(preview.message.contains("Rose paper"))
        XCTAssertTrue(try f.memory.receipts().isEmpty)
        let messages = await f.transport.messages
        XCTAssertTrue(messages.isEmpty)
    }

    func testProjectGrantsRequireAnAuthorizedTaskAndCurrentConnection() async throws {
        let f = try fixture()
        let original = try f.options()
        XCTAssertFalse(original.approved)
        await expectBlocked(f.request, by: f.agent)
        try f.approve()
        XCTAssertTrue(try f.options().approved)
        var request = f.request
        request.taskID = nil
        await expectBlocked(request, by: f.agent)
        let other = Project(name: "Separate exhibition")
        var task = WorkItem(title: "Separate cover")
        task.projectID = other.id
        try f.db.save(other)
        try f.db.save(task)
        request.taskID = task.id
        await expectBlocked(request, by: f.agent)
        try f.agent.approveBriefings(XCTUnwrap(f.agent.memoryOptions(profileID: f.profile.id, taskID: task.id)))
        XCTAssertEqual(try f.options().savedGrants, 2)
        try f.agent.revokeBriefings(profileID: f.profile.id, projectID: other.id)
        await expectBlocked(request, by: f.agent)
        XCTAssertTrue(try f.options().approved)
        task.projectID = f.project.id
        task.tags = ["no-memory"]
        try f.db.save(task)
        await expectBlocked(request, by: f.agent)
        var changed = f.profile
        changed.endpoint = "http://127.0.0.1:7001/v1"
        try f.agent.saveProfile(changed)
        await expectBlocked(f.request, by: f.agent)
        try f.agent.saveProfile(f.profile)
        XCTAssertFalse(try f.options().approved)
        XCTAssertThrowsError(try f.agent.approveBriefings(original))
        try f.agent.deleteProfile(f.profile.id)
        XCTAssertNil(try f.db.get(AgentMemoryGrant.self, id: f.profile.id))
    }

    func testBriefingUsesOnlyItsProjectAndNeverEntersTheStoredPrompt() async throws {
        let f = try fixture()
        let item = try MemoryEntry(subject: "Cover", predicate: "decided", object: "Frosted blue", category: .decision, projectID: f.project.id)
        try f.memory.add(item)
        try f.memory.add(MemoryEntry(subject: "Cover", predicate: "rejected", object: "Unverified orange", category: .negative,
                                     projectID: f.project.id, method: .model))
        let other = Project(name: "Separate")
        try f.db.save(other)
        try f.memory.add(MemoryEntry(subject: "Cover", predicate: "decided", object: "Private purple", category: .decision,
                                     projectID: other.id))
        try f.approve()
        let plain = try f.agent.review(f.request)
        XCTAssertNil(plain.memory)
        XCTAssertFalse(plain.message.contains("Frosted blue"))
        let review = try await f.agent.sessionReview(f.request)
        let evidence = try XCTUnwrap(review.memory)
        XCTAssertFalse(evidence.facts.isEmpty)
        XCTAssertTrue(evidence.facts.allSatisfy { $0.project == f.project.id })
        XCTAssertTrue(review.message.contains("Frosted blue"))
        XCTAssertFalse(review.message.contains("Private purple"))
        XCTAssertFalse(review.message.contains("Unverified orange"))
        XCTAssertTrue(review.message.hasSuffix(evidence.context))
        XCTAssertLessThanOrEqual(evidence.receipt.estimatedTokens, evidence.receipt.budget)
        XCTAssertTrue(try f.memory.receipts().isEmpty)
        let queued = try f.agent.prepare(f.request, reviewed: review)
        XCTAssertThrowsError(try f.agent.prepare(f.request, reviewed: review))
        XCTAssertEqual(queued.id, evidence.receipt.run)
        let stored = try Database.encoder().encode(queued)
        XCTAssertFalse(String(decoding: stored, as: UTF8.self).contains("Frosted blue"))
        let result = try await f.agent.execute(queued.id)
        XCTAssertEqual(result.status, .completed, result.summary)
        XCTAssertEqual(result.prompt, f.request.prompt)
        XCTAssertNil(result.pendingMemory)
        XCTAssertEqual(result.usage.inputTokens, 513)
        XCTAssertEqual(result.usage.outputTokens, 32)
        let outbound = await f.transport.messages
        XCTAssertEqual(outbound, [review.message])
        XCTAssertEqual(try f.memory.receipts(run: result.id).map(\.id), [evidence.receipt.id])
        XCTAssertEqual(try f.agent.sentBriefing(for: result.id).context, evidence.context)
        var followUp = f.request
        followUp.parentRunID = result.id
        followUp.prompt = "Any risks?"
        XCTAssertFalse(try f.agent.review(followUp).message.contains("Frosted blue"))
        let next = try await f.agent.sessionReview(followUp)
        XCTAssertEqual(next.message.components(separatedBy: MemoryContext.preamble).count, 2)
        try f.memory.remove(item)
        let explanation = try f.agent.sentBriefing(for: result.id)
        XCTAssertTrue(explanation.changed)
        XCTAssertFalse(explanation.context.contains("Frosted blue"))
    }

    func testIdenticalReviewedBytesReachEveryTransportFamily() async throws {
        for provider in [AgentProvider.codex, .claude, .geminiCLI, .antigravity, .ollama, .openAI] {
            let f = try fixture(provider: provider)
            try f.memory.add(MemoryEntry(subject: "Cover", predicate: "decided", object: "Proof paper", category: .decision,
                                         projectID: f.project.id))
            try f.approve()
            let review = try await f.agent.sessionReview(f.request)
            XCTAssertTrue(review.message.contains(MemoryContext.preamble))
            let result = try await f.agent.execute(f.agent.prepare(f.request, reviewed: review).id)
            XCTAssertEqual(result.status, .completed, provider.label + " " + result.summary)
            let sent = await f.transport.messages
            XCTAssertEqual(sent, [review.message])
        }
    }

    func testLatePermissionRevocationDuringCredentialLookupPreventsSending() async throws {
        let f = try fixture(provider: .openAI) { db, profile in
            try AgentService(database: db).revokeBriefings(profileID: profile.id)
        }
        try f.approve()
        let review = try await f.agent.sessionReview(f.request)
        let result = try await f.agent.execute(f.agent.prepare(f.request, reviewed: review).id)
        XCTAssertEqual(result.status, .failed)
        XCTAssertNil(result.pendingMemory)
        XCTAssertNil(result.memoryReceiptID)
        XCTAssertTrue(try f.memory.receipts(run: result.id).isEmpty)
        let calls = await f.transport.messages
        XCTAssertTrue(calls.isEmpty)
    }

    func testSourceAndConnectionChangesBeforeAndAfterQueueFailClosed() async throws {
        let f = try fixture()
        let item = try MemoryEntry(subject: "Cover", predicate: "decided", object: "Frosted blue", category: .decision,
                                   projectID: f.project.id)
        try f.memory.add(item)
        try f.approve()
        let review = try await f.agent.sessionReview(f.request)
        XCTAssertTrue(review.message.contains("Frosted blue"))
        try f.memory.remove(item)
        XCTAssertThrowsError(try f.agent.prepare(f.request, reviewed: review))
        let refreshed = try await f.agent.sessionReview(f.request)
        var edit = f.request
        edit.prompt = "A different topic"
        XCTAssertThrowsError(try f.agent.prepare(edit, reviewed: refreshed))
        let queued = try f.agent.prepare(f.request, reviewed: refreshed)
        var profile = f.profile
        profile.model = "another-model"
        try f.agent.saveProfile(profile)
        let switched = try await f.agent.execute(queued.id)
        XCTAssertEqual(switched.status, .failed)
        try f.approve()
        let current = try await f.agent.sessionReview(f.request)
        let next = try f.agent.prepare(f.request, reviewed: current)
        try f.updatePolicy { $0.providers.remove(.projects) }
        let disabled = try await f.agent.execute(next.id)
        XCTAssertEqual(disabled.status, .failed)
        let sent = await f.transport.messages
        XCTAssertTrue(sent.isEmpty)
    }

    func testToolAccessUsesBothTheApprovedDestinationAndToolProject() async throws {
        let f = try fixture()
        try f.approve()
        await expectBlocked(f.request, by: f.agent, tools: true)
        try f.updatePolicy { $0.allowTools = true; $0.toolProjectID = UUID() }
        XCTAssertFalse(try f.options().approved)
        try f.approve()
        await expectBlocked(f.request, by: f.agent, tools: true)
        try f.updatePolicy { $0.toolProjectID = f.project.id }
        await expectBlocked(f.request, by: f.agent, tools: true)
        try f.approve()
        let preview = try await f.agent.sessionReview(f.request, fromTools: true)
        let same = try await f.agent.sessionReview(f.request, fromTools: true)
        XCTAssertNotNil(preview.memoryDigest)
        XCTAssertEqual(same.memoryDigest, preview.memoryDigest)
        XCTAssertEqual(same.message, preview.message)
        try f.agent.revokeBriefings(profileID: f.profile.id)
        try f.approve()
        let newGrant = try await f.agent.sessionReview(f.request, fromTools: true)
        XCTAssertNotEqual(preview.memoryDigest, newGrant.memoryDigest)
        XCTAssertThrowsError(try f.agent.prepare(f.request, reviewed: preview))
    }

    func testVectorPreflightRespectsToolRestrictionAndTaskMembership() async throws {
        let f = try fixture()
        let privateProject = Project(name: "Second project")
        var other = WorkItem(title: "Outside this project")
        other.projectID = privateProject.id
        let unassigned = WorkItem(title: "No project")
        try f.db.save(privateProject)
        try f.db.save(other)
        try f.db.save(unassigned)
        try f.updatePolicy {
            $0.embedding = .init(provider: .server)
            $0.allowTools = true
            $0.toolProjectID = f.project.id
            $0.indexOnLoopback = false
        }
        // Write a synthetic vector only for the neighboring project. Never
        // request model inference or enable local server access in this test.
        let fact = try XCTUnwrap(f.memory.timeline(project: privateProject.id).first)
        try f.memory.withIndex(write: true) { store, _, _ in
            let state = try XCTUnwrap(store.state())
            var vector = [Float](repeating: 0, count: 384)
            vector[0] = 1
            try store.storeVector(vector, key: "fixture")
            try store.db.memoryQuery("INSERT INTO representations VALUES (?,0,'fixture')", [fact.id])
            try store.index.apply(upsert: [fact.edge(vectors: [vector])])
            try store.save(.init(scan: state.scan, generation: store.index.stats().generation,
                                 nextChange: state.nextChange, synced: state.synced,
                                 affected: state.affected, indexed: state.indexed))
        }
        let tools = MemoryService(database: f.db, access: .tools)
        var request = MemoryRequest("Cover")
        request.allowLocalServer = false
        request.recordReceipt = false
        let restricted = try await tools.retrieve(request)
        XCTAssertEqual(restricted.receipt.project, f.project.id)
        XCTAssertEqual(restricted.receipt.fallback, "No indexed vectors yet")
        request.task = f.task.id
        let byTask = try await f.memory.retrieve(request)
        XCTAssertEqual(byTask.receipt.project, f.project.id)
        XCTAssertEqual(byTask.receipt.fallback, restricted.receipt.fallback)
        request.task = other.id
        let fullAccess = try await f.memory.retrieve(request)
        XCTAssertEqual(fullAccess.receipt.project, privateProject.id)
        XCTAssertEqual(fullAccess.receipt.fallback, "The query stayed on this Mac")
        do {
            _ = try await tools.retrieve(request)
            XCTFail("A task outside the permitted project passed preflight.")
        } catch {}
        request.task = unassigned.id
        do {
            _ = try await f.memory.retrieve(request)
            XCTFail("A task with no visible project widened the search.")
        } catch {}
        XCTAssertTrue(try f.memory.receipts().isEmpty)
    }

    func testHandoffNeedsExactSourceApprovalAndSeparateHumanConfirmation() async throws {
        let f = try fixture()
        let result = try await f.agent.run(f.request)
        let manual = try XCTUnwrap(f.agent.handoffReview(result.id))
        XCTAssertTrue(manual.passages.isEmpty)
        XCTAssertThrowsError(try f.agent.proposeHandoff(manual, subject: "Cover", predicate: "decided",
                                                       object: "Blue paper", category: .decision, passageID: "made-up"))
        let permission = try f.db.memoryPermission(for: .init(result))
        try f.updatePolicy { $0 = $0.allow(permission) }
        let review = try XCTUnwrap(f.agent.handoffReview(result.id))
        let passage = try XCTUnwrap(review.passages.first { $0.predicate == "prefers" })
        let outcome = try f.agent.proposeHandoff(review, subject: passage.subject, predicate: passage.predicate,
                                                object: "Natural indigo", category: .preference, passageID: passage.id)
        XCTAssertEqual(outcome.runID, result.id)
        XCTAssertEqual(outcome.projectID, f.project.id)
        XCTAssertEqual(outcome.method, .model)
        XCTAssertEqual(outcome.citation?.source, .init(result))
        XCTAssertEqual(outcome.citation?.quote, "Team prefers Indigo.")
        XCTAssertThrowsError(try f.agent.proposeHandoff(review, subject: passage.subject, predicate: passage.predicate,
                                                       object: "Natural indigo", category: .preference, passageID: passage.id))
        let claim = try XCTUnwrap(f.memory.timeline(project: f.project.id).first { $0.object.name == "Natural indigo" })
        XCTAssertEqual(claim.trust, .proposal)
        try f.approve()
        let before = try await f.agent.sessionReview(f.request)
        XCTAssertFalse(before.message.contains("Natural indigo"))
        try f.memory.review(claim, as: .confirm)
        XCTAssertEqual(try f.memory.fact(claim.id).trust, .confirmed)
        let after = try await f.agent.sessionReview(f.request)
        XCTAssertTrue(after.message.contains("Natural indigo"))
        var edited = result
        edited.output = "Edited"
        try f.db.save(edited)
        XCTAssertThrowsError(try f.agent.proposeHandoff(review, subject: "Team", predicate: "uses",
                                                       object: "Red", category: .semantic, passageID: passage.id))
        XCTAssertTrue(try XCTUnwrap(f.agent.handoffReview(edited.id)).passages.isEmpty)
        XCTAssertThrowsError(try f.memory.fact(claim.id))
    }

    func testFailedSessionAndAllSevenKindsRemainProposals() throws {
        let f = try fixture()
        var run = try f.agent.prepare(f.request)
        XCTAssertNil(try f.agent.handoffReview(run.id))
        run.status = .failed
        run.summary = "Unapproved private failure text"
        try f.db.save(run)
        let review = try XCTUnwrap(f.agent.handoffReview(run.id))
        XCTAssertTrue(review.failed)
        XCTAssertTrue(review.passages.isEmpty)
        for kind in MemoryClass.allCases {
            let item = try f.agent.proposeHandoff(review, subject: "Project", predicate: "reported",
                                                 object: "Outcome " + kind.rawValue, category: kind)
            XCTAssertNil(item.citation)
            XCTAssertFalse(item.details.contains(run.summary))
        }
        let drafts = try f.memory.timeline(project: f.project.id).filter { $0.method == .model }
        XCTAssertEqual(drafts.count, 7)
        XCTAssertTrue(drafts.allSatisfy { $0.trust == .proposal })
        run.maskedDraft = true
        try f.db.save(run)
        XCTAssertNil(try f.agent.handoffReview(run.id))
        run.maskedDraft = false
        run.diaryAssist = true
        try f.db.save(run)
        XCTAssertNil(try f.agent.handoffReview(run.id))
        run.diaryAssist = nil
        run.memoryExtraction = true
        try f.db.save(run)
        XCTAssertNil(try f.agent.handoffReview(run.id))
        run.memoryExtraction = nil
        try f.db.save(run)
        try f.updatePolicy { $0.offerConsolidation = false }
        XCTAssertNil(try f.agent.handoffReview(run.id))
    }

    func testOnlySingleSourceDuplicatesOfCompleteCurrentAttachmentsAreOmitted() async throws {
        let f = try fixture()
        var note = Note(title: "Cover options", body: "Cover uses Linen.\nCover prefers Slate.")
        note.taskID = f.task.id
        try f.db.save(note)
        try f.approve()
        var request = f.request
        request.noteIDs = [note.id]
        let first = try await f.agent.sessionReview(request)
        let brief = try XCTUnwrap(first.memory)
        XCTAssertTrue(brief.facts.isEmpty)
        XCTAssertTrue(first.message.contains("Cover uses Linen."))
        XCTAssertFalse(first.message.contains(MemoryContext.preamble))
        var other = Note(title: "Other source", body: "Cover uses Linen.")
        other.taskID = f.task.id
        try f.db.save(other)
        let second = try await f.agent.sessionReview(request)
        let shared = try XCTUnwrap(second.memory?.facts.first { $0.statement == "Cover uses Linen" })
        XCTAssertEqual(shared.evidenceCount, 2)
        XCTAssertFalse(second.memory?.context.contains("Slate") ?? true)

        var search = MemoryRequest("Slate", project: f.project.id, task: f.task.id, session: true)
        search.recordReceipt = false
        let source = MemorySourceKey(note)
        let raw = try XCTUnwrap(f.db.memoryRow(source))
        search.attachedVersions = [source: MemoryKey.digest(raw.data)]
        let duplicate = try await f.memory.retrieve(search)
        XCTAssertFalse(duplicate.context.contains("Slate"))
        search.session = false
        let normal = try await f.memory.retrieve(search)
        XCTAssertTrue(normal.context.contains("Slate"))
        search.session = true
        note.body += "\nAnother version"
        try f.db.save(note)
        let changed = try await f.memory.retrieve(search)
        XCTAssertTrue(changed.context.contains("Slate"))
        note.body = String(repeating: "Padding.\n", count: 690) + "Cover prefers Charcoal."
        try f.db.save(note)
        request.prompt = "Should the cover use Charcoal?"
        let clipped = try await f.agent.sessionReview(request)
        XCTAssertTrue(clipped.message.contains("[Excerpt ends here]"))
        XCTAssertTrue(clipped.memory?.context.contains("Charcoal") == true)
    }

    func testAttachedTextKeepsPrerequisitesAndLinksMissingFromTheMessage() async throws {
        let f = try fixture()
        var blocker = WorkItem(title: "Approve foil samples")
        blocker.projectID = f.project.id
        try f.db.save(blocker)
        var task = f.task
        task.waitsFor = [blocker.id]
        try f.db.save(task)
        var linked = Note(title: "Binding measurements", body: "Spine width is fourteen millimetres.")
        linked.taskID = task.id
        try f.db.save(linked)
        var note = Note(title: "Cover study", body: "Cover prefers Slate.")
        note.links = [linked.id]
        note.taskID = task.id
        try f.db.save(note)
        try f.approve()
        var request = f.request
        request.noteIDs = [note.id]
        request.prompt = "Review the cover study, foil and binding."
        let plain = try f.agent.review(request)
        XCTAssertFalse(plain.message.contains(blocker.title))
        XCTAssertFalse(plain.message.contains(linked.title))
        let session = try await f.agent.sessionReview(request)
        let facts = try XCTUnwrap(session.memory).facts
        XCTAssertTrue(facts.contains { $0.predicate.rawValue == "depends_on" && $0.object.name == blocker.title })
        XCTAssertTrue(facts.contains { $0.predicate.rawValue == "links_to" && $0.object.name == linked.title })
        XCTAssertFalse(facts.contains { $0.object.name == "Slate" })
    }

    func testHistorySuppressesOnlyUncutPriorAnswerText() async throws {
        let f = try fixture()
        var prior = try await f.agent.run(f.request)
        let permission = try f.db.memoryPermission(for: .init(prior))
        try f.updatePolicy { $0 = $0.allow(permission) }
        try f.approve()
        var question = f.request
        question.prompt = "What does the team prefer?"
        let without = try await f.agent.sessionReview(question)
        XCTAssertTrue(without.memory?.context.contains("Indigo") == true)
        question.parentRunID = prior.id
        let withHistory = try await f.agent.sessionReview(question)
        XCTAssertTrue(withHistory.message.contains("Team prefers Indigo."))
        XCTAssertFalse(withHistory.memory?.context.contains("Indigo") ?? true)
        prior.output = String(repeating: "Proof.\n", count: 670) + "Team prefers Indigo."
        try f.db.save(prior)
        let changed = try f.db.memoryPermission(for: .init(prior))
        try f.updatePolicy { $0 = $0.allow(changed) }
        try f.approve()
        XCTAssertFalse(try f.agent.review(question).message.contains("Indigo"))
        let clipped = try await f.agent.sessionReview(question)
        XCTAssertTrue(clipped.message.contains("[Excerpt]"))
        XCTAssertTrue(clipped.memory?.context.contains("Indigo") == true)
    }

    func testRemovingOneCheckedClaimChangesExactlyTheReviewedBytesAndReceipt() async throws {
        let f = try fixture()
        for value in ["Frosted blue", "Frosted purple"] {
            try f.memory.add(MemoryEntry(subject: "Cover", predicate: "tried", object: value, category: .negative,
                                         projectID: f.project.id))
        }
        try f.approve()
        let original = try await f.agent.sessionReview(f.request)
        let evidence = try XCTUnwrap(original.memory)
        let purple = try XCTUnwrap(evidence.facts.first { $0.object.name == "Frosted purple" })
        let subset = try original.excludingMemory([purple.id])
        XCTAssertNotEqual(subset.memoryDigest, original.memoryDigest)
        XCTAssertTrue(subset.message.contains("Frosted blue"))
        XCTAssertFalse(subset.message.contains("Frosted purple"))
        XCTAssertThrowsError(try original.excludingMemory(["unknown"]))
        let none = try original.excludingMemory(Set(evidence.facts.map(\.id)))
        XCTAssertEqual(none.message, try f.agent.message(for: f.request))
        XCTAssertEqual(none.memory?.receipt.estimatedTokens, 0)
        let result = try await f.agent.execute(f.agent.prepare(f.request, reviewed: subset).id)
        let sent = await f.transport.messages
        XCTAssertEqual(sent, [subset.message])
        let inspected = try f.agent.sentBriefing(for: result.id)
        XCTAssertEqual(inspected.context, subset.memory?.context)
        XCTAssertFalse(inspected.receipt.selections.contains { $0.id == purple.id })
    }

    func testBroadSessionsRecoverVerifiedConstraintsAndCompletedWorkOnlyFromThisProject() async throws {
        let f = try fixture()
        let other = Project(name: "Separate")
        try f.db.save(other)
        let now = Date()
        func insert(_ subject: String, _ predicate: String, _ object: String, kind: MemoryClass,
                    project: UUID? = nil, negated: Bool = false, age: Double = 0) throws {
            try f.memory.add(MemoryEntry(subject: subject, predicate: predicate, object: object, category: kind,
                                         projectID: project ?? f.project.id, negated: negated, method: .model,
                                         now: now.addingTimeInterval(-age)))
        }
        try insert("Studio", "requires", "Ventilation", kind: .semantic, age: 80)
        try insert("Studio", "depends on", "Shipping approval", kind: .semantic, age: 20)
        try insert("Catalog", "delivered", "Bilingual captions", kind: .episodic, age: 30)
        try insert("Printer", "completed", "Outside project", kind: .episodic, project: other.id)
        try insert("Editor", "requires", "Separate constraint", kind: .semantic, project: other.id)
        try insert("Studio", "completed", "Untested", kind: .episodic, negated: true)
        for item in try f.memory.timeline(filter: .pending) { try f.memory.review(item, as: .confirm) }
        try insert("Manager", "requires", "Unconfirmed", kind: .semantic)
        try f.approve()
        var request = f.request
        request.prompt = "Prepare tomorrow’s handover"
        let broad = try await f.agent.sessionReview(request)
        let facts = try XCTUnwrap(broad.memory).facts
        XCTAssertEqual(Set(facts.map(\.object.name)), ["Shipping approval", "Bilingual captions"])
        XCTAssertTrue(facts.allSatisfy { $0.trust == .confirmed && $0.project == f.project.id })
        XCTAssertTrue(broad.memory?.receipt.selections.allSatisfy { $0.reasons.contains("Project history") } == true)

        request.prompt = "Shipping approval"
        let direct = try await f.agent.sessionReview(request)
        XCTAssertEqual(direct.memory?.facts.first?.object.name, "Shipping approval")
        XCTAssertFalse(direct.memory?.facts.contains { $0.object.name == "Bilingual captions" } ?? true)
        var query = MemoryRequest("Prepare tomorrow’s handover", project: f.project.id)
        query.recordReceipt = false
        let normal = try await f.memory.retrieve(query)
        XCTAssertTrue(normal.facts.isEmpty)
        try f.updatePolicy { $0.budget = .compact }
        try f.approve()
        request.prompt = "Prepare tomorrow’s handover"
        let compact = try await f.agent.sessionReview(request)
        XCTAssertTrue(compact.memory?.facts.isEmpty == true)
    }

    func testAClaimChangedAfterQueueAndDisabledModulesBlockDispatch() async throws {
        struct Switches: Record {
            static let kind = "preferences"
            var id = UUID()
            var disabled: [String]
        }
        let f = try fixture()
        let entry = try MemoryEntry(subject: "Editor", predicate: "prefers", object: "Matte stock",
                                    category: .preference, projectID: f.project.id)
        try f.memory.add(entry)
        try f.approve()
        let first = try await f.agent.sessionReview(f.request)
        XCTAssertTrue(first.message.contains("Matte stock"))
        let run = try f.agent.prepare(f.request, reviewed: first)
        try f.memory.remove(entry)
        let blocked = try await f.agent.execute(run.id)
        XCTAssertEqual(blocked.status, .failed)
        XCTAssertNil(blocked.memoryReceiptID)
        XCTAssertNil(blocked.pendingMemory)
        var prefs = Switches(disabled: ["agents"])
        for module in ["agents", "memory", "tasks", "projects"] {
            prefs.disabled = [module]
            try f.db.save(prefs)
            await expectBlocked(f.request, by: f.agent)
            XCTAssertNil(try f.agent.handoffReview(run.id))
        }
        let sent = await f.transport.messages
        XCTAssertTrue(sent.isEmpty)
    }

    func testWholeValueLookupSkipsPriorsButEntityAndProjectNamesKeepContext() async throws {
        let f = try fixture()
        try f.memory.add(MemoryEntry(subject: "Editorial board", predicate: "decided", object: "Warm uncoated stock",
                                     category: .decision, projectID: f.project.id))
        try f.memory.add(MemoryEntry(subject: "Studio", predicate: "prefers", object: "Soft light",
                                     category: .preference, projectID: f.project.id))
        try f.memory.add(MemoryEntry(subject: "Workshop", predicate: "reports to", object: "Editorial board",
                                     category: .semantic, projectID: f.project.id))
        try f.memory.add(MemoryEntry(subject: "Unverified", predicate: "claims", object: "Broad overview",
                                     category: .semantic, projectID: f.project.id, method: .model))
        var project = f.project
        project.name = "Winter books"
        try f.db.save(project)
        try f.approve()
        for query in ["Warm uncoated stock", "Editorial board decided Warm uncoated stock"] {
            var request = f.request
            request.prompt = query
            let reply = try await f.agent.sessionReview(request)
            XCTAssertEqual(reply.memory?.facts.first?.object.name, "Warm uncoated stock")
            XCTAssertFalse(reply.message.contains("Soft light"))
        }
        for query in ["Editorial board", "Winter books", "Prepare a handoff for Winter books",
                      "What did the Editorial board decide?", "Broad overview"] {
            var request = f.request
            request.prompt = query
            let reply = try await f.agent.sessionReview(request)
            XCTAssertTrue(reply.message.contains("Soft light"), query)
            XCTAssertTrue(reply.message.contains("Warm uncoated stock"), query)
        }
    }

    func testReceiptCannotPresentNewTrustAsTheOriginallySentClaim() async throws {
        let f = try fixture()
        try f.memory.add(MemoryEntry(subject: "작업실", predicate: "prefers", object: "미색 용지", category: .preference,
                                     projectID: f.project.id))
        try f.approve()
        let review = try await f.agent.sessionReview(f.request)
        let original = try XCTUnwrap(review.memory?.facts.first)
        XCTAssertEqual(original.trust, .statement)
        let result = try await f.agent.execute(f.agent.prepare(f.request, reviewed: review).id)
        let reopened = try Database(url: f.db.url)
        let inspector = AgentService(database: reopened)
        let before = try inspector.sentBriefing(for: result.id)
        XCTAssertEqual(before.context, review.memory?.context)
        var selection = try XCTUnwrap(before.receipt.selections.first)
        XCTAssertEqual(selection.lineDigest, MemoryKey.fingerprint(try MemoryContext.line(original, selection)))
        // A receipt written by a previous build remains decodable.
        selection.lineDigest = nil
        let restored = try Database.decoder().decode(MemorySelection.self, from: Database.encoder().encode(selection))
        XCTAssertEqual(try MemoryContext.checkedLine(original, restored), try MemoryContext.line(original, selection))
        try f.memory.review(original, as: .confirm)
        let confirmed = try f.memory.fact(original.id)
        XCTAssertEqual(confirmed.revision, original.revision)
        XCTAssertEqual(confirmed.trust, .confirmed)
        let changed = try inspector.sentBriefing(for: result.id)
        XCTAssertTrue(changed.changed)
        XCTAssertTrue(changed.facts.isEmpty)
        XCTAssertEqual(changed.context, "")
        let fresh = try await f.agent.sessionReview(f.request)
        XCTAssertEqual(fresh.memory?.facts.first?.trust, .confirmed)
    }

    func testInspectionOmitsRejectedAndSupersededClaimsEvenForLegacySelections() async throws {
        let f = try fixture()
        for value in ["Cotton", "Linen", "Recycled"] {
            try f.memory.add(MemoryEntry(subject: "Press", predicate: "prefers", object: value,
                                         category: .preference, projectID: f.project.id))
        }
        let reply = try await f.memory.retrieve(.init("Press", project: f.project.id, session: true))
        let rejected = try XCTUnwrap(reply.facts.first { $0.object.name == "Cotton" })
        let former = try XCTUnwrap(reply.facts.first { $0.object.name == "Linen" })
        let current = try XCTUnwrap(reply.facts.first { $0.object.name == "Recycled" })
        try f.memory.review(rejected, as: .reject)
        try f.memory.review(former, as: .replace, replacement: current)
        let later = try f.memory.explain(reply.receipt.id)
        XCTAssertTrue(later.changed)
        // The surviving preference is no longer in conflict. The old
        // context must not claim it still has a competing value.
        XCTAssertFalse(later.facts.contains { $0.id == current.id })
        let changes = try f.memory.checkReceipt(reply.receipt.id)
        XCTAssertTrue(changes.items.contains { $0.fact?.id == current.id && $0.status == .clearedConflict })
        for removed in [former, rejected] {
            XCTAssertFalse(later.context.contains(removed.object.name))
            var old = try XCTUnwrap(reply.receipt.selections.first { $0.id == removed.id })
            old.lineDigest = nil
            XCTAssertNil(try MemoryContext.checkedLine(f.memory.fact(removed.id), old))
        }
    }
}
