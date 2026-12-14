import XCTest
@testable import DaymarkCore

final class BeforeMemoryTests: XCTestCase {
    private final class Context {
        let database: Database
        let service: BeforeService
        let memory: MemoryService
        let project: Project
        let task: WorkItem

        init(_ url: URL) throws {
            database = try Database(url: url)
            service = BeforeService(database: database)
            memory = MemoryService(database: database)
            project = Project(name: "Gallery")
            try database.save(project)
            var work = WorkItem(title: "Check jacket")
            work.tags = ["print"]
            work.projectID = project.id
            try database.save(work)
            task = try XCTUnwrap(database.get(WorkItem.self, id: work.id))
            var policy = MemoryPolicy()
            policy.enabled = true
            policy.embedding = .init(provider: .off)
            policy.providers = [.projects, .tasks, .statements, .library, .sessions]
            try memory.configure(policy)
        }

        func entry(_ category: MemoryClass = .negative, source: MemoryOrigin = .worker) throws -> MemoryFact {
            let item = try MemoryEntry(subject: "Jacket", predicate: "failed because", object: "UNREVIEWED_FOLD",
                                       category: category, details: "PRIVATE_DETAILS", projectID: project.id, method: source)
            try database.save(item)
            return try XCTUnwrap(memory.timeline(project: project.id).first { $0.object.name == item.object })
        }

        func confirm(_ fact: MemoryFact) throws -> BeforePassage {
            try memory.review(fact, as: .confirm)
            return try XCTUnwrap(service.choices(for: task).passages.first { $0.reference.factID == fact.id })
        }

        func preview(_ passage: BeforePassage) throws -> BeforeService.Preview {
            try service.preview(task: task, condition: .tag("print"), moment: .focus, instruction: .memory(passage.reference))
        }

        @discardableResult
        func save(_ passage: BeforePassage) throws -> BeforeMatch {
            try service.save(preview(passage))
            return try XCTUnwrap(service.board().pending.first?.pending.first)
        }
    }

    private func workspace() throws -> Context {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return try Context(dir.appendingPathComponent("Memory.sqlite"))
    }

    func testExplicitConfirmationOnlyAndNoCopiedText() throws {
        let c = try workspace()
        let proposed = try c.entry()
        XCTAssertEqual(proposed.trust, .proposal)
        XCTAssertTrue(try c.service.choices(for: c.task).passages.isEmpty)
        let passage = try c.confirm(proposed)
        let row = try c.save(passage)
        XCTAssertEqual(row.passage?.quote, "PRIVATE_DETAILS")
        XCTAssertTrue(row.text.contains("UNREVIEWED_FOLD"))
        let encoded = String(decoding: try Database.encoder().encode(row.rule), as: UTF8.self)
        for secret in ["UNREVIEWED_FOLD", "PRIVATE_DETAILS", "Jacket", "Gallery"] {
            XCTAssertFalse(encoded.contains(secret))
        }
        XCTAssertThrowsError(try c.service.share(true, rule: row.rule))
        XCTAssertThrowsError(try c.service.sharedCounts())
        try c.memory.clearIndex()
        XCTAssertEqual(try c.service.board(for: c.task.id).pending.first?.pending.first?.passage, passage)
        let other = MemoryService(database: try Database(url: c.database.url))
        try other.review(other.fact(proposed.id), as: .reject)
        XCTAssertTrue(try c.service.board().pending.isEmpty)
        XCTAssertThrowsError(try c.service.choose(.checked, for: row))
        try other.review(other.fact(proposed.id), as: .confirm)
        XCTAssertTrue(try c.service.board().pending.isEmpty)
        XCTAssertNotEqual(try c.service.choices(for: c.task).passages.first?.reference, passage.reference)
    }

