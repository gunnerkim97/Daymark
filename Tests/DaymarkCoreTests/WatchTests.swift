import XCTest
@testable import DaymarkCore

final class WatchTests: XCTestCase {
    private struct Modules: Record {
        static let kind = "preferences"
        var id = UUID()
        var disabled: [String]
    }

    private func service() throws -> WatchService {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Watch test \(UUID())").resolvingSymlinksInPath()
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try WatchService(database: Database(url: folder.appendingPathComponent("isolated.sqlite")))
    }

    private func save(_ note: Note, in service: WatchService, after prior: WatchEntry? = nil) throws -> WatchEntry {
        try service.database.save(note)
        let preview = try service.prepare(.library(note.id), for: prior)
        return try service.capture(preview)
    }

    func testWatchDiffRetainsBytesAndHandlesRepeatsReordersAndEmptyText() throws {
        let bytes = "\u{feff}성수동\r\n\n👨‍👩‍👦‍👦\u{2028}end\r다음"
        let lines = try WatchLine.read(bytes)
        XCTAssertEqual(lines.count, 5)
        XCTAssertEqual(lines.map(\.endingLabel), ["CRLF", "LF", "LS", "CR", "No ending"])
        XCTAssertEqual(Data(lines.map { $0.text + $0.ending }.joined().utf8), Data(bytes.utf8))
        XCTAssertEqual(lines.last?.range.upperBound, bytes.utf16.count)
        func diff(_ a: String, _ b: String) throws -> [WatchChange] {
            try WatchDiff.compare(WatchLine.read(a), WatchLine.read(b))
        }
        let edits = try diff("alpha\npair\nbeta\npair\ngamma", "beta\nalpha\npair\ngamma")
        XCTAssertTrue(edits.contains { $0.kind == .removed && $0.repeated })
        XCTAssertTrue(edits.contains { $0.kind == .moved && !$0.repeated })
        let reordered = try diff("a\nb\nc\n", "c\na\nb\n")
        XCTAssertEqual(reordered.map(\.kind), [.moved])
        XCTAssertEqual(reordered.first?.left, 2)
        XCTAssertEqual(reordered.first?.right, 0)
        let normalized = try diff("가", "\u{1100}\u{1161}")
        XCTAssertEqual(normalized.map(\.kind), [.edited])
        let endingOnly = try diff("a\r\nb\nc", "a\nb\r\nc\n")
        XCTAssertEqual(endingOnly.map(\.kind), [.endings])
        XCTAssertEqual(endingOnly.first?.endings?.count, 3)
        let added = try diff("", "Hi\n")
        let removed = try diff("Hi\n", "")
        XCTAssertEqual(added.map(\.kind), [.added])
        XCTAssertEqual(removed.map(\.kind), [.removed])
        let emphasis = WatchEmphasis("안녕 🧑🏽‍🎨 오후 7시", beside: "안녕 🧑🏻‍🎨 오후 7시")
        XCTAssertEqual(emphasis.changed, "🧑🏽‍🎨")
        XCTAssertEqual(WatchEmphasis("Print 120 copies", beside: "Print 180 copies").changed, "120")
        XCTAssertEqual(WatchEmphasis("10", beside: "100").changed, "10")
        XCTAssertEqual(emphasis.prefix + emphasis.changed + emphasis.suffix, "안녕 🧑🏽‍🎨 오후 7시")
    }

