import XCTest
@testable import DaymarkCore

final class BriefReviewPrivacyTests: XCTestCase {
    private struct Switches: Record {
        static let kind = "preferences"
        var id = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
        var disabled = Set<String>()
    }
    private let text = "An original caption"
    private let at = Date(timeIntervalSince1970: 1_800_000_100)
    private func service() throws -> BriefReviewService {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return BriefReviewService(database: try Database(url: directory.appendingPathComponent("Brief.sqlite")))
    }
    private func fresh(_ service: BriefReviewService, linked: Bool = false) throws -> BriefReading {
        let draft: BriefDraft
        if linked {
            let section = ManuscriptSection(title: "Restricted heading", body: text)
            let book = try Manuscript(draft: .init(title: "Restricted title", sections: [section]))
            try service.database.save(book)
            draft = .section(BriefSource(book, section: section.id))
        } else { draft = .written(text) }
        let sheet = try BriefReview(title: "Test", draft: draft, requirements: BriefReview.expand("A caption\nCredit"))
        let initial = try service.create(sheet)
        let id = initial.rows[0].id
        let addition = try service.revise(initial, .link(id, range: NSRange(text.startIndex..., in: text)))
        return try service.revise(addition, .check(id, note: ""))
    }

    func testManuscriptReferenceStoresNoTextAndHidesAfterRemoval() throws {
        let api = try service()
        let live = try fresh(api, linked: true)
        XCTAssertEqual(live.text, text)
        XCTAssertEqual(live.counts, BriefCounts(linked: 1, checked: 1, missing: 1))
        let source = try XCTUnwrap(live.review.draft.source)
        let encoded = String(decoding: try Database.encoder().encode(live.review), as: UTF8.self)
        XCTAssertFalse(encoded.contains(text))
        XCTAssertFalse(encoded.contains("Restricted"))
        XCTAssertThrowsError(try api.checkpoint(live.review, name: "Forbidden"))
        try api.share(live, replacing: nil, now: at)
        try api.database.delete(Manuscript.self, id: source.manuscript)
        let removed = try api.read(live.id)
        XCTAssertEqual(removed.status, .unavailable)
        XCTAssertNil(removed.text)
        XCTAssertNil(removed.rows[0].passage)
        XCTAssertNil(removed.rows[0].check)
        XCTAssertEqual(removed.counts.missing, 2)
        XCTAssertTrue(removed.uncovered().isEmpty)
        XCTAssertTrue(removed.suggestions(for: live.rows[0].id).isEmpty)
        XCTAssertThrowsError(try api.sharedCounts(now: at))
        XCTAssertThrowsError(try api.revise(live, .rename("Rename")))
        XCTAssertThrowsError(try api.share(removed, replacing: nil, now: at))
        try api.delete(removed.review, versions: [])
        XCTAssertTrue(try api.database.all(BriefAccess.self).isEmpty)
    }

    func testSourceRefreshRequiresCurrentVersionAndClearsAllChecks() throws {
        let api = try service()
        let initial = try fresh(api, linked: true)
        let old = try XCTUnwrap(initial.review.draft.source)
        let section = ManuscriptSection(id: old.section, title: "Portrait", body: "Different caption")
        let updated = try Manuscript(id: old.manuscript, draft: .init(title: "Open", sections: [section]))
        try api.database.save(updated)
        let stale = try api.read(initial.id)
        XCTAssertEqual(stale.status, .changed)
        XCTAssertNil(stale.text)
        XCTAssertThrowsError(try api.revise(initial, .draft(.written("Replacement"))))
        let fresh = try api.revise(stale, .draft(.section(BriefSource(updated, section: old.section))))
        XCTAssertEqual(fresh.text, section.body)
        XCTAssertEqual(fresh.counts.linked, 0)
        XCTAssertEqual(fresh.rows[0].requirement.change, .newSource)
        XCTAssertThrowsError(try api.revise(fresh, .draft(.section(old))))
    }