    func testValidityBoundaryAndForgetRemoveTheLastPassage() throws {
        let c = try workspace()
        let end = MemoryKey.second(Date().addingTimeInterval(7200))
        let source = try MemoryEntry(subject: "Folder", predicate: "failed because",
                                     object: "CREASE_SHIFTED", category: .negative,
                                     projectID: c.project.id, ends: end, method: .worker)
        try c.database.save(source)
        let fact = try XCTUnwrap(c.memory.timeline(category: .negative).first)
        let passage = try c.confirm(fact)
        XCTAssertEqual(passage.validUntil, end)
        XCTAssertEqual(try c.service.choices(for: c.task).validUntil, end)
        let review = try c.preview(passage)
        XCTAssertEqual(review.validUntil, end)
        try c.service.save(review)
        let board = try c.service.board(for: c.task.id, moment: .focus)
        XCTAssertEqual(board.validUntil, end)
        let row = try XCTUnwrap(board.pending.first?.pending.first)
        let peer = MemoryService(database: try Database(url: c.database.url))
        try peer.review(peer.fact(fact.id), as: .forget)
        let after = try c.service.board()
        XCTAssertTrue(after.jobs.isEmpty)
        XCTAssertNil(after.topics.first?.passage)
        XCTAssertNil(after.topics.first?.text)
        XCTAssertThrowsError(try c.service.choose(.checked, for: row))
    }

    func testConflictingOrSupersededFactsAreWithheld() throws {
        let c = try workspace()
        func method(_ name: String) throws -> MemoryFact {
            let item = try MemoryEntry(subject: "Jacket", predicate: "requires version", object: name,
                                       category: .procedural, details: "Method for folding", projectID: c.project.id)
            try c.database.save(item)
            return try XCTUnwrap(c.memory.timeline().first { $0.object.name == name })
        }
        let one = try method("Print 1")
        XCTAssertEqual(one.trust, .statement)
        XCTAssertTrue(try c.service.choices(for: c.task).passages.isEmpty)
        let passage = try c.confirm(one)
        let live = try c.save(passage)
        let two = try method("Print 2")
        XCTAssertFalse(try c.memory.contradictions().isEmpty)
        XCTAssertTrue(try c.service.board().pending.isEmpty)
        XCTAssertTrue(try c.service.choices(for: c.task).passages.isEmpty)
        XCTAssertThrowsError(try c.service.choose(.checked, for: live))
        try c.memory.review(c.memory.fact(one.id), as: .replace, replacement: two)
        XCTAssertTrue(try c.service.board().pending.isEmpty)
        let replacement = try c.confirm(two)
        XCTAssertEqual(replacement.category, .procedural)
        XCTAssertTrue(try c.service.board().pending.isEmpty)
        XCTAssertThrowsError(try c.preview(passage))
    }

    func testExactObservationAndSourceChange() throws {
        let c = try workspace()
        var note = Note(title: "Meeting", body: "Jacket failed because PRIVATE_FOLD.")
        note.taskID = c.task.id
        try c.database.save(note)
        let fact = try XCTUnwrap(c.memory.timeline(category: .negative).first)
        let passage = try c.confirm(fact)
        XCTAssertTrue(passage.quote.contains("PRIVATE_FOLD"))
        let row = try c.save(passage)
        XCTAssertEqual(row.passage?.reference, passage.reference)
        let peer = try Database(url: c.database.url)
        note.body += "\nLater instructions."
        try peer.save(note)
        XCTAssertTrue(try c.service.board().pending.isEmpty)
        XCTAssertNil(try c.service.board().topics.first?.text)
        XCTAssertThrowsError(try c.service.choose(.dismissed, for: row))
        XCTAssertThrowsError(try c.preview(passage))
        try peer.delete(Note.self, id: note.id)
        XCTAssertTrue(try c.service.choices(for: c.task).passages.isEmpty)
    }

