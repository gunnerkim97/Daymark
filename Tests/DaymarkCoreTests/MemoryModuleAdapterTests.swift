import XCTest
@testable import DaymarkCore

final class MemoryModuleAdapterTests: XCTestCase {
    struct Settings: Record {
        static let kind = "preferences"
        let id: UUID
        let disabled: [String]
    }

    private func service(_ providers: Set<MemoryProvider>) throws -> MemoryService {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Workspace.sqlite"))
        var policy = MemoryPolicy()
        policy.providers = providers
        policy.enabled = true
        policy.embedding = .init(provider: .off)
        let reader = MemoryService(database: db)
        try reader.configure(policy)
        return reader
    }

    func testPlanOnlyAndQuotedTargetsWithStableRevisions() throws {
        let reader = try service([.goals])
        let target = OutcomeGoal.Target(name: "Pages", from: 200, to: 150, unit: "pages")
        var goal = OutcomeGoal(title: "Shorter proof", why: "Fit the short edition on the selected stock.",
                               start: Date(), end: Date(), targets: [target])
        goal = try goal.checkingIn(.init(day: Date(), note: "Keep this draft offline", outlook: .blocked,
                                         readings: [.init(target.id, 189)]))
        try reader.database.save(goal)
        let key = MemorySourceKey(goal)
        let result = try reader.sourceDetail(key)
        let targetFact = try XCTUnwrap(result.facts.first { $0.predicate.rawValue == "has_target" })
        XCTAssertEqual(targetFact.subject.name, "Pages")
        XCTAssertEqual(targetFact.object.name, "150 pages")
        XCTAssertEqual(targetFact.evidence.first?.location, "targets[0].target")
        XCTAssertEqual(targetFact.evidence.first?.quote, "150")
        XCTAssertEqual(targetFact.category, .prospective)
        XCTAssertTrue(result.facts.contains { $0.subject.kind == .goal && $0.object.id == targetFact.subject.id })
        XCTAssertTrue(result.facts.contains { $0.object.name == "200 pages" })
        let json = String(decoding: try reader.export(), as: UTF8.self)
        XCTAssertTrue(json.contains("selected stock"))
        XCTAssertFalse(json.contains("Keep this draft offline"))
        XCTAssertFalse(json.contains("189 pages"))
        XCTAssertFalse(json.contains("blocked"))
        goal.targets[0].target = 165
        try reader.database.save(goal)
        XCTAssertThrowsError(try reader.evidence(targetFact.id, revision: targetFact.revision))
        XCTAssertTrue(try reader.sourceDetail(key).facts.contains { $0.object.name == "165 pages" })
    }

    func testEveryProjectLinkRequiresAnAuthorizedParent() throws {
        let reader = try service([.goals])
        var project = Project(name: "First edition")
        try reader.database.save(project)
        let target = OutcomeGoal.Target(name: "Proofs", source: .tasks, to: 3, projectID: project.id)
        let goal = OutcomeGoal(title: "Review the proofs", start: Date(), end: Date(), targets: [target])
        try reader.database.save(goal)
        let key = MemorySourceKey(goal)
        XCTAssertThrowsError(try reader.sourceDetail(key))
        var policy = try MemoryPolicy.current(reader.database)
        policy.providers.insert(.projects)
        try reader.configure(policy)
        var item = try reader.sourceDetail(key, project: project.id)
        XCTAssertTrue(item.facts.contains { $0.object.name == "First edition" && $0.predicate.rawValue == "belongs_to" })
        XCTAssertThrowsError(try reader.sourceDetail(key, project: UUID()))
        project.name = "Third edition"
        try reader.database.save(project)
        item = try reader.sourceDetail(key, project: project.id)
        XCTAssertTrue(item.facts.contains { $0.object.name == project.name })
        try reader.configure(MemoryPolicy.current(reader.database).excluding(.init(project)))
        XCTAssertThrowsError(try reader.sourceDetail(key))
        XCTAssertTrue(try reader.nameChoices("Review the proofs").isEmpty)
        XCTAssertTrue(try reader.timeline().isEmpty)
    }

    func testMixedPrivateAndHabitPlansCannotContribute() throws {
        let reader = try service([.goals, .projects])
        let a = Project(name: "A")
        let b = Project(name: "B")
        try reader.database.save(a)
        try reader.database.save(b)
        let first = OutcomeGoal.Target(name: "First", source: .tasks, to: 3, projectID: a.id)
        let second = OutcomeGoal.Target(name: "Second", source: .focus, to: 45, projectID: b.id)
        let personal = OutcomeGoal.Target(name: "Sketch", to: 20)
        let hidden = OutcomeGoal.Target(name: "Private task", source: .tasks, to: 1, tag: "비공개")
        let days = OutcomeGoal.Target(name: "Habit", source: .habit, to: 1, habitID: UUID())
        for targets in [[first, second], [first, personal], [hidden], [days]] {
            let goal = OutcomeGoal(title: "Hidden", start: Date(), end: Date(), targets: targets)
            try goal.validate()
            try reader.database.save(goal)
            XCTAssertThrowsError(try reader.sourceDetail(.init(goal)))
        }
        XCTAssertTrue(try reader.nameChoices("Hidden").isEmpty)
    }

    func testModuleAndProviderSwitchesPreserveOriginals() throws {
        let reader = try service([.library])
        let goal = OutcomeGoal(title: "New edition", start: Date(), end: Date(),
                               targets: [.init(name: "Typeset", to: 12)])
        let key = MemorySourceKey(goal)
        try reader.database.save(goal)
        XCTAssertThrowsError(try reader.sourceDetail(key))
        var policy = try MemoryPolicy.current(reader.database)
        policy.providers.insert(.goals)
        try reader.configure(policy)
        XCTAssertEqual(try reader.sourceDetail(key).summary.title, goal.title)
        let id = UUID()
        try reader.database.save(Settings(id: id, disabled: ["goals"]))
        XCTAssertThrowsError(try reader.sourceDetail(key))
        XCTAssertEqual(try reader.database.get(OutcomeGoal.self, id: goal.id), goal)
        try reader.database.save(Settings(id: id, disabled: []))
        XCTAssertEqual(try reader.sourceDetail(key).summary.title, goal.title)
        try reader.configure(MemoryPolicy.current(reader.database).excluding(key))
        XCTAssertTrue(try reader.timeline().isEmpty)
    }

    func testReflectionAndPlaybookProjectionsKeepCategoryAndLocation() throws {
        let reader = try service([.reflections, .playbooks])
        let guide = Playbook(title: "Film scan", body: "Leave the strip flat for eight hours.")
        var review = DailyRecord(day: Date())
        review.win = "Made the first print."
        review.next = "Send the samples to the studio."
        try reader.database.save(guide)
        try reader.database.save(review)
        let procedures = try reader.sourceDetail(.init(guide)).facts
        XCTAssertTrue(procedures.contains { $0.category == .procedural && $0.evidence.first?.location == "body line 1" })
        let statements = try reader.sourceDetail(.init(review)).facts
        XCTAssertTrue(statements.contains { $0.category == .episodic && $0.evidence.first?.quote == review.win })
        XCTAssertTrue(statements.contains { $0.category == .prospective && $0.evidence.first?.quote == review.next })
    }
}
