import XCTest
@testable import DaymarkCore

final class WritingTests: XCTestCase {
    private let instant = Date(timeIntervalSince1970: 1_790_123_456)
    private struct Modules: Record {
        static let kind = "preferences"
        var id = UUID()
        var disabled: [String]
    }

    private func store() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Writing \(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("workspace.sqlite"))
    }

    private func book(_ db: Database) throws -> Manuscript {
        var a = Note(title: "Field [log]", body: "Preface\n해변 🌊 <b> *tea* \nUnquoted conclusion")
        a.sourceURL = "https://example.org/log?public=1"
        let b = Note(title: "Interviews", body: "Reserved excerpt.")
        let c = Note(title: "Unused source", body: "Unused private quotation.")
        for note in [a, b, c] { try db.save(note) }
        let highlight = try ResearchHighlight(source: a, range: (a.body as NSString).range(of: "해변 🌊 <b> *tea*"))
        let one = try ManuscriptSource(passage: RehearsalPassage(highlight, in: a))
        let two = try ManuscriptSource(passage: RehearsalPassage(b, range: NSRange(b.body.startIndex..., in: b.body)))
        let three = try ManuscriptSource(passage: RehearsalPassage(c, range: NSRange(c.body.startIndex..., in: c.body)))
        let sections = [
            ManuscriptSection(title: "Introduction", body: "On the coast \(two.citation)\n\(one.quotation)"),
            ManuscriptSection(title: "Morning", body: "Dawn \(one.citation)", finished: true)
        ]
        return try WritingService(database: db).save(
            ManuscriptDraft(title: "Essay", target: 400, sections: sections, sources: [one, two, three]), now: instant)
    }

    func testManuscriptCompilesOnlySelectedCitationsInFirstUseOrder() throws {
        let db = try store(), original = try book(db), service = WritingService(database: db)
        let proof = WritingProof(original, notes: try db.all(Note.self))
        let first = original.draft.sources[0], second = original.draft.sources[1]
        XCTAssertEqual(proof.references.map(\.source), [second, first])
        XCTAssertEqual(proof.references.map(\.uses), [1, 2])
        XCTAssertEqual(proof.references.map(\.quotations), [0, 1])
        XCTAssertEqual(original.draft.words, 4)
        let text = try XCTUnwrap(proof.markdown)
        XCTAssertTrue(text.contains("On the coast [1]"))
        XCTAssertTrue(text.contains("“해변 🌊 \\<b\\> \\*tea\\*” [2]"))
        XCTAssertTrue(text.contains("1. Interviews — Line 1\n2. Field \\[log\\] — Line 2"))
        XCTAssertTrue(proof.readingText[original.draft.sections[0].id]?.contains("해변 🌊 <b> *tea*") == true)
        for secret in ["Reserved excerpt", "Unused", "example.org", "Unquoted", "⟦", first.key, first.passage.noteID.uuidString] {
            XCTAssertFalse(text.contains(secret))
        }
        XCTAssertEqual(try service.checkedMarkdown(proof), Data(text.utf8))
        XCTAssertTrue(WritingProof(original, notes: try db.all(Note.self), includeURLs: true).markdown?.contains(
            "<https://example.org/log?public=1>") == true)
        var reordered = original.draft
        try reordered.move(reordered.sections[1].id, to: 0)
        XCTAssertThrowsError(try reordered.move(reordered.sections[0].id, to: -1))
        let next = try service.save(reordered, replacing: original)
        XCTAssertThrowsError(try service.checkedMarkdown(proof))
        let revised = WritingProof(next, notes: try db.all(Note.self))
        XCTAssertEqual(revised.references.map(\.source), [first, second])
        XCTAssertTrue(revised.markdown?.hasPrefix("# Essay\n\n## Morning\n\nDawn [1]") == true)
        XCTAssertTrue(revised.markdown?.contains("On the coast [2]") == true)
    }

    func testManuscriptStaleMissingDisabledAndRepairedSources() throws {
        let db = try store(), original = try book(db), service = WritingService(database: db)
        let proof = WritingProof(original, notes: try db.all(Note.self))
        let source = original.draft.sources[0]
        var note = try XCTUnwrap(db.get(Note.self, id: source.passage.noteID))
        note.body = "New paragraph\n" + note.body
        try db.save(note)
        let changed = WritingProof(original, notes: try db.all(Note.self))
        XCTAssertNil(changed.markdown)
        XCTAssertEqual(changed.issues.first?.sourceID, source.id)
        XCTAssertEqual(changed.states[source.id], .changed)
        XCTAssertThrowsError(try service.checkedMarkdown(proof))
        XCTAssertThrowsError(try service.save(original.draft))
        let replacement = try XCTUnwrap(source.passage.relocated(in: note))
        var repaired = original.draft
        repaired.sources[0] = ManuscriptSource(id: source.id, passage: replacement)
        let updated = try service.save(repaired, replacing: original, savingBefore: "Before replacing")
        let verified = WritingProof(updated, notes: try db.all(Note.self))
        XCTAssertTrue(verified.markdown?.contains("Line 3") == true)
        XCTAssertEqual(verified.references[1].quotations, 1)
        XCTAssertEqual(WritingProof(updated, notes: nil).states[source.id], .unavailable)
        var prefs = Modules(disabled: ["library"])
        try db.save(prefs)
        XCTAssertThrowsError(try service.checkedMarkdown(verified))
        prefs.disabled = []
        try db.save(prefs)
        try db.delete(Note.self, id: note.id)
        let deleted = WritingProof(updated, notes: try db.all(Note.self))
        XCTAssertEqual(deleted.states[source.id], .missing)
        XCTAssertNil(deleted.markdown)
        XCTAssertThrowsError(try service.checkedMarkdown(verified))
        try db.save(note)
        try db.delete(Note.self, id: original.draft.sources[2].passage.noteID)
        XCTAssertNotNil(try service.checkedMarkdown(verified))
    }

    func testManuscriptBrokenMarkersAndDraftLimits() throws {
        let db = try store(), original = try book(db)
        for malformed in ["⟦C:xyz⟧", "⟦C:00000000⟧", "⟦", "unpaired ⟧", "⟦Q:\(original.draft.sources[0].key)⟧⟧"] {
            var draft = original.draft
            draft.sections[0].body = malformed
            let proof = WritingProof(try Manuscript(draft: draft), notes: try db.all(Note.self))
            XCTAssertNil(proof.markdown)
            XCTAssertNotNil(proof.issues.first?.range)
        }
        var draft = original.draft
        draft.sources.append(draft.sources[1])
        XCTAssertThrowsError(try draft.validate())
        draft = original.draft
        draft.sections.append(draft.sections[0])
        XCTAssertThrowsError(try draft.validate())
        draft = original.draft
        draft.sections[0].body = String(repeating: "a", count: ManuscriptDraft.sectionLimit + 1)
        XCTAssertThrowsError(try draft.validate())
        draft.sections = []
        XCTAssertThrowsError(try draft.validate())
        draft = original.draft
        draft.target = -1
        XCTAssertThrowsError(try draft.validate())
        draft.target = 100
        draft.title = "Bad\nheading"
        XCTAssertThrowsError(try draft.validate())
    }

    func testWritingGuardedAutosaveAndCheckpointRecovery() throws {
        let db = try store(), original = try book(db), service = WritingService(database: db)
        let other = try Database(url: db.url)
        XCTAssertEqual(original.updatedAt, instant)
        XCTAssertEqual(try other.get(Manuscript.self, id: original.id), original)
        let version = try service.checkpoint(original, label: "Opening")
        var changed = original.draft
        changed.sections[0].body = "Author’s revised text."
        let next = try WritingService(database: other).autosave(changed, replacing: original)
        XCTAssertEqual(next.id, original.id)
        XCTAssertNotEqual(next.revision, original.revision)
        var local = original.draft
        local.sections[1].body = "Local edit without losing the other draft."
        let recovered = try service.autosave(local, replacing: original)
        XCTAssertNotEqual(recovered.id, original.id)
        XCTAssertEqual(recovered.draft.sections, local.sections)
        XCTAssertEqual(try db.get(Manuscript.self, id: original.id), next)
        XCTAssertThrowsError(try service.save(local, replacing: original))
        XCTAssertThrowsError(try service.checkpoint(original, label: "Late version"))
        XCTAssertThrowsError(try service.restore(version, replacing: recovered))
        let restored = try service.restore(version, replacing: next)
        XCTAssertEqual(restored.draft, original.draft)
        let history = try db.all(ManuscriptVersion.self)
        XCTAssertEqual(history.map(\.snapshot), [next, original])
        XCTAssertThrowsError(try service.delete(restored, versions: [version.id], review: nil))
        try service.deleteVersion(version)
        XCTAssertThrowsError(try service.restore(version, replacing: restored))
        try service.delete(restored, versions: [history[0].id], review: nil)
        XCTAssertEqual(try db.all(Manuscript.self), [recovered])
        XCTAssertTrue(try db.all(ManuscriptVersion.self).isEmpty)
        XCTAssertEqual(try db.all(Note.self).count, 3)
    }

    func testWritingComparisonTracksMovedRenamedAndEditedSections() throws {
        let db = try store(), original = try book(db)
        var changed = original.draft
        let first = changed.sections[0].id
        try changed.move(first, to: 1)
        try changed.change(first) {
            $0.title = "New heading"
            $0.finished = true
            $0.body = $0.body.replacingOccurrences(of: "coast", with: "pier")
        }
        changed.sections.append(ManuscriptSection(title: "End"))
        let changes = WritingChange.compare(original.draft, changed)
        XCTAssertEqual(changes.map(\.kind), ["Order", "Heading", "Status", "Line 1", "Added"])
        let edit = changes[3]
        XCTAssertEqual(edit.sectionID, first)
        XCTAssertEqual(edit.spans.before, "coast")
        XCTAssertEqual(edit.spans.after, "pier")
        XCTAssertEqual(edit.spans.prefix, "On the ")
        let prose = ManuscriptSection(title: "Multiple edits", body: "A long afternoon on the coast.")
        let rewritten = "One long afternoon on the pier."
        let runs = try XCTUnwrap(WritingChange.prose(prose, replacement: rewritten).first?.runs)
        XCTAssertEqual(runs.before.filter(\.changed).map(\.text), ["A", "coast"])
        XCTAssertEqual(runs.after.filter(\.changed).map(\.text), ["One", "pier"])
        XCTAssertEqual(runs.after.map(\.text).joined(), rewritten)
        let chapter = ManuscriptSection(title: "악센트", body: "café\nsame\n🌊")
        let unicode = WritingChange.prose(chapter, replacement: "cafe\u{301}\nsame\n⛵️")
        XCTAssertEqual(unicode.count, 2)
        XCTAssertTrue(WritingChange.prose(chapter, replacement: chapter.body).isEmpty)
        XCTAssertEqual(WritingChange.prose(chapter, replacement: "").first?.before, chapter.body)
        let long = String(repeating: "long\n", count: 1500)
        XCTAssertEqual(WritingChange.prose(chapter, replacement: long).first?.after, long)
    }

    func testWritingReviewHasExplicitScopeExpiryAndOneShotProposal() throws {
        let db = try store(), book = try book(db), service = WritingService(database: db)
        let section = book.draft.sections[0]
        XCTAssertTrue(try service.invitations().isEmpty)
        XCTAssertThrowsError(try service.readSection(book.id))
        let invitation = try service.invite(book, sectionID: section.id, now: instant)
        XCTAssertEqual(try service.invitations(now: instant).map(\.token), [invitation.token])
        let shared = try service.readSection(invitation.token, now: instant)
        XCTAssertEqual(shared.title, section.title)
        XCTAssertEqual(shared.body, section.body)
        XCTAssertFalse(shared.body.contains("해변"))
        XCTAssertThrowsError(try service.invite(book, sectionID: section.id, now: instant))
        XCTAssertThrowsError(try service.propose("Missing markers", token: invitation.token, now: instant))
        XCTAssertThrowsError(try service.propose(section.body, token: invitation.token, now: instant))
        XCTAssertThrowsError(try service.readSection(invitation.token, now: invitation.expires))
        XCTAssertTrue(try service.invitations(now: invitation.expires).isEmpty)
        var preferences = Modules(disabled: ["agents"])
        try db.save(preferences)
        XCTAssertThrowsError(try service.readSection(invitation.token, now: instant))
        preferences.disabled = ["writing"]
        try db.save(preferences)
        XCTAssertThrowsError(try service.invitations(now: instant))
        preferences.disabled = []
        try db.save(preferences)
        let revision = "Rewritten. " + section.body
        try service.propose(revision, token: invitation.token, now: instant)
        XCTAssertEqual(try db.get(Manuscript.self, id: book.id), book)
        XCTAssertTrue(try service.invitations(now: instant).isEmpty)
        XCTAssertThrowsError(try service.readSection(invitation.token, now: instant))
        XCTAssertThrowsError(try service.close(invitation))
        let review = try XCTUnwrap(db.get(WritingReview.self, id: book.id))
        let approved = try service.apply(review, replacing: book, now: instant)
        XCTAssertEqual(approved.draft.sections[0].body, revision)
        XCTAssertEqual(approved.draft.sections[1], book.draft.sections[1])
        XCTAssertEqual(try db.all(ManuscriptVersion.self).first?.snapshot, book)
        XCTAssertTrue(try db.all(WritingReview.self).isEmpty)
        XCTAssertThrowsError(try service.apply(review, replacing: approved))
    }

    func testWriterEditsCloseInvitationsAndGuardStaleSuggestions() throws {
        let db = try store(), original = try book(db), service = WritingService(database: db)
        let id = original.draft.sections[0].id
        let invite = try service.invite(original, sectionID: id)
        var draft = original.draft
        draft.title = "New manuscript title"
        let changed = try service.save(draft, replacing: original)
        XCTAssertTrue(try service.invitations().isEmpty)
        XCTAssertThrowsError(try service.readSection(invite.token))
        let second = try service.invite(changed, sectionID: id)
        try service.propose("Suggestion " + draft.sections[0].body, token: second.token)
        let review = try XCTUnwrap(db.get(WritingReview.self, id: original.id))
        draft.title = "Later edit"
        let later = try service.save(draft, replacing: changed)
        XCTAssertThrowsError(try service.apply(review, replacing: later))
        XCTAssertThrowsError(try service.apply(review, replacing: changed))
        XCTAssertEqual(try db.get(Manuscript.self, id: original.id), later)
        try service.close(review)
        XCTAssertTrue(try db.all(WritingReview.self).isEmpty)
    }

    func testWritingPortableArchiveAndBackupIsolatePrivateHistory() throws {
        let db = try store(), book = try book(db), target = try store()
        let service = WritingService(database: db)
        try service.checkpoint(book, label: "Private version")
        let review = try service.invite(book, sectionID: book.draft.sections[0].id)
        let export = try ArchiveIO.workspace(in: db)
        XCTAssertEqual(export.counts[.manuscripts], 1)
        XCTAssertFalse(String(decoding: try export.data(), as: UTF8.self).contains("Introduction"))
        XCTAssertEqual(export.missingSections(in: [.manuscripts]), [.notes])
        XCTAssertEqual(export.unresolvedLinks(in: [.manuscripts]), 3)
        XCTAssertFalse(String(decoding: try export.data(sections: [.notes]), as: UTF8.self).contains("Introduction"))
        let bytes = try export.data(sections: [.manuscripts, .notes])
        let json = String(decoding: bytes, as: UTF8.self)
        XCTAssertTrue(json.contains("Unused private quotation"))
        XCTAssertFalse(json.contains("Private version"))
        XCTAssertFalse(json.contains(review.token.uuidString))
        let archive = try ArchiveIO.preview(bytes, format: .json, in: target)
        try archive.merge()
        XCTAssertEqual(try target.all(Manuscript.self), [book])
        XCTAssertTrue(try target.all(WritingReview.self).isEmpty)
        XCTAssertTrue(try target.all(ManuscriptVersion.self).isEmpty)
        XCTAssertNotNil(WritingProof(book, notes: try target.all(Note.self)).markdown)
        var local = book.draft
        local.title = "Keep my edits"
        let updated = try WritingService(database: target).save(local, replacing: book)
        let old = try ArchiveIO.preview(bytes, format: .json, in: target)
        XCTAssertEqual(old.conflicts.count, 1)
        XCTAssertEqual(try target.get(Manuscript.self, id: book.id), updated)
        let backup = db.url.deletingLastPathComponent().appendingPathComponent("backup.sqlite")
        try db.backup(to: backup)
        let destination = try store()
        let restore = try ArchiveIO.preview(file: backup, format: .sqlite, in: destination)
        try restore.merge()
        XCTAssertEqual(try destination.all(Manuscript.self), [book])
        XCTAssertTrue(try destination.all(WritingReview.self).isEmpty)
        XCTAssertEqual(try Database(url: backup).all(ManuscriptVersion.self).count, 1)
    }
}
