import XCTest
@testable import DaymarkCore

final class ShowTests: XCTestCase {
    private func database() throws -> Database {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return try Database(url: dir.appendingPathComponent("show.sqlite"))
    }

    private func screening() throws -> ShowOrder {
        let day = try XCTUnwrap(TaskCapture.date("2030-09-14"))
        return ShowOrder(plan: ShowPlan(title: "Film club", day: day, minute: 1140, finishMinute: 1200, cues: [
            ShowCue("Interview", seconds: 960),
            ShowCue("Questions", seconds: 600, minimum: 300),
            ShowCue("Reset", seconds: 240, minimum: 120),
            ShowCue("Film", seconds: 1800, fixedMinute: 1170)
        ]))
    }

    func testShowDeadlineWhileHeldAndRelaunch() throws {
        let db = try database()
        let service = ShowService(database: db)
        let plan = try screening()
        try service.save(plan, replacing: nil)
        let clock = try plan.plan.schedule().start
        func at(_ minute: Int) -> Date { clock.addingTimeInterval(Double(minute * 60)) }
        let live = try service.start(plan, rehearsal: false, at: clock)
        XCTAssertThrowsError(try service.start(plan, rehearsal: false, at: clock))
        XCTAssertThrowsError(try service.remove(plan))
        XCTAssertThrowsError(try service.advance(live, at: clock))
        let paused = try service.toggleHold(live, at: at(16))
        let reopen = try Database(url: db.url)
        let read = try XCTUnwrap(reopen.get(ShowLive.self, id: ShowLive.key))
        XCTAssertEqual(paused, read)
        XCTAssertEqual(ShowTimeline(live: read, at: at(23)).remaining, 0)
        let choice = try XCTUnwrap(ShowRecovery(live: read, at: at(23)))
        XCTAssertEqual(choice.deadline.difference, 420)
        XCTAssertEqual(choice.changes.map(\.revised), [300, 120])
        XCTAssertEqual(choice.residual, 0)
        XCTAssertEqual(choice.preview(at: at(25)).deadline?.late, 120)
        let later = try XCTUnwrap(ShowRecovery(live: read, at: at(25)))
        XCTAssertEqual(later.saved, 420)
        XCTAssertEqual(later.residual, 120)
        XCTAssertEqual(read.current.cue.title, "Interview")
        XCTAssertEqual(try db.get(ShowOrder.self, id: plan.id), plan)
        XCTAssertThrowsError(try service.advance(live, at: at(25)))
        let applied = try service.apply(choice, at: at(25))
        XCTAssertThrowsError(try service.apply(choice, at: at(25)))
        XCTAssertEqual(applied.run.schedule.rows.map(\.target), [960, 300, 120, 1800])
        let restored = try service.undoCuts(choice, applied: applied, at: at(25))
        XCTAssertEqual(restored.run.schedule, read.run.schedule)
        XCTAssertNotEqual(restored.revision, read.revision)
        XCTAssertThrowsError(try service.apply(later, at: at(25)))
        let latest = try XCTUnwrap(ShowRecovery(live: restored, at: at(25)))
        let revised = try service.apply(latest, at: at(25))
        let questions = try XCTUnwrap(service.advance(revised, at: at(25)))
        XCTAssertEqual(questions.run.schedule.rows[0].held, 540)
        XCTAssertNil(questions.heldAt)
        XCTAssertThrowsError(try service.undoCuts(latest, applied: revised, at: at(25)))
        XCTAssertThrowsError(try ShowService(database: reopen).advance(revised, at: at(26)))
        XCTAssertThrowsError(try service.toggleHold(questions, at: at(24)))
        let reset = try XCTUnwrap(service.advance(questions, at: at(30)))
        let film = try XCTUnwrap(service.advance(reset, at: at(32)))
        XCTAssertNil(try service.advance(film, at: at(62)))
        XCTAssertNil(try reopen.get(ShowLive.self, id: ShowLive.key))
        let order = try XCTUnwrap(reopen.get(ShowOrder.self, id: plan.id))
        let run = try XCTUnwrap(order.history.first)
        XCTAssertTrue(run.completed)
        XCTAssertEqual(run.schedule.rows.compactMap(\.actual), [1500, 300, 120, 1800])
        XCTAssertEqual(order.plan, plan.plan)
        let altered = try order.adopting([plan.plan.cues[0].id, plan.plan.cues[1].id], from: run, includeHolds: false)
        XCTAssertEqual(altered.plan.cues.map(\.seconds), [960, 300, 240, 1800])
        XCTAssertEqual(altered.history, order.history)
        XCTAssertTrue(try db.all(FocusSession.self).isEmpty)
    }