    func testSourceExclusionAndScreeningBlockEvenAnExistingReading() throws {
        let api = try service()
        let item = try fresh(api, linked: true)
        let ref = try XCTUnwrap(item.review.draft.source)
        try api.share(item, replacing: nil, now: at)
        var policy = MemoryPolicy()
        policy.exclusions.insert(MemorySourceKey(kind: Manuscript.kind, id: ref.manuscript))
        try api.database.save(policy)
        XCTAssertNil(try api.read(item.id).text)
        XCTAssertThrowsError(try api.sharedCounts(now: at))
        XCTAssertThrowsError(try api.revise(item, .question(item.rows[0].id, text: "Follow up")))
        policy.exclusions.removeAll()
        try api.database.save(policy)
        XCTAssertEqual(try api.read(item.id).text, text)
        XCTAssertThrowsError(try api.sharedCounts(now: at))
        let section = ManuscriptSection(title: "Unrelated", body: "Password: demo data")
        let book = try Manuscript(draft: .init(title: "Another draft", sections: [section]))
        try api.database.save(book)
        let selection = BriefDraft.section(BriefSource(book, section: section.id))
        XCTAssertThrowsError(try api.revise(item, .draft(selection)))
        XCTAssertFalse(BriefPolicy().permits(book, section: section))
    }

    func testChecksSurviveRelaunchWhileConcurrentEditsAreRejected() throws {
        let api = try service()
        let item = try fresh(api)
        let peer = BriefReviewService(database: try Database(url: api.database.url))
        let still = try peer.read(item.id)
        XCTAssertEqual(still, item)
        try api.share(item, replacing: nil, now: at)
        let added = try peer.revise(still, .add(BriefReview.expand("A third requirement")))
        XCTAssertThrowsError(try api.sharedCounts(now: at))
        XCTAssertThrowsError(try api.revise(item, .reopen(item.rows[0].id)))
        XCTAssertThrowsError(try api.checkpoint(item.review, name: "Before"))
        XCTAssertThrowsError(try api.delete(item.review, versions: []))
        XCTAssertEqual(added, try api.read(item.id))
        XCTAssertEqual(added.counts, BriefCounts(linked: 1, checked: 1, missing: 2))
    }

    func testCheckpointsAreDeliberateAndCannotBeRestoredAfterDeletion() throws {
        let api = try service()
        let item = try fresh(api)
        let current = try api.revise(item, .draft(.written("Draft 2")))
        XCTAssertTrue(try api.database.all(BriefVersion.self).isEmpty)
        let retained = try api.checkpoint(current.review, name: "First checkpoint")
        let last = try api.revise(current, .draft(.written("Draft 3")))
        XCTAssertThrowsError(try api.delete(last.review, versions: []))
        let restored = try api.restore(retained, to: last)
        XCTAssertEqual(restored.text, "Draft 2")
        XCTAssertEqual(restored.review.draftNumber, 4)
        XCTAssertEqual(restored.counts.checked, 0)
        try api.delete(retained)
        XCTAssertThrowsError(try api.restore(retained, to: restored))
        let version = try api.checkpoint(restored.review, name: "Second checkpoint")
        try api.delete(restored.review, versions: [version])
        XCTAssertTrue(try api.database.all(BriefReview.self).isEmpty)
        XCTAssertTrue(try api.database.all(BriefVersion.self).isEmpty)
    }

