import XCTest
@testable import DaymarkCore

final class BlindTrialTests: XCTestCase {
    private struct Preferences: Record {
        static let kind = "preferences"
        var id = UUID()
        var disabled: Set<String> = []
    }

    private func fixture() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("blind.sqlite"))
    }

    private func sample(count: Int = 6) -> TrialPlan {
        let old = TrialCandidate("Workshop v1", instructions: "Private baseline instructions")
        let new = TrialCandidate("작업실 v2", instructions: "Private challenger instructions")
        let rows = (0..<count).map { i -> TrialCase in
            let input = "점검 \(i) \"case\" 👩‍💻"
            let a = TrialAnswer.supplied("Original \(i)", input: input, candidate: old,
                                         usage: AgentUsage(inputTokens: 90, outputTokens: 10))
            let b = TrialAnswer.supplied("Revised \(i)", input: input, candidate: new)
            return TrialCase(input: input, baseline: a, challenger: b)
        }
        return TrialPlan(title: "Migration review", baseline: old, challenger: new,
                         checks: [.init("Migration tested?", required: true), .init("Examples?")], cases: rows)
    }

    private func source(_ text: String) -> AgentRun {
        var run = AgentRun(title: "Private run title", agent: "Private worker", provider: .openAI)
        run.prompt = "Private run prompt"
        run.output = text
        run.status = .completed
        run.usage = .init(inputTokens: 42, outputTokens: 0, estimatedCostUSD: 0)
        return run
    }

    private let pass = TrialScore([true, true])
    private let partial = TrialScore([true, false])

    func testSixCasesBothOrdersResumeConcealmentAndReviewedSummary() throws {
        let db = try fixture(), service = TrialService(db)
        var plan = sample()
        plan.cases[5].challenger = nil
        plan.cases[3].expectation = "Check the archive."
        let draft = try service.save(plan)
        var frozen = try service.start(draft)
        XCTAssertNil(frozen.firstArm(afterReveal: 0))
        XCTAssertNil(try service.report(frozen).retest(.all))
        XCTAssertThrowsError(try service.start(draft))
        XCTAssertThrowsError(try service.save(plan, replacing: frozen))
        XCTAssertThrowsError(try service.reveal(service.report(frozen)))
        XCTAssertThrowsError(try service.sharedSummary(id: frozen.id))
        let old = frozen
        let counts = frozen.first.prefix(5).filter { $0 == .challenger }.count
        XCTAssertTrue(counts == 2 || counts == 3)
        for i in 0..<5 {
            let id = plan.cases[i].id
            let pair = try service.pair(frozen, caseID: id)
            XCTAssertEqual(pair.input, plan.cases[i].input)
            XCTAssertEqual(pair.expectation, plan.cases[i].expectation)
            XCTAssertFalse(String(describing: pair).contains("Workshop"))
            XCTAssertFalse(String(describing: pair).contains("Private"))
            let aNew = pair.a == "Revised \(i)"
            XCTAssertEqual(aNew, frozen.first[i] == .challenger)
            let next = aNew == (i < 2) ? TrialGrade.scored(a: pass, b: partial) : .scored(a: partial, b: pass)
            let grade = i == 4 ? .abstain : (i == 3 ? .scored(a: pass, b: pass) : next)
            frozen = try service.grade(grade, caseID: id, in: frozen)
            let reloaded = try XCTUnwrap(try Database(url: db.url).get(BlindTrial.self, id: frozen.id))
            XCTAssertEqual(reloaded, frozen)
            let repeated = try service.pair(reloaded, caseID: id)
            XCTAssertEqual(pair.a, repeated.a)
            XCTAssertEqual(pair.b, repeated.b)
            XCTAssertEqual(repeated.grade, grade)
            let hidden = try service.report(reloaded)
            XCTAssertNil(hidden.summary)
            XCTAssertNil(hidden.winInterval)
            XCTAssertTrue(hidden.cases(.outcome(.win)).isEmpty)
            XCTAssertTrue(hidden.cases(.tokens(.baseline)).isEmpty)
            XCTAssertTrue(hidden.cases(.regressed(1)).isEmpty)
            XCTAssertNil(hidden.rows[i].baselineScore)
            XCTAssertThrowsError(try TrialExchange.encode(.template, report: hidden))
        }
        XCTAssertThrowsError(try service.grade(.abstain, caseID: plan.cases[0].id, in: old))
        XCTAssertThrowsError(try service.pair(frozen, caseID: plan.cases[5].id))
        let revealed = try service.reveal(service.report(frozen))
        let report = try service.report(revealed)
        XCTAssertThrowsError(try service.grade(nil, caseID: plan.cases[0].id, in: revealed))
        XCTAssertEqual(report.rows.map(\.outcome), [.win, .win, .loss, .tie, .abstained, .missing])
        XCTAssertEqual(report.cases(.scored).count, 4)
        XCTAssertEqual(report.cases(.decisive).count, 3)
        XCTAssertEqual(report.cases(.regressed(1)).map(\.index), [2])
        let repeatLoss = try XCTUnwrap(report.retest(.regressed(1)))
        XCTAssertEqual(repeatLoss.cases.map(\.input), [plan.cases[2].input])
        XCTAssertNotEqual(repeatLoss.cases.first?.id, plan.cases[2].id)
        XCTAssertNil(repeatLoss.cases.first?.baseline)
        XCTAssertNil(repeatLoss.cases.first?.challenger)
        XCTAssertNil(report.retest(.outcome(.failed)))
        XCTAssertEqual(report.retest(.all)?.cases[3].expectation, plan.cases[3].expectation)
        XCTAssertEqual(report.cases(.improved(1)).map(\.index), [0, 1])
        XCTAssertEqual(report.cases(.tokens(.baseline)).count, 6)
        XCTAssertEqual(report.cases(.tokens(.challenger)).count, 0)
        XCTAssertEqual(report.cases(.incomplete).map(\.index), [5])
        let interval = try XCTUnwrap(report.winInterval)
        XCTAssertEqual(interval.lowerBound, 0.20766, accuracy: 0.0001)
        XCTAssertEqual(interval.upperBound, 0.93851, accuracy: 0.0001)
        let summary = try XCTUnwrap(report.summary)
        XCTAssertEqual(summary, .init(cases: 6, challengerWins: 2, baselineWins: 1, ties: 1, bothDisqualified: 0,
                                      abstained: 1, identityShown: 0, missing: 1, failed: 0, unavailable: 0))
        XCTAssertThrowsError(try service.sharedSummary(id: revealed.id))
        let shared = try service.share(summary, in: revealed)
        XCTAssertEqual(try service.sharedSummary(id: shared.id), summary)
        XCTAssertThrowsError(try service.sharedSummary(id: UUID()))
        let revoked = try service.share(nil, in: shared)
        XCTAssertThrowsError(try service.sharedSummary(id: revoked.id))
        XCTAssertThrowsError(try service.share(summary, in: shared))
    }

    func testMandatoryFailureAndCriticalErrorCanOverruleBetterScores() throws {
        let db = try fixture(), service = TrialService(db)
        var plan = sample()
        plan.checks.append(.init("Evidence?"))
        plan.cases[5].baseline = .failed(input: plan.cases[5].input, candidate: plan.baseline)
        var trial = try service.start(service.save(plan))
        let critical = TrialScore([true, true, true], criticalError: true)
        let missed = TrialScore([false, true, true])
        let valid = TrialScore([true, false, false])
        XCTAssertEqual(TrialGrade.scored(a: missed, b: valid).verdict(plan.checks), .b)
        XCTAssertEqual(TrialGrade.scored(a: valid, b: critical).verdict(plan.checks), .a)
        XCTAssertEqual(TrialGrade.scored(a: missed, b: critical).verdict(plan.checks), .neither)
        let id = plan.cases[0].id
        XCTAssertThrowsError(try service.grade(.scored(a: valid, b: pass), caseID: id, in: trial))
        trial = try service.grade(.abstain, caseID: id, in: trial)
        trial = try service.grade(nil, caseID: id, in: trial)
        XCTAssertNil(trial.grade(for: id))
        XCTAssertEqual(try service.pair(trial, caseID: id).previous, .abstain)
        trial = try service.grade(.identified, caseID: id, in: trial)
        for item in plan.cases[1...4] {
            trial = try service.grade(.scored(a: missed, b: critical), caseID: item.id, in: trial)
        }
        XCTAssertEqual(trial.events.filter { $0.caseID == id }.count, 3)
        let result = try service.report(service.reveal(service.report(trial)))
        XCTAssertEqual(result.cases(.outcome(.identified)).map(\.index), [0])
        XCTAssertEqual(result.cases(.outcome(.failed)).map(\.index), [5])
        XCTAssertEqual(result.cases(.disqualified(.challenger)).count, 4)
        XCTAssertEqual(result.cases(.disqualified(.baseline)).count, 4)
        XCTAssertEqual(result.summary?.bothDisqualified, 4)
        XCTAssertNil(result.winInterval)
    }

    func testInputCandidateAndSourceChangesInvalidateMatching() throws {
        let db = try fixture(), service = TrialService(db)
        var plan = sample(count: 2)
        plan.cases[1].input += " "
        let changed = try service.save(plan)
        XCTAssertEqual(try service.report(changed).cases(.outcome(.changed)).map(\.index), [1])
        XCTAssertThrowsError(try service.start(changed))
        plan.cases[1].input.removeLast()
        plan.baseline.instructions += " "
        let next = try service.save(plan, replacing: changed)
        XCTAssertEqual(try service.report(next).cases(.outcome(.changed)).count, 2)
        XCTAssertThrowsError(try service.save(plan, replacing: changed))
        plan.baseline.instructions.removeLast()
        var runA = source("Private original")
        let runB = source("Private revised")
        try db.save(runA)
        try db.save(runB)
        let input = plan.cases[0].input
        let old = try service.preview(runA.id, input: input, candidate: plan.baseline)
        runA.output = "Private replacement"
        try db.save(runA)
        XCTAssertThrowsError(try service.approve(old))
        for side in TrialArm.allCases {
            let id = side == .baseline ? runA.id : runB.id
            plan.cases[0][side] = try service.approve(service.preview(id, input: input, candidate: plan[side]))
        }
        var repeated = plan
        repeated.cases[1].baseline = plan.cases[0].baseline
        XCTAssertThrowsError(try service.save(repeated))
        let draft = try service.save(plan, replacing: next)
        let json = String(decoding: try Database.encoder().encode(draft), as: UTF8.self)
        for secret in ["Private run", "Private worker", runA.output, runB.output] { XCTAssertFalse(json.contains(secret)) }
        let exchange = String(decoding: try TrialExchange.encode(.pairs, report: service.report(draft)), as: UTF8.self)
        for secret in [runA.output, runA.id.uuidString, runB.output] { XCTAssertFalse(exchange.contains(secret)) }
        let first = try service.start(draft)
        let pair = try service.pair(first, caseID: plan.cases[0].id)
        XCTAssertEqual(Set([pair.a, pair.b]), Set([runA.output, runB.output]))
        try db.save(MemoryPolicy().excluding(.init(runA)))
        XCTAssertThrowsError(try service.pair(first, caseID: pair.id))
        XCTAssertThrowsError(try service.preview(runA.id, input: input, candidate: plan.baseline))
        try db.save(MemoryPolicy())
        var prefs = Preferences(disabled: ["agents"])
        try db.save(prefs)
        XCTAssertThrowsError(try service.grade(.abstain, caseID: pair.id, in: first))
        XCTAssertEqual(try service.report(first).cases(.outcome(.changed)).count, 1)
        prefs.disabled = []
        try db.save(prefs)
        let second = try service.grade(.scored(a: pass, b: pass), caseID: pair.id, in: first)
        let third = try service.grade(.abstain, caseID: plan.cases[1].id, in: second)
        let reviewed = try service.report(third)
        try db.save(runA)
        XCTAssertThrowsError(try service.reveal(reviewed))
        XCTAssertThrowsError(try service.pair(third, caseID: pair.id))
        let result = try service.report(service.reveal(service.report(third)))
        XCTAssertEqual(result.rows.map(\.outcome), [.changed, .abstained])
        XCTAssertNil(result.rows[0].baselineUsage)
        XCTAssertThrowsError(try service.share(result.summary, in: result.trial))
    }

    func testRunDeletionAndDisabledModuleRevokeApproval() throws {
        let db = try fixture(), service = TrialService(db)
        var plan = sample(count: 1)
        var run = source("Hidden private words")
        run.status = .failed
        try db.save(run)
        XCTAssertThrowsError(try service.preview(run.id, input: plan.cases[0].input, candidate: plan.baseline))
        run.status = .completed
        try db.save(run)
        let preview = try service.preview(run.id, input: plan.cases[0].input, candidate: plan.baseline)
        plan.cases[0].baseline = try service.approve(preview)
        let trial = try service.start(service.save(plan))
        let graded = try service.grade(.scored(a: pass, b: pass), caseID: plan.cases[0].id, in: trial)
        let revealed = try service.reveal(service.report(graded))
        let report = try service.report(revealed)
        let copy = try XCTUnwrap(report.retest(.all, includingSupplied: true))
        XCTAssertNil(copy.cases[0].baseline)
        XCTAssertEqual(copy.cases[0].challenger, plan.cases[0].challenger)
        XCTAssertTrue(copy.references.isEmpty)
        XCTAssertEqual(report.rows[0].baselineUsage?.totalTokens, 42)
        XCTAssertEqual(report.rows[0].baselineUsage?.estimatedCostUSD, 0)
        let shared = try service.share(report.summary, in: revealed)
        var prefs = Preferences(disabled: ["trials"])
        try db.save(prefs)
        XCTAssertThrowsError(try service.sharedSummary(id: shared.id))
        XCTAssertThrowsError(try service.remove(shared))
        XCTAssertThrowsError(try service.save(sample()))
        prefs.disabled = ["agents"]
        try db.save(prefs)
        XCTAssertThrowsError(try service.sharedSummary(id: shared.id))
        XCTAssertNil(try service.source(try XCTUnwrap(plan.cases[0].baseline?.reference)))
        prefs.disabled = []
        try db.save(prefs)
        XCTAssertEqual(try service.sharedSummary(id: shared.id).ties, 1)
        try db.delete(AgentRun.self, id: run.id)
        XCTAssertThrowsError(try service.sharedSummary(id: shared.id))
        XCTAssertEqual(try service.report(shared).rows.map(\.outcome), [.changed])
    }

    func testBackupRemovalPrivateArchiveAndUndo() throws {
        let db = try fixture(), service = TrialService(db)
        let plan = sample(count: 1)
        let frozen = try service.start(service.save(plan))
        let graded = try service.grade(.abstain, caseID: plan.cases[0].id, in: frozen)
        let final = try service.reveal(service.report(graded))
        let trial = try service.share(service.report(final).summary, in: final)
        for format in [ArchiveFormat.json, .csv] {
            let data = String(decoding: try ArchiveIO.export(format, from: db), as: UTF8.self)
            XCTAssertFalse(data.contains(plan.title))
            XCTAssertFalse(data.contains(plan.challenger.instructions))
            XCTAssertFalse(data.contains(trial.id.uuidString))
        }
        let url = db.url.deletingLastPathComponent().appendingPathComponent("private.sqlite")
        let saved = try BackupFiles.save(from: db, to: url)
        XCTAssertTrue(saved.receiptSaved)
        XCTAssertEqual(try BackupStatus(workspace: db.url).count(.trials), 1)
        XCTAssertNil(BackupCategory.trials.portable)
        let receipt = try service.remove(trial)
        XCTAssertTrue(try db.all(BlindTrial.self).isEmpty)
        XCTAssertThrowsError(try service.sharedSummary(id: trial.id))
        let recovered = try Database(url: url)
        XCTAssertEqual(try recovered.get(BlindTrial.self, id: trial.id), trial)
        let restored = try service.undo(receipt)
        XCTAssertEqual(restored.plan, plan)
        XCTAssertEqual(restored.events, trial.events)
        XCTAssertNil(restored.approved)
        XCTAssertThrowsError(try service.undo(receipt))
    }

    func testUnavailableAtRevealCannotReenterAfterPermissionsReturn() throws {
        let db = try fixture(), service = TrialService(db)
        var plan = sample(count: 2)
        let run = source("Source text")
        try db.save(run)
        let preview = try service.preview(run.id, input: plan.cases[0].input, candidate: plan.baseline)
        plan.cases[0].baseline = try service.approve(preview)
        let first = try service.start(service.save(plan))
        let second = try service.grade(.scored(a: pass, b: pass), caseID: plan.cases[0].id, in: first)
        let third = try service.grade(.abstain, caseID: plan.cases[1].id, in: second)
        var prefs = Preferences(disabled: ["agents"])
        try db.save(prefs)
        let revealed = try service.reveal(service.report(third))
        prefs.disabled = []
        try db.save(prefs)
        let report = try service.report(revealed)
        XCTAssertEqual(report.rows.map(\.outcome), [.changed, .abstained])
        XCTAssertEqual(report.summary?.ties, 0)
        XCTAssertNil(report.rows[0].baselineUsage)
        XCTAssertThrowsError(try service.share(report.summary, in: revealed))
    }

    func testPrivateSourcesAndPlaybookCopies() throws {
        let db = try fixture(), service = TrialService(db)
        let playbook = try PlaybookStore(database: db).save(.init(title: "Trial recipe", role: .planner, body: "Plan a test."))
        var plan = sample(count: 1)
        plan.challenger = .init(copying: playbook)
        plan.cases[0].challenger = nil
        let draft = try service.save(plan)
        try PlaybookStore(database: db).delete(playbook)
        XCTAssertEqual(try service.report(draft).trial.plan.challenger.instructions, "Planner\nPlan a test.")
        for flag in 0..<5 {
            var privateRun = source("Recently used text")
            switch flag {
            case 0: privateRun.maskedDraft = true
            case 1: privateRun.diaryAssist = true
            case 2: privateRun.memoryAnswer = true
            case 3: privateRun.memoryExtraction = true
            default: privateRun.memoryReceiptID = UUID()
            }
            try db.save(privateRun)
            XCTAssertFalse(TrialService.eligible(privateRun))
            XCTAssertThrowsError(try service.preview(privateRun.id, input: plan.cases[0].input, candidate: plan.baseline))
        }
    }
}