    func testShowAccidentalGoDoesNotRewriteLaterCalls() throws {
        let db = try database()
        let service = ShowService(database: db)
        let plan = try screening()
        try service.save(plan, replacing: nil)
        let start = try plan.plan.schedule().start
        let live = try service.start(plan, rehearsal: false, at: start)
        let hold = try service.toggleHold(live, at: start.addingTimeInterval(22))
        let next = try XCTUnwrap(service.advance(hold, at: start.addingTimeInterval(60)))
        XCTAssertThrowsError(try service.undoAdvance(live, advanced: next, at: start.addingTimeInterval(61)))
        let restored = try service.undoAdvance(hold, advanced: next, at: start.addingTimeInterval(64))
        XCTAssertEqual(restored.heldAt, hold.heldAt)
        XCTAssertEqual(restored.current, live.current)
        XCTAssertNotEqual(restored.revision, hold.revision)
        XCTAssertThrowsError(try service.advance(hold, at: start.addingTimeInterval(70)))
        let real = try XCTUnwrap(service.advance(restored, at: start.addingTimeInterval(75)))
        XCTAssertEqual(real.run.schedule.rows[0].held, 53)
        XCTAssertEqual(real.run.schedule.rows[0].actual, 75)
        try service.toggleHold(real, at: start.addingTimeInterval(85))
        XCTAssertThrowsError(try service.undoAdvance(restored, advanced: real, at: start.addingTimeInterval(86)))
        XCTAssertThrowsError(try service.undoAdvance(hold, advanced: next, at: start.addingTimeInterval(86)))
    }

    func testShowDelayMatchesLiveAndRespectsASecondDeadline() throws {
        let plan = try screening()
        let schedule = try plan.plan.schedule()
        let cue = schedule.rows[0].id
        let trial = try ShowDelay(schedule: schedule, cueID: cue, seconds: 540)
        XCTAssertEqual(trial.allowance, 420)
        XCTAssertEqual(trial.saved, 420)
        XCTAssertEqual(trial.adjusted?.late, 120)
        XCTAssertEqual(trial.deadline?.title, "Film")
        let protected = try ShowDelay(schedule: schedule, cueID: cue, seconds: 540, protecting: [schedule.rows[1].id])
        XCTAssertEqual(protected.allowance, 120)
        XCTAssertEqual(protected.saved, 120)
        let tight = try ShowDelay(schedule: schedule, cueID: schedule.rows[3].id, seconds: 60)
        XCTAssertNil(tight.deadline?.cueID)
        XCTAssertEqual(tight.adjusted?.late, 60)
        XCTAssertThrowsError(try ShowDelay(schedule: schedule, cueID: UUID(), seconds: 0))
        XCTAssertThrowsError(try ShowDelay(schedule: schedule, cueID: cue, seconds: -1))
        let db = try database()
        let service = ShowService(database: db)
        try service.save(plan, replacing: nil)
        let live = try service.start(plan, rehearsal: false, at: schedule.start)
        let preview = try XCTUnwrap(ShowRecovery(live: live, at: schedule.start.addingTimeInterval(1500)))
        XCTAssertEqual(trial.changes, preview.changes)
        XCTAssertEqual(trial.deadline, preview.deadline)
        XCTAssertEqual(try db.get(ShowOrder.self, id: plan.id), plan)
        var open = plan.plan
        open.finishMinute = nil
        let unanchored = try ShowDelay(schedule: open.schedule(), cueID: schedule.rows[3].id, seconds: 60)
        XCTAssertNil(unanchored.deadline)
        XCTAssertEqual(unanchored.end, schedule.start.addingTimeInterval(3660))
        XCTAssertTrue(unanchored.changes.isEmpty)
    }

