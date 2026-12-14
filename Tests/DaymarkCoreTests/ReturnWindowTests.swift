import XCTest
@testable import DaymarkCore

final class ReturnWindowTests: XCTestCase {
    struct Preferences: Record {
        static let kind = "preferences"
        var id = UUID()
        var disabled: Set<String>
    }

    private var day: Date { TaskCapture.date("2030-06-12")! }
    private var planner: Planner { Planner() }
    private var now: Date { day.addingTimeInterval(8 * 3600) }
    private func time(_ minute: Int) -> Date { planner.date(on: day, minute: minute)! }

    private func fixture() throws -> (Database, ReturnService) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("Pair.sqlite"))
        return (db, ReturnService(db))
    }

    private func request(_ launch: WorkItem? = nil, _ check: WorkItem? = nil, first: Int = 540,
                         wait: Int = 75, grace: Int = 30, next: Bool = false, prior: ReturnWindow? = nil) -> ReturnRequest {
        ReturnRequest(launch: launch.map { .existing($0) } ?? .create(id: UUID(), title: "Start render", minutes: 15),
                      check: check.map { .existing($0) } ?? .create(id: UUID(), title: "Check result", minutes: 15),
                      day: day, earliest: first, processMinutes: wait, graceMinutes: grace, nextDay: next, replacing: prior)
    }

    private func task(_ title: String = "Visit", at minute: Int? = nil, duration: Int = 15) -> WorkItem {
        var item = WorkItem(title: title)
        item.day = minute == nil ? nil : day
        item.minute = minute
        item.duration = duration
        item.createdAt = now
        return item
    }

    private func review(_ request: ReturnRequest, _ service: ReturnService,
                        context: TogetherContext = .init()) throws -> ReturnService.Review {
        let option = try XCTUnwrap(service.options(request, context: context, now: now).recommended)
        return try service.review(request, pair: option, context: context, now: now)
    }

    private func book(_ request: ReturnRequest, _ service: ReturnService) throws -> ReturnWindow {
        try XCTUnwrap(service.reserve(review(request, service), now: now).saved)
    }

    private func revisit(_ window: ReturnWindow, _ db: Database, first: Int = 540) throws -> ReturnRequest {
        let launch = try XCTUnwrap(db.get(WorkItem.self, id: window.launch.id))
        let check = try XCTUnwrap(db.get(WorkItem.self, id: window.check.id))
        return request(launch, check, first: first, wait: window.processMinutes, grace: window.graceMinutes,
                       next: window.nextDay, prior: window)
    }

    func testPlanBLeavesBothVisitsAloneEvenWhenAnEditorClearsTheirTimes() throws {
        let (db, service) = try fixture()
        let linked = try book(request(), service)
        for id in linked.taskIDs {
            var item = try XCTUnwrap(db.get(WorkItem.self, id: id))
            item.minute = nil
            try db.storeTask(item)
            XCTAssertEqual(PlanBInputs(tasks: [item]).candidates(on: day).map(\.id), [id])
        }
        let separate = task("Proofread the title")
        try db.storeTask(separate)
        let candidates = try PlanBInputs(database: db, calendarBlocks: []).candidates(on: day)
        XCTAssertEqual(candidates.map(\.id), [separate.id])
        XCTAssertEqual(try db.get(ReturnWindow.self, id: linked.id), linked)
    }

    func testMeetingSkipsFirstSetupAndWhatFitsUsesTheUnattendedGap() throws {
        let (db, service) = try fixture()
        try db.storeTask(task("Meeting", at: 630, duration: 45))
        let req = request()
        let options = try service.options(req, now: now)
        let missed = try XCTUnwrap(options.rows.first)
        XCTAssertEqual(missed.launch.start, time(540))
        XCTAssertEqual(missed.ready, time(630))
        XCTAssertEqual(missed.latest, time(660))
        XCTAssertTrue(missed.pairs.isEmpty)
        XCTAssertEqual(missed.late?.check.start, time(675))
        let late = try XCTUnwrap(missed.late)
        XCTAssertThrowsError(try service.review(req, pair: late, acceptLate: true, now: now))
        let best = try XCTUnwrap(options.recommended)
        XCTAssertEqual(best.launch.start, time(555))
        XCTAssertEqual(best.ready, time(645))
        XCTAssertEqual(best.latest, time(675))
        XCTAssertEqual(best.check.start, time(675))
        XCTAssertEqual(best.check.end, time(690))
        XCTAssertEqual(best.workingMinutes, 30)
        let window = try book(req, service)
        XCTAssertEqual(window.workingMinutes, 30)
        XCTAssertTrue(window.fits)
        XCTAssertEqual(try db.all(WorkItem.self).count, 3)
        let filler = task("Read paper", duration: 60)
        try db.storeTask(filler)
        let tasks = try db.all(WorkItem.self)
        let gaps = try XCTUnwrap(window.openings(tasks: tasks, now: now))
        XCTAssertEqual(gaps, [.init(day: day, start: 570, end: 630)])
        XCTAssertEqual(window.openings(tasks: tasks, now: time(580))?.first?.minutes, 50)
        XCTAssertEqual(window.openings(tasks: tasks, now: now, context: .init(gap: 10))?.first?.minutes, 40)
        XCTAssertNil(window.openings(tasks: tasks, now: now, context: .init(covered: [])))
        let open = PlannerRequest(day: day, now: now)
        let chosen = TaskFit.Options(request: open, endingAt: gaps.first?.end)
        let fits = try TaskFit.preview(tasks: tasks, projects: [], options: chosen)
        XCTAssertEqual(fits.suggestions.first?.change.id, filler.id)
        XCTAssertEqual(fits.suggestions.first?.change.after.minute, 570)
        XCTAssertEqual(planner.day(day, tasks: try db.all(WorkItem.self)).bookedMinutes, 75)
    }

    func testReadyFifteenMinutesEarlyMissesTheWindowAndRequiresApprovalForLateVisit() throws {
        let (db, service) = try fixture()
        try db.storeTask(task("Meeting", at: 630, duration: 45))
        let window = try book(request(), service)
        XCTAssertThrowsError(try service.ready(window, now: time(569)))
        let mark = try service.ready(window, now: time(630))
        let actual = try XCTUnwrap(mark.saved)
        XCTAssertEqual(actual.actualReady, time(630))
        XCTAssertEqual(actual.latest, time(660))
        XCTAssertFalse(actual.fits)
        XCTAssertThrowsError(try service.ready(window, now: time(631)))
        let req = try revisit(actual, db)
        let options = try service.options(req, now: time(630))
        XCTAssertTrue(options.inProgress)
        XCTAssertNil(options.recommended)
        let late = try XCTUnwrap(options.rows.first?.late)
        XCTAssertEqual(late.check.start, time(675))
        XCTAssertThrowsError(try service.review(req, pair: late, now: time(630)))
        let reviewed = try service.review(req, pair: late, acceptLate: true, now: time(630))
        XCTAssertTrue(reviewed.pair.isLate)
        try service.undo(mark, now: time(631))
        let restored = try XCTUnwrap(db.get(ReturnWindow.self, id: window.id))
        XCTAssertNil(restored.actualReady)
        XCTAssertTrue(restored.fits)
        XCTAssertThrowsError(try service.reserve(reviewed, now: time(632)))
        XCTAssertTrue(try db.all(WorkItem.self).allSatisfy { !$0.isDone })
    }

    func testEarlyObservationOffersEarlierReturnAndHoldsTheFirstTask() throws {
        let (db, service) = try fixture()
        let original = try book(request(), service)
        let mark = time(595).addingTimeInterval(4.45)
        let actual = try XCTUnwrap(service.ready(original, now: mark).saved)
        XCTAssertEqual(actual.actualReady, time(595).addingTimeInterval(4))
        XCTAssertEqual(actual.check.start, time(630))
        let req = try revisit(actual, db)
        let options = try service.options(req, now: mark)
        let best = try XCTUnwrap(options.recommended)
        XCTAssertEqual(best.launch.start, original.launch.start)
        XCTAssertEqual(best.check.start, time(600))
        XCTAssertEqual(options.rows.first?.pairs.map(\.check.start), [time(600), time(615)])
        let move = try service.review(req, pair: best, now: mark)
        let updated = try service.reserve(move, now: mark)
        let saved = try XCTUnwrap(updated.saved)
        XCTAssertEqual(saved.launch, original.launch)
        XCTAssertTrue(saved.fits)
        XCTAssertEqual(saved.actualReady, actual.actualReady)
        XCTAssertThrowsError(try service.release(saved, now: mark))
        try service.undo(updated, now: mark)
        let undone = try XCTUnwrap(db.get(ReturnWindow.self, id: original.id))
        XCTAssertEqual(undone.check.start, original.check.start)
        XCTAssertEqual(try db.get(WorkItem.self, id: original.check.id)?.minute, 630)
        XCTAssertThrowsError(try service.undo(updated, now: mark))
    }

    func testLateReadinessNeverMovesAVisitBeforeTheObservedInstant() throws {
        let (db, service) = try fixture()
        let first = try book(request(), service)
        let late = time(640).addingTimeInterval(1)
        let recorded = try XCTUnwrap(service.ready(first, now: late).saved)
        let byID = Dictionary(uniqueKeysWithValues: try db.all(WorkItem.self).map { ($0.id, $0) })
        XCTAssertEqual(recorded.phase(in: byID, now: late), .early)
        let req = try revisit(recorded, db)
        let best = try XCTUnwrap(service.options(req, now: late).recommended)
        XCTAssertEqual(best.check.start, time(645))
        let review = try service.review(req, pair: best, now: late)
        XCTAssertThrowsError(try service.reserve(review, now: time(646)))
        XCTAssertEqual(try db.get(WorkItem.self, id: first.check.id)?.minute, 630)
    }

    func testZeroToleranceAndNonQuarterBookedTasksKeepTheirExactMinutes() throws {
        let (db, service) = try fixture()
        let launch = task("첫 작업", at: 547, duration: 12)
        let check = task("확인", at: 574, duration: 9)
        try db.storeTask(launch)
        try db.storeTask(check)
        let version = try db.proposalSequence(WorkItem.self, id: launch.id)
        let window = try book(request(launch, check, wait: 15, grace: 0), service)
        XCTAssertEqual(window.launch.origin, .fixed)
        XCTAssertEqual(window.check.origin, .fixed)
        XCTAssertEqual(window.latest, time(574))
        XCTAssertEqual(window.workingMinutes, 21)
        XCTAssertEqual(try db.proposalSequence(WorkItem.self, id: launch.id), version)
        try service.release(window, now: now)
        XCTAssertEqual(try db.get(WorkItem.self, id: check.id), check)
        XCTAssertEqual(try db.get(WorkItem.self, id: launch.id), launch)
        XCTAssertTrue(try service.options(request(launch, check, wait: 14, grace: 0), now: now).count == 0)
    }

    func testReleaseRestoresUndatedAndDatedTasksAndUndoRestoresTheirVersions() throws {
        let (db, service) = try fixture()
        var a = task("Artwork")
        a.tags = ["print"]
        a.reminder = 5
        var b = task("Collect")
        b.day = day
        b.waitsFor = [a.id]
        try db.storeTask(a)
        try db.storeTask(b)
        let original = try book(request(a, b), service)
        let adjustment = try revisit(original, db, first: 600)
        let moved = try service.reserve(review(adjustment, service), now: now)
        XCTAssertEqual(moved.saved?.launch.start, time(600))
        try service.undo(moved, now: now)
        let restored = try XCTUnwrap(db.get(ReturnWindow.self, id: original.id))
        let released = try service.release(restored, now: now)
        XCTAssertEqual(try db.get(WorkItem.self, id: a.id), a)
        XCTAssertEqual(try db.get(WorkItem.self, id: b.id), b)
        XCTAssertTrue(try db.all(ReturnWindow.self).isEmpty)
        try service.undo(released, now: now)
        let linked = try XCTUnwrap(db.get(ReturnWindow.self, id: original.id))
        XCTAssertEqual(try db.get(WorkItem.self, id: b.id)?.minute, 630)
        try service.release(linked, now: now)
        XCTAssertEqual(try db.get(WorkItem.self, id: a.id), a)
        XCTAssertEqual(try db.get(WorkItem.self, id: b.id), b)
    }

    func testUndoCreationChecksLinksAndReleaseKeepsBothNewTasks() throws {
        let (db, service) = try fixture()
        let created = try service.reserve(review(request(), service), now: now)
        try service.undo(created, now: now)
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        XCTAssertTrue(try db.all(ReturnWindow.self).isEmpty)
        let withLink = try service.reserve(review(request(), service), now: now)
        let window = try XCTUnwrap(withLink.saved)
        var note = Note(title: "Saved", body: "A link")
        note.taskID = window.launch.id
        try db.save(note)
        XCTAssertThrowsError(try service.undo(withLink, now: now))
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
        try service.release(window, now: now)
        let kept = try db.all(WorkItem.self)
        XCTAssertEqual(kept.count, 2)
        XCTAssertTrue(kept.allSatisfy { $0.minute == nil && $0.day == nil })
    }

    func testIntervalsMatchAnIndependentMinuteByMinuteSearch() throws {
        let (db, service) = try fixture()
        let obstacles = [task(at: 567, duration: 22), task(at: 648, duration: 18), task(at: 678, duration: 3)]
        for item in obstacles { try db.storeTask(item) }
        for first in [540, 548, 645] {
            for wait in [10, 22, 75, 115] {
                for grace in [0, 18, 90] {
                    for gap in [0, 7] {
                        let context = TogetherContext(start: 540, end: 840, gap: gap)
                        let req = request(first: first, wait: wait, grace: grace)
                        let options = try service.options(req, context: context, now: now)
                        let actual = options.rows.flatMap { row in
                            row.pairs.map { [planner.minute(of: row.launch.start), planner.minute(of: $0.check.start)] }
                        }
                        func clear(_ n: Int) -> Bool {
                            !obstacles.contains { block in
                                let start = block.minute ?? 0
                                return n + 15 + gap > start && n < start + block.duration + gap
                            }
                        }
                        var reference = [[Int]]()
                        for i in first...825 where i % 15 == 0 && clear(i) {
                            let earliest = i + 15 + wait
                            for j in 540...825 where j % 15 == 0 && j >= earliest && j <= earliest + grace {
                                if j >= i + 15 + gap && clear(j) { reference.append([i, j]) }
                            }
                        }
                        XCTAssertEqual(actual, reference)
                    }
                }
            }
        }
    }

    func testCalendarProjectionIsRequiredAndNeverCopiedIntoTasksOrWindow() throws {
        let (db, service) = try fixture()
        let event = CalendarBusySpan(key: "private-id", title: "Secret gallery", start: time(630), end: time(675))
        let blocks = event.blocks(in: .init(start: day, end: planner.addingDays(1, to: day)), showTitles: true)
        let req = request()
        let incomplete = TogetherContext(covered: [], busy: blocks)
        XCTAssertThrowsError(try service.options(req, context: incomplete, now: now))
        let missingAdjacent = TogetherContext(covered: [day], busy: blocks, gap: 5)
        XCTAssertThrowsError(try service.options(req, context: missingAdjacent, now: now))
        let valid = TogetherContext(covered: [day], busy: blocks)
        let preview = try review(req, service, context: valid)
        XCTAssertEqual(preview.pair.launch.start, time(555))
        XCTAssertThrowsError(try service.reserve(preview, context: .init(), now: now))
        let receipt = try service.reserve(preview, context: valid, now: now)
        let encoded = try Database.encoder().encode(db.all(ReturnWindow.self)) + Database.encoder().encode(db.all(WorkItem.self))
        let text = String(decoding: encoded, as: UTF8.self)
        XCTAssertFalse(text.contains("private-id"))
        XCTAssertFalse(text.contains("Secret gallery"))
        XCTAssertFalse(text.contains(blocks.first?.id.uuidString ?? ""))
        XCTAssertThrowsError(try service.undo(receipt, context: .init(), now: now))
        try service.undo(receipt, context: valid, now: now)
    }

    func testBreaksAllowAnUnattendedProcessButNotEitherVisit() throws {
        let (db, service) = try fixture()
        var profile = WorkHours()
        let pause = WorkHoursBreak(start: 555, end: 630)
        profile.exceptions = [.init(date: day, hours: .init(breaks: [pause]))]
        try db.save(profile)
        let req = request()
        let draft = try review(req, service)
        XCTAssertEqual(draft.pair.launch.start, time(540))
        XCTAssertEqual(draft.pair.check.start, time(630))
        profile.exceptions[0].hours.breaks = [.init(start: 550, end: 630)]
        try db.save(profile)
        XCTAssertThrowsError(try service.reserve(draft, now: now))
        XCTAssertEqual(try service.options(req, now: now).recommended?.launch.start, time(630))
        profile.exceptions[0].hours.working = false
        try db.save(profile)
        XCTAssertTrue(try service.options(req, now: now).rows.isEmpty)
    }

    func testMidnightAndNextDayAreSeparateChoicesWithInclusiveDeadlines() throws {
        let (db, service) = try fixture()
        let all = TogetherContext(start: 0, end: 1440)
        let req = request(first: 1425, wait: 30)
        XCTAssertNil(try service.options(req, context: all, now: now).recommended)
        let next = planner.addingDays(1, to: day)
        let two = request(first: 1425, wait: 30, next: true)
        let result = try review(two, service, context: all)
        XCTAssertEqual(result.pair.launch.end, next)
        XCTAssertEqual(result.pair.ready, next.addingTimeInterval(30 * 60))
        XCTAssertEqual(result.pair.check.start, result.pair.ready)
        let placed = try service.reserve(result, context: all, now: now)
        XCTAssertEqual(planner.day(day, tasks: try db.all(WorkItem.self)).bookedMinutes, 15)
        XCTAssertEqual(planner.day(next, tasks: try db.all(WorkItem.self)).bookedMinutes, 15)
        try service.undo(placed, context: all, now: now)
        var check = task()
        check.deadline = day
        try db.storeTask(check)
        let due = request(nil, check, first: 1425, wait: 30, next: true)
        XCTAssertNil(try service.options(due, context: all, now: now).recommended)
        let last = request(nil, check, first: 1335, wait: 75, grace: 0)
        XCTAssertEqual(try service.options(last, context: all, now: now).recommended?.check.end, next)
    }

    func testSpringAndFallUseElapsedTimeAndFirstOccurrenceOnly() throws {
        let (db, _) = try fixture()
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let local = Planner(calendar: cal)
        let service = ReturnService(db, planner: local)
        func pair(_ date: String, earliest: Int, wait: Int, grace: Int) throws -> ReturnOptions {
            let start = try XCTUnwrap(TaskCapture.date(date, calendar: cal))
            let req = ReturnRequest(launch: .create(id: UUID(), title: "Batch", minutes: 15),
                                    check: .create(id: UUID(), title: "Read", minutes: 15),
                                    day: start, earliest: earliest, processMinutes: wait, graceMinutes: grace)
            return try service.options(req, context: .init(start: 0, end: 360), now: start)
        }
        let spring = try pair("2030-03-10", earliest: 60, wait: 60, grace: 0)
        let march = try XCTUnwrap(spring.recommended)
        XCTAssertEqual(local.minute(of: march.launch.start), 60)
        XCTAssertEqual(local.minute(of: march.check.start), 195)
        XCTAssertEqual(march.gapSeconds, 3600)
        XCTAssertFalse(spring.rows.contains { (105..<180).contains(local.minute(of: $0.launch.start)) })
        let autumn = try pair("2030-11-03", earliest: 60, wait: 60, grace: 45)
        let fall = try XCTUnwrap(autumn.recommended)
        XCTAssertEqual(local.minute(of: fall.launch.start), 60)
        XCTAssertEqual(local.minute(of: fall.check.start), 120)
        XCTAssertEqual(fall.gapSeconds, 105 * 60)
        XCTAssertEqual(fall.latest, fall.check.start)
        let tooShort = try pair("2030-11-03", earliest: 60, wait: 60, grace: 44)
        XCTAssertTrue(tooShort.rows.first?.pairs.isEmpty == true)
        XCTAssertFalse(autumn.rows.contains { local.minute(of: $0.launch.start) == 105 })
    }

    func testPrerequisitesDownstreamWorkAndCompletionPolicy() throws {
        let (db, service) = try fixture()
        let prior = task("Approve", at: 540)
        var a = task("Begin")
        a.waitsFor = [prior.id]
        var b = task("Check")
        b.waitsFor = [a.id]
        var after = task("Publish", at: 660)
        after.waitsFor = [b.id]
        for row in [prior, a, b, after] { try db.storeTask(row) }
        let req = request(a, b)
        let options = try service.options(req, now: now)
        XCTAssertEqual(options.count, 1)
        XCTAssertEqual(options.recommended?.launch.start, time(555))
        XCTAssertEqual(options.recommended?.check.end, time(660))
        XCTAssertThrowsError(try service.options(request(b, a), now: now))
        XCTAssertThrowsError(try service.options(req, now: time(560)))
        try db.setCompleted(prior.id, done: true, at: time(555))
        let saved = try book(req, service)
        let revisit = try self.revisit(saved, db)
        XCTAssertThrowsError(try service.options(revisit, now: time(580)))
        try db.setCompleted(a.id, done: true, at: time(570))
        let completed = try self.revisit(saved, db)
        XCTAssertEqual(try service.options(completed, now: time(580)).recommended?.check.start, time(645))
    }

    func testUndoAndReviewRejectEvenASameValueRewriteAndAnInterveningFocusSession() throws {
        let (db, service) = try fixture()
        let other = try Database(url: db.url)
        let first = task("A")
        try db.storeTask(first)
        let request = self.request(first)
        let stale = try review(request, service)
        try other.storeTask(first)
        XCTAssertThrowsError(try service.reserve(stale, now: now))
        XCTAssertEqual(try db.all(WorkItem.self), [first])
        let active = try review(request, service)
        var session = FocusSession(task: first, minutes: 10, now: now)
        session.pause(at: now)
        try other.save(session)
        XCTAssertThrowsError(try service.reserve(active, now: now))
        XCTAssertThrowsError(try service.options(request, now: now))
        try other.delete(FocusSession.self, id: session.id)
        let owned = try service.reserve(review(request, service), now: now)
        let window = try XCTUnwrap(owned.saved)
        let edited = try XCTUnwrap(db.get(WorkItem.self, id: first.id))
        try other.storeTask(edited)
        XCTAssertThrowsError(try service.undo(owned, now: now))
        XCTAssertThrowsError(try service.release(window, now: now))
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
    }

    func testReplanningAdoptsAnIntentionalMoveWithoutReleasingIt() throws {
        let (db, service) = try fixture()
        let original = try book(request(), service)
        let other = try Database(url: db.url)
        var moved = try XCTUnwrap(other.get(WorkItem.self, id: original.check.id))
        moved.minute = 660
        moved.title = "검토"
        try other.storeTask(moved)
        XCTAssertThrowsError(try service.release(original, now: now))
        let newRequest = try revisit(original, db)
        let updated = try book(newRequest, service)
        XCTAssertEqual(updated.check.origin, .fixed)
        XCTAssertEqual(updated.check.start, time(660))
        try service.release(updated, now: now)
        XCTAssertEqual(try db.get(WorkItem.self, id: moved.id), moved)
        XCTAssertNil(try db.get(WorkItem.self, id: original.launch.id)?.minute)
    }

    func testDetachAfterDeletionKeepsTheRemainingTaskAndNeverRecreatesTheOtherOne() throws {
        let (db, service) = try fixture()
        let original = try book(request(), service)
        try db.delete(WorkItem.self, id: original.launch.id)
        let second = try XCTUnwrap(db.get(WorkItem.self, id: original.check.id))
        XCTAssertThrowsError(try service.release(original, now: now))
        let record = try service.detach(original)
        XCTAssertEqual(try db.all(WorkItem.self), [second])
        try service.undo(record, now: now)
        XCTAssertEqual(try db.all(WorkItem.self), [second])
        XCTAssertNotNil(try db.get(ReturnWindow.self, id: original.id))
    }

    func testPermissionCountsAreSeparateAndDisabledDependenciesAreRechecked() throws {
        let (db, service) = try fixture()
        let initial = try book(request(), service)
        XCTAssertEqual(try service.sharedCounts().windows, 0)
        let shared = try XCTUnwrap(service.share(initial, allow: true).saved)
        XCTAssertEqual(try service.sharedCounts().windows, 1)
        XCTAssertThrowsError(try service.share(initial, allow: false))
        var pref = Preferences(disabled: [])
        for key in ["returnWindows", "planner", "tasks"] {
            pref.disabled = [key]
            try db.save(pref)
            XCTAssertThrowsError(try service.sharedCounts())
            XCTAssertThrowsError(try service.options(request(), now: now))
            XCTAssertThrowsError(try service.ready(shared, now: time(610)))
            XCTAssertThrowsError(try service.release(shared, now: now))
            XCTAssertThrowsError(try service.detach(shared))
        }
        pref.disabled = []
        try db.save(pref)
        try service.share(shared, allow: false)
        XCTAssertEqual(try service.sharedCounts().windows, 0)
    }

    func testDuplicateTaskMissingPrerequisiteAndAvailabilityRules() throws {
        let (db, service) = try fixture()
        var item = task()
        try db.storeTask(item)
        XCTAssertThrowsError(try service.options(request(item, item), now: now))
        XCTAssertThrowsError(try service.options(request(wait: 0), now: now))
        XCTAssertThrowsError(try service.options(request(grace: 1441), now: now))
        item.waitsFor = [UUID()]
        try db.save(item)
        XCTAssertThrowsError(try service.options(request(item), now: now))
        item.waitsFor = []
        item.repetition = .weekly
        try db.storeTask(item)
        XCTAssertThrowsError(try service.options(request(item), now: now))
        item.repetition = .never
        var archived = Project(name: "Old")
        archived.archived = true
        item.projectID = archived.id
        try db.save(archived)
        try db.storeTask(item)
        XCTAssertThrowsError(try service.options(request(item), now: now))
        item.projectID = nil
        try db.storeTask(item)
        let window = try book(request(item), service)
        let reserved = try XCTUnwrap(db.get(WorkItem.self, id: window.launch.id))
        XCTAssertThrowsError(try service.options(request(reserved), now: now))
    }

    func testAutomaticReplanAndDaysTogetherKeepBothVisitsFixed() throws {
        let (db, service) = try fixture()
        let window = try book(request(), service)
        let options = Reschedule.Options(day: day, resume: 700)
        let plan = try Reschedule.preview(options, in: db, now: now)
        XCTAssertEqual(plan.rows.count, 2)
        XCTAssertTrue(plan.changes.isEmpty)
        XCTAssertTrue(plan.rows.allSatisfy { $0.state == .protected })
        var override = options
        override.selection = [window.launch.id]
        XCTAssertThrowsError(try Reschedule.preview(override, in: db, now: now))
        let board = TogetherPlan(first: day)
        let schedule = try TogetherSchedule(now: now, tasks: db.all(WorkItem.self), returnWindows: db.all(ReturnWindow.self))
        let conflict = try XCTUnwrap(TogetherBoard(plan: board, schedule: schedule)?.option(day))
        XCTAssertEqual(conflict.work.compactMap(\.lock), [.visit, .visit])
        let task = try XCTUnwrap(db.get(WorkItem.self, id: window.launch.id))
        let change = PlannerChange(task, day: day, minute: 555)
        XCTAssertTrue(planner.moveWarnings(change, tasks: try db.all(WorkItem.self),
                                           workHours: nil, now: now, returnWindows: [window])
            .contains { $0.contains("reserved visits") })
    }

    func testDispatchCannotLendAnExistingBookedBlock() throws {
        let (db, service) = try fixture()
        let trip = DispatchPlan(title: "Collect posters", day: day, origin: "Studio", leave: 540, defaultTravel: 5,
                                stops: [ErrandStop(place: "Print shop")])
        let errands = ErrandService(database: db)
        let plan = try errands.save(trip)
        let route = try XCTUnwrap(plan.solve(now: now).routes.first)
        let active = try errands.reserve(errands.review(plan, route: route, now: now), now: now)
        let first = try XCTUnwrap(active.booking?.blocks.first)
        let reserved = try XCTUnwrap(db.get(WorkItem.self, id: first.id))
        XCTAssertThrowsError(try service.options(request(reserved), now: now))
        let ordinary = try service.options(request(), now: now)
        XCTAssertTrue((ordinary.recommended?.launch.start ?? .distantPast) >= time(first.end))
    }

    func testFullBackupKeepsAssociationAndPortableRecoveryRestoresOnlyOrdinaryTasks() throws {
        let (db, service) = try fixture()
        let window = try book(request(), service)
        for format in [ArchiveFormat.json, .csv] {
            let content = String(decoding: try ArchiveIO.export(format, from: db), as: UTF8.self)
            XCTAssertFalse(content.contains(window.id.uuidString))
            XCTAssertTrue(content.contains("Start render"))
        }
        let dir = db.url.deletingLastPathComponent()
        let file = dir.appendingPathComponent("backup.sqlite")
        let saved = try BackupFiles.save(from: db, to: file)
        XCTAssertTrue(saved.receiptSaved)
        XCTAssertEqual(try BackupStatus(workspace: db.url).count(.returnWindows), 1)
        XCTAssertNil(BackupCategory.returnWindows.portable)
        let target = try Database(url: dir.appendingPathComponent("recover.sqlite"))
        let checked = try BackupFiles.verify(file, workspace: db.url)
        try BackupFiles.preview(file, reviewed: checked, in: target).merge()
        XCTAssertEqual(try target.all(WorkItem.self).count, 2)
        XCTAssertTrue(try target.all(ReturnWindow.self).isEmpty)
        let recovered = try Database(url: file)
        XCTAssertEqual(try recovered.get(ReturnWindow.self, id: window.id), window)
        _ = try ReturnService(recovered).release(window, now: now)
        XCTAssertEqual(try recovered.all(WorkItem.self).count, 2)
    }

    func testReleasePreservesNewlyDependentBookingsAndCanDetachTheLink() throws {
        let (db, service) = try fixture()
        let window = try book(request(), service)
        var dependent = task("Pack for pickup", at: 720)
        dependent.waitsFor = [window.check.id]
        try db.storeTask(dependent)
        let all = try db.all(WorkItem.self)
        XCTAssertThrowsError(try service.release(window, now: now))
        XCTAssertEqual(try db.get(ReturnWindow.self, id: window.id), window)
        XCTAssertEqual(try db.all(WorkItem.self), all)
        try service.detach(window)
        XCTAssertEqual(try db.all(WorkItem.self), all)
    }

    func testUndoReplanCannotRestoreElapsedSetupTime() throws {
        let (db, service) = try fixture()
        let window = try book(request(), service)
        let changed = try service.reserve(review(revisit(window, db, first: 650), service), now: now)
        XCTAssertThrowsError(try service.undo(changed, now: time(600)))
        XCTAssertEqual(try db.get(ReturnWindow.self, id: window.id), changed.saved)
    }


    func testFailureAtFinalWriteRollsBackBothTitlesAndTimes() throws {
        let (db, service) = try fixture()
        let observer = try Database(url: db.url)
        let existing = task("Open export")
        try db.storeTask(existing)
        let pair = try review(request(nil, existing), service)
        try db.memorySchema("""
            CREATE TEMP TRIGGER reject_window BEFORE INSERT ON records
            WHEN NEW.kind='returnWindow'
            BEGIN SELECT RAISE(ABORT,'injected final failure'); END;
            """)
        XCTAssertThrowsError(try service.reserve(pair, now: now))
        XCTAssertEqual(try observer.all(WorkItem.self), [existing])
        XCTAssertTrue(try observer.all(ReturnWindow.self).isEmpty)
        try db.memorySchema("DROP TRIGGER reject_window")
        let saved = try XCTUnwrap(service.reserve(pair, now: now).saved)
        XCTAssertEqual(try observer.all(ReturnWindow.self), [saved])
        XCTAssertEqual(try observer.all(WorkItem.self).count, 2)
        XCTAssertEqual(try observer.get(WorkItem.self, id: existing.id)?.minute, 630)
    }

    func testSeparateLinkStopsStalePlannerApplyAndUndoEvenWhenTaskRowsAreUnchanged() throws {
        let (db, service) = try fixture()
        let launch = task("Launch", at: 540)
        let check = task("Inspect", at: 705)
        try db.storeTask(launch)
        try db.storeTask(check)
        let options = Reschedule.Options(day: day, resume: 600, selection: [launch.id])
        let preview = try Reschedule.preview(options, in: db, now: now)
        XCTAssertEqual(preview.changes.first?.after.minute, 600)
        let window = try book(request(launch, check, wait: 150), service)
        XCTAssertThrowsError(try Reschedule.apply(options, digest: preview.digest, in: db, now: now))
        try service.detach(window)
        let current = try Reschedule.preview(options, in: db, now: now)
        let receipt = try Reschedule.apply(options, digest: current.digest, in: db, now: now)
        let later = try XCTUnwrap(db.get(WorkItem.self, id: launch.id))
        let moved = try book(request(later, check), service)
        XCTAssertEqual(moved.launch.origin, .fixed)
        XCTAssertThrowsError(try receipt.undo(in: db))
        XCTAssertEqual(try db.get(WorkItem.self, id: later.id), later)
        try service.detach(moved)
        try receipt.undo(in: db)
        XCTAssertEqual(try db.get(WorkItem.self, id: later.id), launch)
    }

    func testReadySecondPrecisionDoesNotBookEarlierMinute() throws {
        let (db, service) = try fixture()
        let window = try book(request(), service)
        let instant = time(600).addingTimeInterval(1.9)
        let marked = try XCTUnwrap(service.ready(window, now: instant).saved)
        let readBack = try XCTUnwrap(db.get(ReturnWindow.self, id: window.id))
        XCTAssertEqual(readBack, marked)
        XCTAssertEqual(marked.ready, time(600).addingTimeInterval(1))
        let options = try service.options(revisit(marked, db), now: instant)
        XCTAssertEqual(options.recommended?.check.start, time(615))
        XCTAssertTrue(options.rows.flatMap(\.pairs).allSatisfy { $0.check.start >= instant })
    }


    func testOrdinaryPlannerChecksLinksAtCommitAndUndo() throws {
        let (db, service) = try fixture()
        let scheduled = task("Keep appointment", at: 540)
        try db.storeTask(scheduled)
        let original = PlannerChange(scheduled, day: day, minute: 600)
        let window = try book(request(scheduled), service)
        XCTAssertThrowsError(try planner.apply([original], to: db))
        XCTAssertThrowsError(try planner.apply([original], to: db, allowConflicts: true))
        try planner.apply([original], to: db, allowConflicts: true, reviewedVisits: [window])
        let updated = try XCTUnwrap(service.share(window, allow: true).saved)
        XCTAssertThrowsError(try planner.apply([original.reversed], to: db, allowConflicts: true, reviewedVisits: [window]))
        XCTAssertEqual(try db.get(WorkItem.self, id: scheduled.id)?.minute, 600)
        try planner.apply([original.reversed], to: db, allowConflicts: true, reviewedVisits: [updated])
        XCTAssertEqual(try db.get(WorkItem.self, id: scheduled.id), scheduled)
    }

    func testFreeOpeningsRespectOvernightDaysAndBusyTime() throws {
        let (db, service) = try fixture()
        let context = PlannerAvailability(start: 0, end: 1440)
        let next = planner.addingDays(1, to: day)
        let req = request(first: 1380, wait: 90, next: true)
        let pair = try review(req, service, context: context)
        let link = try XCTUnwrap(service.reserve(pair, context: context, now: now).saved)
        let tasks = try db.all(WorkItem.self)
        let open = try XCTUnwrap(link.openings(tasks: tasks, now: now, context: context))
        XCTAssertEqual(open, [.init(day: day, start: 1395, end: 1440), .init(day: next, start: 0, end: 45)])
        let meeting = CalendarBusySpan(key: "client", title: "Private",
                                       start: time(1410), end: next.addingTimeInterval(15 * 60))
        let busy = meeting.blocks(in: .init(start: day, end: planner.addingDays(2, to: day)), showTitles: true)
        let apple = PlannerAvailability(covered: [day, next], busy: busy, start: 0, end: 1440)
        let reduced = try XCTUnwrap(link.openings(tasks: tasks, now: now, context: apple))
        XCTAssertEqual(reduced, [.init(day: day, start: 1395, end: 1410), .init(day: next, start: 15, end: 45)])
        XCTAssertEqual(link.openings(tasks: tasks, now: next, context: apple), [.init(day: next, start: 15, end: 45)])
        let live = tasks.filter { $0.id != link.launch.id }
        XCTAssertNil(link.openings(tasks: live, now: now, context: apple))
    }


    func testMostFlexibleStartKeepsTheSameAppointmentWithFifteenMinutesEitherWay() throws {
        let (db, service) = try fixture()
        try db.storeTask(task("Meeting", at: 630, duration: 45))
        let req = request()
        let options = try service.options(req, now: now)
        let first = try XCTUnwrap(options.recommended)
        let robust = try XCTUnwrap(options.mostFlexible)
        XCTAssertEqual(first.flexibility.early, 0)
        XCTAssertEqual(first.flexibility.late, 1800)
        XCTAssertEqual(robust.launch.start, time(570))
        XCTAssertEqual(robust.check.start, first.check.start)
        XCTAssertEqual(robust.flexibility.either, 900)
        let draft = try service.review(req, pair: robust, now: now)
        let window = try XCTUnwrap(service.reserve(draft, now: now).saved)
        XCTAssertEqual(window.flexibility, robust.flexibility)
        for finish in [time(645), time(675)] {
            let current = try XCTUnwrap(db.get(ReturnWindow.self, id: window.id))
            let marked = try XCTUnwrap(service.ready(current, now: finish).saved)
            XCTAssertTrue(marked.fits)
            XCTAssertNil(marked.flexibility)
            let checked = try service.options(revisit(marked, db), now: finish)
            XCTAssertNil(checked.mostFlexible)
            try service.ready(marked, clear: true, now: finish)
        }
    }

    func testReadinessCannotPrecedeSetupOrExceedAnExactWindow() throws {
        let (_, service) = try fixture()
        let options = try service.options(request(wait: 1, grace: 90), now: now)
        let first = try XCTUnwrap(options.mostFlexible)
        XCTAssertEqual(first.flexibility.early, 60)
        XCTAssertEqual(first.flexibility.late, 840)
        XCTAssertEqual(first, options.recommended)
        let exact = try service.options(request(grace: 0), now: now)
        XCTAssertEqual(exact.mostFlexible?.flexibility.either, 0)
        XCTAssertEqual(exact.mostFlexible, exact.recommended)
    }


    func testApprovalRechecksElapsedPrerequisiteAtMinuteBoundary() throws {
        let (db, service) = try fixture()
        let before = task("Authorize", at: 540)
        var setup = task("Prepare")
        setup.waitsFor = [before.id]
        try db.storeTask(before)
        try db.storeTask(setup)
        let request = request(setup, first: 570)
        let reviewed = try service.review(request, pair: review(request, service).pair, now: time(554).addingTimeInterval(59))
        XCTAssertThrowsError(try service.reserve(reviewed, now: time(555)))
        XCTAssertEqual(try db.get(WorkItem.self, id: setup.id), setup)
        XCTAssertTrue(try db.all(ReturnWindow.self).isEmpty)
    }

    func testReviewIsBoundToWorkspaceAndExactStartAcrossIndependentConnections() throws {
        let (db, service) = try fixture()
        let (other, unrelated) = try fixture()
        let draft = try review(request(), service)
        XCTAssertThrowsError(try unrelated.reserve(draft, now: now))
        XCTAssertTrue(try other.all(WorkItem.self).isEmpty)
        let second = ReturnService(try Database(url: db.url))
        let result = try second.reserve(draft, now: now.addingTimeInterval(30))
        XCTAssertEqual(try db.all(ReturnWindow.self).first?.id, result.saved?.id)
        try service.undo(result, now: now.addingTimeInterval(35))
        let sameMinute = try service.review(request(), pair: draft.pair, now: time(540))
        XCTAssertThrowsError(try service.reserve(sameMinute, now: time(540).addingTimeInterval(1)))
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
    }

}