    func testRevocationAppliesToOpenClientsAndStaleDialogsCannotRegrant() throws {
        let api = try service()
        let item = try fresh(api)
        let peer = BriefReviewService(database: try Database(url: api.database.url))
        XCTAssertThrowsError(try peer.sharedCounts(now: at))
        let first = try api.share(item, replacing: nil, now: at)
        XCTAssertEqual(try peer.sharedCounts(now: at), item.counts)
        XCTAssertThrowsError(try peer.sharedCounts(now: at.addingTimeInterval(-1)))
        XCTAssertEqual(try peer.sharedCounts(now: at.addingTimeInterval(1799)), item.counts)
        XCTAssertThrowsError(try peer.sharedCounts(now: at.addingTimeInterval(1800)))
        XCTAssertThrowsError(try peer.share(item, replacing: nil))
        let other = try fresh(api)
        let next = try peer.share(other, replacing: first, now: at)
        XCTAssertThrowsError(try api.revoke(first))
        try api.revoke(next)
        XCTAssertThrowsError(try peer.sharedCounts(now: at))
        XCTAssertThrowsError(try peer.share(item, replacing: next))
        try api.share(item, replacing: nil, now: at)
        let json = String(decoding: try Database.encoder().encode(peer.sharedCounts(now: at)), as: UTF8.self)
        XCTAssertEqual(json, #"{"checked":1,"linked":1,"missing":1}"#)
    }

    func testDisablingAnyRequiredModuleRevokesCountsAndPreservesData() throws {
        let api = try service()
        let item = try fresh(api, linked: true)
        var prefs = Switches()
        try api.database.save(prefs)
        for name in ["briefReview", "agents", "writing"] {
            let grant = try api.share(item, replacing: nil, now: at)
            prefs.disabled = [name]
            try api.database.save(prefs)
            XCTAssertThrowsError(try api.sharedCounts(now: at))
            if name == "briefReview" { XCTAssertThrowsError(try api.read(item.id)) }
            if name == "writing" { XCTAssertNil(try api.read(item.id).text) }
            XCTAssertThrowsError(try api.share(item, replacing: grant, now: at))
            prefs.disabled = []
            try api.database.save(prefs)
            XCTAssertThrowsError(try api.sharedCounts(now: at))
            XCTAssertEqual(try api.read(item.id), item)
            try api.revoke(grant)
        }
    }

    func testFullBackupRecoversVersionsWithoutRestoringActiveSharing() throws {
        let api = try service()
        let active = try fresh(api)
        let first = try api.checkpoint(active.review, name: "Before")
        let second = try api.revise(active, .draft(.written("Another caption")))
        try api.share(second, replacing: nil, now: at)
        let url = api.database.url.deletingLastPathComponent().appendingPathComponent("Copy.sqlite")
        let backup = try BackupFiles.save(from: api.database, to: url)
        XCTAssertEqual(backup.report.recovery?.total, 0)
        let restored = BriefReviewService(database: try Database(url: url))
        XCTAssertEqual(try restored.read(active.id), second)
        XCTAssertEqual(try restored.database.all(BriefVersion.self), [first])
        XCTAssertThrowsError(try restored.sharedCounts(now: at))
        XCTAssertEqual(try api.sharedCounts(now: at), second.counts)
    }

    func testExplicitKeepAndReplaceIsAtomicEvenWhenTheSourceGoesMissing() throws {
        let api = try service()
        let active = try fresh(api)
        let section = ManuscriptSection(title: "Chosen", body: text)
        let book = try Manuscript(draft: .init(title: "Unpublished", sections: [section]))
        let source = BriefSource(book, section: section.id)
        XCTAssertThrowsError(try api.replace(active, with: .section(source), keepAs: "Old draft"))
        XCTAssertTrue(try api.database.all(BriefVersion.self).isEmpty)
        let current = try api.replace(active, with: .written("A new proof"), keepAs: "Old draft")
        XCTAssertEqual(current.counts.checked, 0)
        let versions = try api.database.all(BriefVersion.self)
        XCTAssertEqual(versions.count, 1)
        XCTAssertEqual(versions.first?.text, text)
        XCTAssertThrowsError(try api.replace(active, with: .written("Different"), keepAs: "Obsolete"))
        XCTAssertEqual(try api.database.all(BriefVersion.self), versions)
    }

    func testBackupCategoryHasNoPortableOrSelectiveExport() throws {
        for kind in [BriefReview.kind, BriefVersion.kind, BriefAccess.kind] {
            XCTAssertEqual(BackupCategory(kind: kind), .briefReview)
            XCTAssertNil(BackupCategory(kind: kind).portable)
        }
    }
}