    func testShowRecoveryInvariantsAcrossEverySecond() throws {
        let db = try database()
        let service = ShowService(database: db)
        var order = try screening()
        order.plan.cues.insert(ShowCue("Extra", seconds: 41, minimum: 11), at: 3)
        try service.save(order, replacing: nil)
        let when = try order.plan.schedule().start
        let live = try service.start(order, rehearsal: false, at: when)
        for delay in 1...520 {
            let now = when.addingTimeInterval(Double(960 + delay))
            for strategy in ShowRecovery.Strategy.allCases {
                let proposal = try XCTUnwrap(ShowRecovery(live: live, at: now, strategy: strategy))
                XCTAssertEqual(proposal.saved, min(450, delay + 41))
                XCTAssertTrue(proposal.changes.allSatisfy { $0.seconds >= 0 && $0.revised >= $0.beat.cue.minimum })
                let updated = proposal.preview(at: now)
                XCTAssertEqual(updated.deadlines.first?.late, proposal.residual)
                XCTAssertEqual(updated.current?.beat, live.current)
                XCTAssertEqual(updated.slots.last?.beat.target, 1800)
            }
        }
    }

    func testShowMinimumsStrategiesAndFixedGaps() throws {
        let db = try database()
        let service = ShowService(database: db)
        var plan = try screening()
        plan.plan.finishMinute = 1202
        try service.save(plan, replacing: nil)
        let time = try plan.plan.schedule().start
        let live = try service.start(plan, rehearsal: false, at: time)
        let now = time.addingTimeInterval(960 + 181)
        let choice = try XCTUnwrap(ShowRecovery(live: live, at: now))
        XCTAssertEqual(choice.changes.map(\.seconds), [129, 52])
        XCTAssertEqual(ShowRecovery(live: live, at: now, strategy: .earlier)?.changes.map(\.seconds), [181, 0])
        XCTAssertEqual(ShowRecovery(live: live, at: now, strategy: .later)?.changes.map(\.seconds), [61, 120])
        let protect = ShowRecovery(live: live, at: now, protecting: [plan.plan.cues[1].id])
        XCTAssertEqual(protect?.residual, 61)
        let projected = choice.preview(at: now)
        XCTAssertEqual(projected.deadlines.last?.difference, -120)
        XCTAssertNil(try service.advance(live, endEarly: true, at: now))
        let saved = try XCTUnwrap(db.get(ShowOrder.self, id: plan.id))
        XCTAssertFalse(try XCTUnwrap(saved.history.first).completed)
        XCTAssertNil(saved.history.first?.schedule.rows.last?.actual)
        var conflict = saved
        conflict.plan.finishMinute = 1190
        try service.save(conflict, replacing: saved)
        let second = try service.start(conflict, rehearsal: true, at: now)
        let risk = try XCTUnwrap(ShowRecovery(live: second, at: now))
        XCTAssertTrue(risk.changes.isEmpty)
        XCTAssertEqual(risk.residual, 600)
        XCTAssertThrowsError(try service.apply(risk, at: now))
        XCTAssertEqual(second.run.schedule.finish, now.addingTimeInterval(3000))
        XCTAssertEqual(second.run.schedule.rows.last?.fixedAt, now.addingTimeInterval(1800))
    }