    /// A deterministic substitution study. This checks routing and withdrawal,
    /// without drawing conclusions about how a person would respond.
    func testSixJobsWithReplacedAdviceAndSimilarlyNamedProjects() throws {
        let c = try workspace()
        let second = Project(name: c.project.name)
        try c.database.save(second)
        func job(_ title: String, _ tag: String, _ project: UUID) throws -> WorkItem {
            var work = WorkItem(title: title)
            work.tags = [tag]
            work.projectID = project
            try c.database.storeTask(work)
            return try XCTUnwrap(c.database.get(WorkItem.self, id: work.id))
        }
        let alternate = try job("Print a label", "print", second.id)
        let similar = try job("Find a printer", "printer", c.project.id)
        let paused = try job("Approve paper", "print", c.project.id)
        let reapproved = try job("Final proof", "#ＰＲＩＮＴ", c.project.id)
        let other = try job("Frame the print", "frame", c.project.id)
        var note = Note(title: "Fold", body: "Cover failed because SPINE_MOVED.")
        note.taskID = c.task.id
        try c.database.save(note)
        let before = try c.confirm(XCTUnwrap(c.memory.timeline(category: .negative).first))
        let old = try c.save(before).rule
        let first = try XCTUnwrap(c.service.board().topic(old.id))
        XCTAssertEqual([c.task, alternate, similar].map(first.test), [.pending, .otherProject, .otherTag])
        let peer = try Database(url: c.database.url)
        note.body = "Cover failed because DATE_MOVED."
        try peer.save(note)
        let withdrawn = try XCTUnwrap(c.service.board().topic(old.id))
        XCTAssertEqual(withdrawn.test(paused), .unavailable)
        XCTAssertNil(withdrawn.text)
        XCTAssertTrue(try c.service.board(for: paused.id, moment: .focus).pending.isEmpty)
        let after = try c.confirm(XCTUnwrap(c.memory.timeline(category: .negative).first))
        XCTAssertTrue(try c.service.board().jobs.isEmpty)
        let replace = try c.service.preview(task: paused, condition: .tag("print"), moment: .focus,
                                            instruction: .memory(after.reference), replacing: old)
        try c.service.save(replace)
        let current = try XCTUnwrap(c.service.board().topic(old.id))
        XCTAssertEqual([reapproved, other].map(current.test), [.pending, .otherTag])
        XCTAssertTrue(current.matches.allSatisfy { $0.text.contains("DATE_MOVED") && !$0.text.contains("SPINE_MOVED") })
        XCTAssertTrue(try c.service.board(for: reapproved.id, moment: .agent).pending.isEmpty)
    }

    func testCrossConnectionExclusionAfterReviewBeforeSave() throws {
        let c = try workspace()
        let entry = try c.entry()
        let passage = try c.confirm(entry)
        let candidate = try c.preview(passage)
        let peer = try Database(url: c.database.url)
        let key = try XCTUnwrap(entry.evidence.first?.source)
        try MemoryService(database: peer).configure(MemoryPolicy.current(peer).excluding(key))
        XCTAssertThrowsError(try c.service.save(candidate))
        XCTAssertTrue(try c.service.board().topics.isEmpty)
        XCTAssertTrue(try c.service.choices(for: c.task).passages.isEmpty)
    }

    func testProjectBoundariesAndPrivateTargets() throws {
        let c = try workspace()
        let item = try c.entry()
        let passage = try c.confirm(item)
        var work = c.task
        work.id = UUID()
        work.tags = ["print", "private"]
        try c.database.storeTask(work)
        XCTAssertThrowsError(try c.service.choices(for: work))
        work.id = UUID()
        work.tags = ["print"]
        work.tags = ["print", "#비공개"]
        try c.database.storeTask(work)
        XCTAssertThrowsError(try c.service.choices(for: work))
        let privateTag = work
        work.id = UUID()
        work.tags = ["print"]
        work.notes = "api_key=EXAMPLE_VALUE"
        try c.database.storeTask(work)
        XCTAssertThrowsError(try c.service.choices(for: work))
        work.id = UUID()
        work.notes = ""
        work.projectID = nil
        try c.database.storeTask(work)
        XCTAssertTrue(try c.service.choices(for: work).passages.isEmpty)
        XCTAssertThrowsError(try c.service.preview(task: work, condition: .tag("print"), moment: .focus,
                                                  instruction: .memory(passage.reference)))
        let duplicate = Project(name: c.project.name)
        try c.database.save(duplicate)
        work.id = UUID()
        work.projectID = duplicate.id
        try c.database.storeTask(work)
        XCTAssertThrowsError(try c.service.preview(task: work, condition: .tag("print"), moment: .focus,
                                                  instruction: .memory(passage.reference)))
        let match = try c.save(passage)
        XCTAssertEqual(try c.service.board().jobs.map(\.id), [c.task.id])
        XCTAssertEqual(try c.service.board().topics.first?.test(privateTag), .outsideMemory)
        let previous = try c.service.choose(.checked, for: match)
        let peer = try Database(url: c.database.url)
        try MemoryService(database: peer).configure(MemoryPolicy.current(peer).excluding(MemorySourceKey(c.task)))
        XCTAssertTrue(try c.service.board().pending.isEmpty)
        XCTAssertTrue(try c.service.board().jobs.isEmpty)
        XCTAssertThrowsError(try c.service.choices(for: c.task))
        XCTAssertThrowsError(try c.service.undo(previous))
        XCTAssertTrue(try c.service.board().jobs.isEmpty)
    }