    func testWatchDiffPartitionsEveryLineIncludingOverlappingUnicodeRuns() throws {
        var seed: UInt64 = 179
        func random(_ count: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1
            return Int((seed >> 33) % UInt64(count))
        }
        let words = ["", "one", "two", "three", "표지", "🌿", "👨‍👩‍👧", "e\u{301}", "é", " ", "\t"]
        let breaks = ["\n", "\r\n", "\r", "\u{2028}"]
        func content() throws -> [WatchLine] {
            let body = (0..<random(24)).map { _ in words[random(words.count)] + breaks[random(breaks.count)] }.joined()
            return try WatchLine.read(body)
        }
        for _ in 0..<400 {
            let old = try content(), new = try content()
            let changes = try WatchDiff.compare(old, new)
            var left = Set<Int>(), right = Set<Int>()
            for change in changes {
                if let endings = change.endings {
                    for pair in endings {
                        XCTAssertTrue(left.insert(pair.left).inserted && right.insert(pair.right).inserted)
                        XCTAssertEqual(Data(old[pair.left].text.utf8), Data(new[pair.right].text.utf8))
                        XCTAssertNotEqual(old[pair.left].ending, new[pair.right].ending)
                    }
                } else {
                    if let i = change.left { XCTAssertTrue(left.insert(i).inserted) }
                    if let j = change.right { XCTAssertTrue(right.insert(j).inserted) }
                    if change.kind == .moved {
                        let i = try XCTUnwrap(change.left), j = try XCTUnwrap(change.right)
                        XCTAssertEqual(Data(old[i].text.utf8), Data(new[j].text.utf8))
                        XCTAssertFalse(change.repeated)
                    }
                }
            }
            let kept = old.filter { !left.contains($0.number - 1) }.map { Data(($0.text + $0.ending).utf8) }
            let same = new.filter { !right.contains($0.number - 1) }.map { Data(($0.text + $0.ending).utf8) }
            XCTAssertEqual(kept, same)
        }
    }

    func testWatchDiffBoundedAndDeterministic() throws {
        let first = (1...2_000).map { "Line \($0)" }.joined(separator: "\n")
        let second = (1...2_000).map { $0 % 10 == 0 ? "새 제목 \($0)" : "Line \($0)" }.joined(separator: "\n")
        let a = try WatchLine.read(first)
        let b = try WatchLine.read(second)
        let one = try WatchDiff.compare(a, b)
        let two = try WatchDiff.compare(a, b)
        XCTAssertEqual(one, two)
        XCTAssertEqual(one.count, 200)
        XCTAssertThrowsError(try WatchLine.read(first + "\nextra"))
        XCTAssertThrowsError(try WatchLine.read(String(repeating: "x", count: WatchLine.widthLimit + 1)))
    }

    func testWatchFilePreviewRevalidationSizePrivacyAndBasenameOnly() throws {
        let work = try service()
        let folder = work.database.url.deletingLastPathComponent()
        let file = folder.appendingPathComponent("작업 요청.md")
        let alias = folder.appendingPathComponent("link.txt")
        try Data("First line\r\n".utf8).write(to: file)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
        XCTAssertThrowsError(try work.prepare(.file(alias)))
        let preview = try work.prepare(.file(file))
        let empty = try work.database.all(WatchEntry.self)
        XCTAssertTrue(empty.isEmpty)
        try Data("Changed".utf8).write(to: file)
        XCTAssertThrowsError(try work.capture(preview))
        let entry = try work.capture(work.prepare(.file(file)))
        let encoded = try String(decoding: Database.encoder().encode(entry), as: UTF8.self)
        XCTAssertFalse(encoded.contains(folder.path))
        XCTAssertFalse(encoded.contains("Changed"))
        XCTAssertEqual(entry.fileName, "작업 요청.md")
        let duplicate = try work.prepare(.file(file), for: entry)
        XCTAssertTrue(duplicate.identical)
        XCTAssertThrowsError(try work.capture(duplicate))
        for data in [Data([0xFF]), Data([0x00]), Data("password: embedded".utf8),
                     Data(repeating: 65, count: WatchCapture.byteLimit + 1)] {
            try data.write(to: file)
            XCTAssertThrowsError(try work.prepare(.file(file), for: entry))
        }
        try Data().write(to: file)
        let update = try work.capture(work.prepare(.file(file), for: entry))
        let view = try work.open(update)
        XCTAssertEqual(view.changes.map(\.kind), [.removed])
        XCTAssertEqual(view.before?.body, "Changed")
        XCTAssertEqual(view.after.body, "")
    }