    func testShowPortablePlansHistoryAndConflicts() throws {
        let db = try database()
        let service = ShowService(database: db)
        let plan = try screening()
        let first = try service.save(plan, replacing: nil)
        let when = try plan.plan.schedule().start
        let rehearsal = try service.start(plan, rehearsal: true, at: when)
        XCTAssertThrowsError(try service.undo(first))
        try service.advance(rehearsal, endEarly: true, at: when.addingTimeInterval(31))
        let updated = try XCTUnwrap(db.get(ShowOrder.self, id: plan.id))
        XCTAssertThrowsError(try service.save(plan, replacing: plan))
        XCTAssertThrowsError(try service.undo(first))
        let removed = try service.remove(updated, runID: rehearsal.run.id)
        XCTAssertEqual(try db.get(ShowOrder.self, id: plan.id), plan)
        try service.undo(removed)
        let live = try service.start(updated, rehearsal: false, at: when)
        let bytes = try ArchiveIO.export(.json, from: db)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains(live.run.id.uuidString))
        let target = try database()
        let review = try ArchiveIO.preview(bytes, format: .json, in: target)
        try review.merge(sections: [.shows])
        XCTAssertEqual(try target.get(ShowOrder.self, id: plan.id), updated)
        XCTAssertNil(try target.get(ShowLive.self, id: ShowLive.key))
        XCTAssertEqual(try ArchiveIO.preview(bytes, format: .json, in: target).additions, 0)
        let backup = db.url.deletingLastPathComponent().appendingPathComponent("complete.sqlite")
        try db.backup(to: backup)
        let fresh = try database()
        let recovery = try ArchiveIO.preview(file: backup, format: .sqlite, in: fresh)
        try recovery.merge()
        XCTAssertEqual(try fresh.get(ShowOrder.self, id: plan.id), updated)
        XCTAssertNil(try fresh.get(ShowLive.self, id: ShowLive.key))
        var malformed = updated
        malformed.history[0].schedule.rows[0].held = 500
        XCTAssertThrowsError(try malformed.validate())
    }

    func testShowPasteDraftAndOvernightSchedule() throws {
        let cues = try ShowOutline.parse("10/5 토론 | Mina | Warm up\n@00:00+1 2:15 Reset\n• 4\tQuestions\tHost\tFloor")
        XCTAssertEqual(cues.map(\.seconds), [600, 135, 240])
        XCTAssertEqual(cues[1].fixedMinute, 1440)
        XCTAssertEqual(cues[2].direction, "Floor")
        XCTAssertEqual(try ShowOutline.parse("## Ignore\n- 2026 plans\n- Next", agenda: true).map(\.title), ["2026 plans", "Next"])
        XCTAssertEqual(try ShowOutline.parse("#Design", agenda: true).first?.title, "#Design")
        for line in ["0 Skip", "2/4 Impossible", "@24:30 Hello", "3:69 Hello", "10/5", "99999999999999999999999 Hello"] {
            XCTAssertThrowsError(try ShowOutline.parse(line))
        }
        let day = try XCTUnwrap(TaskCapture.date("2032-07-19"))
        let plan = ShowPlan(title: "Midnight", day: day, minute: 1430, cues: cues)
        let schedule = try plan.schedule()
        XCTAssertEqual(schedule.rows[1].fixedAt, schedule.start.addingTimeInterval(600))
        let draft = ShowOrder(plan: plan, needsReview: true)
        let db = try database()
        let service = ShowService(database: db)
        try service.save(draft, replacing: nil)
        XCTAssertThrowsError(try service.start(draft, rehearsal: true))
        var approved = draft
        approved.needsReview = false
        try service.save(approved, replacing: draft)
        XCTAssertThrowsError(try service.save(approved, replacing: draft))
        var changed = approved
        changed.plan.cues[2].fixedMinute = 1439
        XCTAssertThrowsError(try service.save(changed, replacing: approved))
        XCTAssertEqual(try db.get(ShowOrder.self, id: approved.id), approved)
    }
}