    func testSharedReferenceInAnInconsistentRuleCannotCrossProjectScope() throws {
        let c = try workspace()
        let passage = try c.confirm(c.entry())
        let first = try c.save(passage)
        let duplicate = Project(name: c.project.name)
        try c.database.save(duplicate)
        var task = WorkItem(title: "An unrelated cover")
        task.projectID = duplicate.id
        task.tags = c.task.tags
        try c.database.storeTask(task)
        XCTAssertThrowsError(try c.service.preview(task: task, condition: .tag("print"), moment: .focus,
                                                  instruction: .memory(passage.reference)))
        // Simulate a restored, inconsistent record. Seeing the original rule
        // in the same batch must never authorize this second project.
        let malformed = BeforeRule(id: UUID(), revision: UUID(), created: first.rule.created, moment: .focus,
                                   projectID: duplicate.id, condition: first.rule.condition,
                                   instruction: first.rule.instruction, retired: false, shareCounts: false, marks: [])
        try c.database.save(malformed)
        let board = try c.service.board()
        XCTAssertEqual(board.jobs.map(\.id), [c.task.id])
        XCTAssertEqual(board.topic(first.rule.id)?.passage, passage)
        XCTAssertNil(board.topic(malformed.id)?.text)
        XCTAssertNil(board.topic(malformed.id)?.passage)
        XCTAssertTrue(try c.service.board(for: task.id, moment: .focus).jobs.isEmpty)
    }

    func testSingleTaskSourceIsHiddenWhenTaskLosesAccess() throws {
        let c = try workspace()
        let verified = try c.confirm(c.entry())
        let review = try c.service.preview(task: c.task, condition: .task(c.task.id), moment: .focus,
                                           instruction: .memory(verified.reference))
        let receipt = try c.service.save(review)
        let original = try XCTUnwrap(c.service.board().topic(receipt.saved.id))
        XCTAssertEqual(original.passage, verified)
        var item = c.task
        item.tags = ["비공개"]
        try c.database.storeTask(item)
        let hidden = try XCTUnwrap(c.service.board().topic(receipt.saved.id))
        XCTAssertNil(hidden.text)
        XCTAssertNil(hidden.passage)
        XCTAssertTrue(hidden.matches.isEmpty)
        XCTAssertThrowsError(try c.service.choose(.checked, for: XCTUnwrap(original.matches.first)))
        try c.service.remove(receipt.saved)
    }

    func testMixedChecksSurviveDisabledMemoryAndRemoval() throws {
        let c = try workspace()
        let row = try c.save(c.confirm(c.entry()))
        let local = try c.service.preview(task: c.task, condition: .task(c.task.id), moment: .focus,
                                          instruction: .personal("Measure the spine."))
        try c.service.save(local)
        let peer = try Database(url: c.database.url)
        let id = UUID()
        try peer.save(BeforeSwitches(id: id, disabled: ["memory"]))
        let withDisabled = try c.service.board()
        XCTAssertEqual(withDisabled.pending.first?.pending.map(\.text), ["Measure the spine."])
        XCTAssertNil(withDisabled.topic(row.rule.id)?.text)
        XCTAssertThrowsError(try c.service.choose(.checked, for: row))
        XCTAssertThrowsError(try c.service.choices(for: c.task))
        try peer.save(BeforeSwitches(id: id, disabled: []))
        XCTAssertEqual(try c.service.board().pending.first?.pending.count, 2)
        try c.memory.review(c.memory.fact(try XCTUnwrap(row.passage?.reference.factID)), as: .forget)
        let removed = try c.service.board()
        XCTAssertEqual(removed.pending.first?.pending.map(\.text), ["Measure the spine."])
        try c.service.remove(row.rule)
        XCTAssertEqual(try c.service.board().topics.count, 1)
    }
}