    func testWatchUTF8BOMPreservedOnDiskAndRemovalIsReviewable() throws {
        let work = try service()
        let url = work.database.url.deletingLastPathComponent().appendingPathComponent("bom.md")
        let text = Data("출판 일정\r\n마감\n".utf8)
        let original = Data([0xEF, 0xBB, 0xBF]) + text
        try original.write(to: url)
        let first = try work.capture(work.prepare(.file(url)))
        let copy = try work.open(first)
        XCTAssertEqual(Data(copy.after.body.utf8), original)
        XCTAssertEqual(copy.after.bodyHash, WatchCapture.hash(original))
        try text.write(to: url)
        let next = try work.capture(work.prepare(.file(url), for: first))
        let compared = try work.open(next)
        XCTAssertEqual(compared.changes.map(\.kind), [.edited])
        XCTAssertEqual(compared.changes.first?.left, 0)
        XCTAssertEqual(Data(compared.after.body.utf8), text)
    }

    func testWatchPreviewWarnsBeforeAnUnrelatedFileIsSaved() throws {
        let work = try service()
        let file = work.database.url.deletingLastPathComponent().appendingPathComponent("brief.txt")
        try Data("Alpha\nBeta\nGamma\n".utf8).write(to: file)
        let first = try work.capture(work.prepare(.file(file)))
        try Data("One\nTwo\nThree\n".utf8).write(to: file)
        let other = try work.prepare(.file(file), for: first)
        XCTAssertTrue(other.noCommonLines)
        XCTAssertEqual(other.beforeLines.first?.text, "Alpha")
        XCTAssertEqual(other.afterLines.first?.text, "One")
        let status = try WatchStatus(database: work.database)
        XCTAssertEqual(status.savedVersions, 1)
        try Data("One\nBeta\nThree\n".utf8).write(to: file)
        let related = try work.prepare(.file(file), for: first)
        XCTAssertFalse(related.noCommonLines)
    }

    func testWatchStalePreviewAndReviewCannotCreateOrDuplicateWork() throws {
        let work = try service()
        var note = Note(title: "Taxonomy", body: "Use five tags.")
        let prior = try save(note, in: work)
        let other = try Database(url: work.database.url)
        note.body = "Use three tags."
        try other.save(note)
        let preview = try work.prepare(.library(note.id), for: prior)
        note.body = "Use four tags."
        try other.save(note)
        XCTAssertThrowsError(try work.capture(preview))
        let next = try work.capture(work.prepare(.library(note.id), for: prior))
        XCTAssertThrowsError(try work.remove(prior))
        let stale = try work.open(next)
        let draft = WatchTaskDraft(title: "Check filters")
        note.body = "Use two tags."
        try other.save(note)
        XCTAssertThrowsError(try work.review(stale, change: 0, reviewed: true, task: draft))
        let expired = try work.open(next)
        XCTAssertTrue(expired.drifted)
        XCTAssertThrowsError(try work.review(expired, change: 0, reviewed: true))
        let empty = try work.database.all(WorkItem.self)
        XCTAssertTrue(empty.isEmpty)
        let latest = try work.capture(work.prepare(.library(note.id), for: next))
        XCTAssertEqual(latest.pending, 2)
        let current = try work.open(latest)
        XCTAssertEqual(current.position, 1)
        let done = try work.review(current, change: 0, reviewed: true, task: draft)
        XCTAssertEqual(done.pending, 1)
        XCTAssertThrowsError(try work.review(current, change: 0, reviewed: true, task: draft))
        let checked = try work.open(done, version: current.version.id)
        let undone = try work.review(checked, change: 0, reviewed: false)
        let reopened = try work.open(undone)
        XCTAssertEqual(reopened.version.decisions[0]?.reviewed, false)
        XCTAssertNotNil(reopened.version.decisions[0]?.taskID)
        XCTAssertThrowsError(try work.review(reopened, change: 0, reviewed: true, task: draft))
        let tasks = try work.database.all(WorkItem.self)
        XCTAssertEqual(tasks.map(\.title), [draft.title])
        XCTAssertEqual(tasks.first?.notes, "")
        try work.remove(undone)
        let remaining = try work.database.all(WorkItem.self)
        let snapshots = try work.database.all(WatchCopy.self)
        let original = try work.database.get(Note.self, id: note.id)
        XCTAssertEqual(remaining, tasks)
        XCTAssertEqual(original?.body, note.body)
        XCTAssertTrue(snapshots.isEmpty)
    }

    func testWatchReviewUsesCivilTaskDayAndAbsoluteCaptureTime() throws {
        let priorZone = NSTimeZone.default
        defer { NSTimeZone.default = priorZone }
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        let work = try service()
        var note = Note(title: "A", body: "Before")
        let first = try save(note, in: work)
        note.body = "After"
        try work.database.save(note)
        let instant = Date(timeIntervalSince1970: 1_799_000_002)
        let next = try work.capture(work.prepare(.library(note.id), for: first), now: instant)
        let project = Project(name: "Project")
        try work.database.save(project)
        let day = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2027, month: 3, day: 14)))
        let task = WatchTaskDraft(title: "Change wording", day: day, projectID: project.id)
        _ = try work.review(work.open(next), change: 0, reviewed: true, task: task)
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let saved = try XCTUnwrap(work.database.all(WorkItem.self).first)
        let restored = try XCTUnwrap(work.database.get(WatchEntry.self, id: first.id))
        let calendar = Calendar.current
        let date = try XCTUnwrap(saved.day)
        XCTAssertEqual(calendar.component(.year, from: date), 2027)
        XCTAssertEqual(calendar.component(.month, from: date), 3)
        XCTAssertEqual(calendar.component(.day, from: date), 14)
        XCTAssertEqual(restored.versions.last?.date, instant)
        XCTAssertEqual(saved.projectID, project.id)
    }

    func testWatchChangedCitationAndExplicitWholeSourceEvidence() throws {
        let work = try service()
        let db = work.database
        let task = WorkItem(title: "Confirm order")
        try db.save(task)
        var note = Note(title: "Paper", body: "Intro\n  8 sheets\nLimit\nEnd")
        note.taskID = task.id
        let entry = try save(note, in: work)
        let range = (note.body as NSString).range(of: "  8 sheets")
        let highlight = try ResearchHighlight(source: note, range: range)
        var question = ResearchQuestion(title: "How much stock?")
        question.sourceIDs = [note.id]
        question.highlights = [highlight]
        try db.save(question)
        let passage = try RehearsalPassage(highlight, in: note)
        let manuscript = try Manuscript(draft: ManuscriptDraft(title: "Report", sections: [.init(title: "Amount")],
                                                              sources: [.init(passage: passage)]))
        try db.save(manuscript)
        let prompt = try RehearsalPrompt(deck: "Paper", question: "How much?", answer: "8 sheets", passage: passage)
        let card = try XCTUnwrap(RehearsalService(database: db).save(prompt).after)
        var draft = DecisionDraft(evidence: [note])
        draft.title = "Order by the sheet"
        draft.topic = "Supply"
        draft.rationale = "Fixed order size"
        let service = DecisionService(database: db)
        let decision = try service.apply(service.preview(draft)).note
        var linked = Note(title: "Plan", body: "Schedule")
        linked.links = [note.id]
        try db.save(linked)
        let sameWords = Note(title: "Unrelated", body: "8 sheets")
        try db.save(sameWords)
        note.body = "Intro\n  10 sheets\nLimit\nEnd"
        let update = try save(note, in: work, after: entry)
        let view = try work.open(update)
        let references = try work.references(view)
        let quotes = references.items.filter { $0.evidence.isPassage }
        XCTAssertEqual(Set(quotes.map(\.target)), Set([card.id, manuscript.id, question.id]))
        XCTAssertTrue(quotes.allSatisfy { $0.evidence == .absent && $0.oldLine == 2 &&
            $0.newLine == nil && $0.quote == "8 sheets" && $0.indices == [0] })
        XCTAssertEqual(references.items.first { $0.target == decision.id }?.evidence, .previous)
        let entire = references.items.filter { $0.evidence == .linked }
        XCTAssertEqual(Set(entire.map(\.target)), Set([question.id, task.id, linked.id]))
        XCTAssertFalse(references.items.contains { $0.target == sameWords.id })
        try db.save(Modules(disabled: ["writing", "research", "rehearsal"]))
        let limited = try work.references(view)
        XCTAssertEqual(Set(limited.items.map(\.target)), Set([decision.id, task.id, linked.id]))
    }

    func testWatchQuoteAmbiguityRelocationAndStaleOwner() throws {
        let work = try service()
        var note = Note(title: "Speakers", body: "🎤\nGuest A\nClosing")
        let source = try save(note, in: work)
        var question = ResearchQuestion(title: "Order")
        let range = (note.body as NSString).range(of: "Guest A")
        question.highlights = [try ResearchHighlight(source: note, range: range)]
        try work.database.save(question)
        note.body = "Guest A\n🎤\nGuest A\nClosing"
        let duplicate = try save(note, in: work, after: source)
        let matches = try work.references(work.open(duplicate))
        XCTAssertEqual(matches.items.first?.evidence, .repeated)
        XCTAssertNil(matches.items.first?.newLine)
        note.body = "🎤\nGuest A\nClosing"
        let again = try save(note, in: work, after: duplicate)
        XCTAssertNotEqual(again.versions.last?.id, source.versions.last?.id)
        note.body = "🎤\nClosing\nGuest A"
        let moved = try save(note, in: work, after: again)
        let report = try work.references(work.open(moved, version: moved.versions.last?.id))
        XCTAssertEqual(report.items.first?.evidence, .shifted)
        XCTAssertEqual(report.items.first?.newLine, 3)
        note.body = "Obsolete"
        let expired = try save(note, in: work, after: moved)
        let missing = try work.references(work.open(expired, version: expired.versions.last?.id))
        XCTAssertEqual(missing.items.first?.evidence, .unverified)
        XCTAssertNil(missing.items.first?.quote)
    }

    func testWatchOverlappingQuoteRemovalShowsBothAbsenceAndUncertainty() throws {
        let work = try service()
        var note = Note(title: "Overlap", body: "aaaa\nremaining")
        let first = try save(note, in: work)
        var owner = ResearchQuestion(title: "Overlap test")
        owner.highlights = [try ResearchHighlight(source: note, range: NSRange(location: 1, length: 3))]
        try work.database.save(owner)
        note.body = "remaining"
        let updated = try save(note, in: work, after: first)
        let result = try work.references(work.open(updated))
        XCTAssertEqual(result.items.first?.evidence, .absentRepeated)
        XCTAssertNil(result.items.first?.newLine)
    }

    func testWatchDisabledPrivateAndMissingSourcesCanStillBeRemoved() throws {
        let work = try service()
        let db = work.database
        var note = Note(title: "Draft", body: "First")
        for origin in ["From a worker", "Diary", "Research", "Routine", "Daymark tools"] {
            note.origin = origin
            try db.save(note)
            XCTAssertThrowsError(try work.prepare(.library(note.id)))
        }
        note.origin = "Personal"
        note.tags = ["비공개"]
        try db.save(note)
        XCTAssertThrowsError(try work.prepare(.library(note.id)))
        note.tags = []
        let first = try save(note, in: work)
        let task = WorkItem(title: "Follow up")
        try db.save(task)
        let pin = try work.link(first, task: task.id, linked: true)
        let policy = MemoryPolicy().excluding(.init(task))
        try db.save(policy)
        let report = try work.references(work.open(pin))
        XCTAssertEqual(report.unavailablePins, [task.id])
        XCTAssertTrue(report.items.isEmpty)
        try db.save(policy.excluding(.init(note)))
        XCTAssertThrowsError(try work.open(pin))
        let hidden = try WatchStatus(database: db)
        XCTAssertEqual(hidden.sources, 0)
        try db.save(MemoryPolicy())
        var settings = Modules(disabled: ["library"])
        try db.save(settings)
        XCTAssertThrowsError(try work.open(pin))
        settings.disabled = ["watchlist"]
        try db.save(settings)
        XCTAssertThrowsError(try work.remove(pin))
        XCTAssertThrowsError(try WatchStatus(database: db))
        settings.disabled = []
        try db.save(settings)
        try db.delete(Note.self, id: note.id)
        XCTAssertThrowsError(try work.open(pin))
        try work.remove(pin)
        let copies = try db.all(WatchCopy.self)
        XCTAssertEqual(copies.count, 0)
    }

    func testWatchWrittenLinksRespectPrivateAmbiguityOverridesAndDeletedOwners() throws {
        let work = try service()
        let note = Note(title: "Brief", body: "First range")
        let first = try save(note, in: work)
        let view = try work.open(first)
        var owner = Note(title: "Production log", body: "Approved in [[Brief]].")
        try work.database.save(owner)
        try work.database.save(Note(title: "Plain words", body: "Brief"))
        let unique = try work.references(view)
        XCTAssertEqual(unique.items.map(\.target), [owner.id])
        var sameName = Note(title: "BRIEF", body: "A different work")
        sameName.tags = ["private"]
        try work.database.save(sameName)
        let ambiguous = try work.references(view)
        XCTAssertTrue(ambiguous.items.isEmpty)
        owner.referenceChoices = [LibraryIndex.key(note.title): note.id]
        try work.database.save(owner)
        let pinned = try work.references(view)
        XCTAssertEqual(pinned.items.map(\.target), [owner.id])
        owner.body = "A removed reference"
        try work.database.save(owner)
        let changed = try work.references(view)
        XCTAssertTrue(changed.items.isEmpty)
        try work.database.delete(Note.self, id: owner.id)
        let deleted = try work.references(view)
        XCTAssertTrue(deleted.items.isEmpty)
    }

    func testWatchVersionLimitPreservesHistoryAndBackup() throws {
        let work = try service()
        var note = Note(title: "Field guide", body: "Version one")
        var entry = try save(note, in: work)
        for i in 2...WatchEntry.versionLimit {
            note.body = "Version \(i)"
            entry = try save(note, in: work, after: entry)
        }
        XCTAssertThrowsError(try work.prepare(.library(note.id), for: entry))
        let baseline = try work.open(entry, version: entry.versions.first?.id)
        XCTAssertEqual(baseline.after.body, "Version one")
        let backup = work.database.url.deletingLastPathComponent().appendingPathComponent("copy.sqlite")
        try work.database.backup(to: backup)
        try work.remove(entry)
        let restored = WatchService(database: try Database(url: backup))
        let last = try restored.open(entry, version: entry.versions.last?.id)
        XCTAssertEqual(last.after.body, note.body)
        XCTAssertEqual(last.entry.pending, WatchEntry.versionLimit - 1)
        XCTAssertNil(BackupCategory.watchlist.portable)
        // Reaching the retention boundary cannot strand an old review.
        note.body = "Current version is outside the complete history"
        try restored.database.save(note)
        let frozen = try restored.open(entry)
        XCTAssertTrue(frozen.drifted)
        XCTAssertFalse(frozen.requiresComparison)
        let checked = try restored.review(frozen, change: 0, reviewed: true)
        let stale = try restored.open(checked)
        note.body = "Changed in a second client"
        try restored.database.save(note)
        XCTAssertThrowsError(try restored.review(stale, change: 0, reviewed: true))
    }

    func testWatchManualLineAnchorAndFollowUpSurviveSubsequentFileRevisions() throws {
        let work = try service()
        let file = work.database.url.deletingLastPathComponent().appendingPathComponent("hours.md")
        func version(_ body: String, after entry: WatchEntry? = nil) throws -> WatchEntry {
            try Data(body.utf8).write(to: file)
            return try work.capture(work.prepare(.file(file), for: entry))
        }
        let base = try version("First\nOpen at four\nEnd\n")
        let session = try work.open(base)
        let task = WorkItem(title: "Check with the venue")
        try work.database.storeTask(task)
        let anchor = WatchTaskAnchor(version: session.version, line: session.newLines[1])
        let pinned = try work.link(base, task: task.id, linked: true, line: anchor)
        let index = try String(decoding: Database.encoder().encode(pinned), as: UTF8.self)
        XCTAssertFalse(index.contains("Open at four"))
        XCTAssertFalse(index.contains(task.title))
        let reorder = try version("Open at four\nFirst\nEnd\n", after: pinned)
        let shifted = try work.references(work.open(reorder))
        XCTAssertEqual(shifted.items.first?.evidence, .shifted)
        XCTAssertEqual(shifted.items.first?.oldLine, 2)
        XCTAssertEqual(shifted.items.first?.newLine, 1)
        let changed = try version("Open at five\nFirst\nEnd\n", after: reorder)
        let comparison = try work.open(changed, version: changed.versions.last?.id)
        let links = try work.references(comparison)
        XCTAssertEqual(links.items.first?.evidence, .absent)
        XCTAssertEqual(links.items.first?.lineVersion, 1)
        XCTAssertEqual(links.items.first?.quote, "Open at four")
        XCTAssertEqual(links.items.first?.indices, [0])
        let reviewed = try work.review(comparison, change: 0, reviewed: true, task: .init(title: "Call the caterer"))
        let newID = try XCTUnwrap(reviewed.versions.last?.decisions[0]?.taskID)
        let next = try version("Open at six\nFirst\nEnd\n", after: reviewed)
        let subsequent = try work.references(work.open(next, version: next.versions.last?.id))
        let follow = try XCTUnwrap(subsequent.items.first { $0.target == newID })
        XCTAssertEqual(follow.lineVersion, 3)
        XCTAssertEqual(follow.quote, "Open at five")
        XCTAssertEqual(follow.evidence, .absent)
        XCTAssertEqual(subsequent.items.first { $0.target == task.id }?.evidence, .unverified)
        let unpinned = try work.link(next, task: task.id, linked: false)
        XCTAssertNil(unpinned.taskAnchors)
        XCTAssertThrowsError(try work.link(unpinned, task: task.id, linked: true, line: anchor))
        let retained = try work.database.get(WorkItem.self, id: task.id)
        XCTAssertEqual(retained?.title, task.title)
    }

    func testWatchLineAnchorRejectsEmptyAndStaleLinesAndKeepsDuplicatesAmbiguous() throws {
        let work = try service()
        let task = WorkItem(title: "Check booking")
        try work.database.storeTask(task)
        var note = Note(title: "Schedule", body: "Line one\n\nEnd")
        let base = try save(note, in: work)
        let view = try work.open(base)
        let blank = WatchTaskAnchor(version: view.version, line: view.newLines[1])
        XCTAssertThrowsError(try work.link(base, task: task.id, linked: true, line: blank))
        let first = WatchTaskAnchor(version: view.version, line: view.newLines[0])
        let edited = "Line one\nLine one\nEnd"
        note.body = edited
        try work.database.save(note)
        XCTAssertThrowsError(try work.link(base, task: task.id, linked: true, line: first))
        note.body = view.after.body
        try work.database.save(note)
        let pinned = try work.link(base, task: task.id, linked: true, line: first)
        note.body = edited
        let updated = try save(note, in: work, after: pinned)
        let links = try work.references(work.open(updated))
        XCTAssertEqual(links.items.first?.evidence, .repeated)
        XCTAssertNil(links.items.first?.newLine)
        try work.database.save(MemoryPolicy().excluding(.init(task)))
        let hidden = try work.references(work.open(updated))
        XCTAssertTrue(hidden.items.isEmpty)
        XCTAssertEqual(hidden.unavailablePins, [task.id])
    }

    func testWatchVersionIntegrityAndChangedProjectRollBackReview() throws {
        let work = try service()
        var note = Note(title: "Scope", body: "Two screens")
        let first = try save(note, in: work)
        note.title = "New scope"
        note.sourceURL = "https://example.org/brief"
        let next = try save(note, in: work, after: first)
        let view = try work.open(next)
        XCTAssertEqual(view.changes.map(\.kind), [.title, .address])
        let project = Project(name: "Pilot")
        let task = WatchTaskDraft(title: "Review the scope", projectID: project.id)
        XCTAssertThrowsError(try work.review(view, change: 0, reviewed: true, task: task))
        try work.database.save(project)
        var settings = Modules(disabled: ["tasks"])
        try work.database.save(settings)
        XCTAssertThrowsError(try work.review(view, change: 0, reviewed: true, task: task))
        settings.disabled = []
        try work.database.save(settings)
        let saved = try XCTUnwrap(work.database.get(WatchCopy.self, id: view.version.id))
        let altered = WatchCopy(id: saved.id, entryID: saved.entryID, previousID: saved.previousID,
                                capture: saved.capture, changes: Array(saved.changes.reversed()))
        try work.database.save(altered)
        XCTAssertThrowsError(try work.open(next))
        XCTAssertThrowsError(try work.review(view, change: 0, reviewed: true, task: task))
        let tasks = try work.database.all(WorkItem.self)
        XCTAssertTrue(tasks.isEmpty)
        let stored = try work.database.get(WatchEntry.self, id: first.id)
        XCTAssertEqual(stored?.pending, 2)
    }
}
