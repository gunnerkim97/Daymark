import XCTest
import AVFAudio
import CryptoKit
@testable import DaymarkCore

final class ListeningTests: XCTestCase {
    private func database() throws -> Database {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return try Database(url: directory.appendingPathComponent("fixture.sqlite"))
    }

    private func synthesize(_ db: Database, silence: Bool = false) throws -> URL {
        let file = db.url.deletingLastPathComponent().appendingPathComponent("PrivateFile.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 2))
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let output = try AVAudioFile(forWriting: file, settings: settings)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000))
        buffer.frameLength = 48_000
        let data = try XCTUnwrap(buffer.floatChannelData)
        for i in 0..<48_000 {
            data[0][i] = 0
            data[1][i] = silence || i < 16_000 ? 0 : sin(Float(i) * 0.18) * 0.5
        }
        try output.write(from: buffer)
        return file
    }

    private func install(_ db: Database) throws -> (ListeningRecording, ListeningMedia, ListeningCaptions) {
        var (item, media) = try ListeningMedia.inspect(synthesize(db))
        item.title = "Interview"
        let text = """
        WEBVTT

        00:00.250 --> 00:01.000
        Did you see it?

        00:01.150 --> 00:02.360
        기차는 새벽에 도착했어요. 🚞
        """
        let captions = try ListeningCaptions(recording: item, vtt: Data(text.utf8))
        try ListeningService(database: db).add(item, media: media, captions: captions)
        return (item, media, captions)
    }

    func testListeningTimestampParserAndSpanBoundaries() throws {
        XCTAssertEqual(ListeningSpan.milliseconds("01:04:05.23"), 3_845_230)
        XCTAssertEqual(ListeningSpan.milliseconds("05:03.005", strict: true), 303_005)
        XCTAssertEqual(ListeningSpan.time(3_845_230, exact: true), "01:04:05.230")
        for text in ["", "12", "00:00", "00:00.", "1:00.101", "-1:01.123", "00:60.000",
                     "60:00.123", "01:65:11.200", "00:00.1234", "0000000000000000000000:00:01.001", "00:01.１２３"] {
            XCTAssertNil(ListeningSpan.milliseconds(text, strict: true))
        }
        let record = ListeningRecording(title: "Test", duration: 3000, sha256: String(repeating: "0", count: 64))
        for span in [ListeningSpan(-1), ListeningSpan(3000), ListeningSpan(2999, 3001), ListeningSpan(0, 0), ListeningSpan(Int.max)] {
            XCTAssertThrowsError(try record.saving(ListeningClip(title: "Bad time", span: span)))
        }
        let latter = ListeningClip(title: "End", span: ListeningSpan(2999, 3000))
        let first = ListeningClip(title: "Start", span: ListeningSpan(0))
        let combined = try record.saving(latter).saving(first)
        XCTAssertEqual(combined.clips, [first, latter])
        let link = DaymarkLink.clip(record.id, first.id)
        let url = try XCTUnwrap(URL(string: link.address))
        let parsed = try DaymarkLink(url: url)
        XCTAssertEqual(parsed, link)
        for bad in [link.address + "?play=1", link.address + "/", "daymark://clip/\(record.id)", link.address + "#file"] {
            let invalid = try XCTUnwrap(URL(string: bad))
            XCTAssertThrowsError(try DaymarkLink(url: invalid))
        }
    }

    func testListeningOverlapsUnicodeMarkupAndMalformedFiles() throws {
        let item = ListeningRecording(title: "Captions", duration: 7000, sha256: String(repeating: "a", count: 64))
        let long = String(repeating: "비가 내린 뒤 🦆 ", count: 312)
        let vtt = """
        \u{feff}WEBVTT daymark

        NOTE private header
        Ignore metadata.

        first
        00:00.250 --> 00:05.300 position:20%
        <v Mina><b>Hi</b> &amp; hello
        &lt;next&gt;

        second
        00:00:01.100 --> 00:00:04.250
        \(long)

        00:01.100 --> 00:02.010
        Last
        """
        let captions = try ListeningCaptions(recording: item, vtt: Data(vtt.replacingOccurrences(of: "\n", with: "\r\n").utf8))
        XCTAssertEqual(captions.cues.count, 3)
        XCTAssertEqual(captions.cues[0].text, "Mina: Hi & hello\n<next>")
        XCTAssertEqual(captions.cues[1].text, long.trimmingCharacters(in: .whitespaces))
        let index = ListeningTimeline(captions)
        XCTAssertEqual(index.active(at: 249), [])
        XCTAssertEqual(index.active(at: 250), [0])
        XCTAssertEqual(index.active(at: 1100), [2, 1, 0])
        XCTAssertEqual(index.active(at: 2010), [1, 0])
        XCTAssertEqual(index.active(at: 4250), [0])
        XCTAssertEqual(index.active(at: 5300), [])
        for bad in ["WEBVTT\n\nNOTE no cues", "WEBVTT\n\n00:01.000 --> 00:00.999\nText",
                    "WEBVTT\n\n00:01.000 --> 00:07.001\nText", "WEBVTT\n\n00:01.000-->00:02.001\nText",
                    "WEBVTT\n\n00:00.120 --> 00:02.000\n", vtt + "\n\n00:00.050 --> 00:02.000\nOops",
                    vtt + "\n\nnot a timestamp\nhello", "BAD\n\n00:00.120 --> 00:02.000\nText"] {
            XCTAssertThrowsError(try ListeningCaptions(recording: item, vtt: Data(bad.utf8)))
        }
        XCTAssertThrowsError(try ListeningCaptions(recording: item, vtt: Data(repeating: 45, count: ListeningCaptions.byteLimit + 1)))
    }

    func testListeningManyMarkersAndBoundedCaptionSharing() throws {
        let initial = ListeningRecording(title: "Long session", duration: ListeningRecording.limit,
                                         sha256: String(repeating: "a", count: 64))
        var overloaded = initial
        for i in 0..<500 {
            overloaded = try overloaded.saving(ListeningClip(title: "Marker", span: ListeningSpan(i * 1000)))
        }
        XCTAssertEqual(overloaded.open.count, 500)
        XCTAssertThrowsError(try overloaded.saving(ListeningClip(title: "Overflow", span: ListeningSpan(700))))
        let vtt = "WEBVTT\n\n" + String(repeating: "00:01.500 --> 00:01.600\nExample\n\n", count: 101)
        let captions = try ListeningCaptions(recording: initial, vtt: Data(vtt.utf8))
        XCTAssertThrowsError(try captions.sharing(ListeningSpan(1000, 1700), duration: initial.duration))
        let clone = ListeningRecording(title: initial.title, duration: initial.duration, sha256: String(repeating: "a", count: 64))
        XCTAssertNotEqual(initial.matchCode, clone.matchCode)
    }

    func testListeningStereoPeaksSilenceReplacementAndRelink() throws {
        let db = try database()
        let (item, media, _) = try install(db)
        let bytes = try media.verifiedAudio(for: item)
        XCTAssertEqual(item.duration, 3000)
        XCTAssertEqual(media.peaks.count, 2048)
        XCTAssertTrue(media.peaks.prefix(600).allSatisfy { $0 == 0 })
        XCTAssertTrue(media.peaks.suffix(600).allSatisfy { $0 >= 125 && $0 <= 128 })
        let file = try synthesize(db, silence: true)
        XCTAssertThrowsError(try media.verifiedAudio(for: item))
        XCTAssertThrowsError(try ListeningMedia.inspect(file, matching: item))
        let (_, silence) = try ListeningMedia.inspect(file)
        XCTAssertTrue(silence.peaks.allSatisfy { $0 == 0 })
        let service = ListeningService(database: db)
        XCTAssertThrowsError(try service.relink(item, previous: media, to: silence))
        let copy = db.url.deletingLastPathComponent().appendingPathComponent("copy.wav")
        try bytes.write(to: copy)
        try FileManager.default.removeItem(at: file)
        XCTAssertThrowsError(try media.verifiedAudio(for: item))
        let (_, attached) = try ListeningMedia.inspect(copy, matching: item)
        try service.relink(item, previous: media, to: attached)
        XCTAssertThrowsError(try service.relink(item, previous: media, to: media))
        let read = try Database(url: db.url)
        let latest = try read.get(ListeningMedia.self, id: item.id)
        XCTAssertEqual(latest, attached)
        let verified = try latest?.verifiedAudio(for: item)
        XCTAssertEqual(verified, bytes)
        let remote = try XCTUnwrap(URL(string: "https://example.invalid/trap.wav"))
        XCTAssertThrowsError(try ListeningMedia.inspect(remote))
    }

    func testListeningSiblingWindowCanRefreshCaptionAccessWithoutReadingUnrelatedRows() throws {
        let db = try database()
        let (audio, _, track) = try install(db)
        let observer = ListeningService(database: try Database(url: db.url))
        let original = try observer.captionSequence(for: audio.id)
        try db.storeTask(WorkItem(title: "Arrange the timetable"))
        let afterTask = try observer.captionSequence(for: audio.id)
        XCTAssertEqual(afterTask, original)
        let service = ListeningService(database: db)
        let shared = try track.sharing(track.cues[0].span, duration: audio.duration)
        try service.changeCaptions(for: audio, revision: track.revision, to: shared)
        let afterShare = try observer.captionSequence(for: audio.id)
        XCTAssertNotEqual(afterShare, original)
        try service.changeCaptions(for: audio, revision: shared.revision, to: nil)
        let afterRemoval = try observer.captionSequence(for: audio.id)
        XCTAssertEqual(afterRemoval, 0)
    }

    func testListeningScopedSharingRequiresCurrentGrantAndNewCaptionsRevoke() throws {
        let db = try database()
        let (audio, _, track) = try install(db)
        let service = ListeningService(database: db)
        XCTAssertNil(track.shared)
        XCTAssertThrowsError(try track.sharedCues(grant: UUID(), duration: audio.duration))
        XCTAssertThrowsError(try track.sharing(ListeningSpan(250), duration: audio.duration))
        XCTAssertThrowsError(try track.sharing(ListeningSpan(0, 120_001), duration: 120_001))
        XCTAssertThrowsError(try track.sharing(ListeningSpan(255, 999), duration: audio.duration))
        let window = ListeningSpan(300, 2360)
        let expected = try track.preview(window, duration: audio.duration)
        XCTAssertEqual(expected, [track.cues[1]])
        let allowed = try track.sharing(window, duration: audio.duration)
        let grant = try XCTUnwrap(allowed.shared)
        try service.changeCaptions(for: audio, revision: track.revision, to: allowed)
        let rows = try allowed.sharedCues(grant: grant.id, duration: audio.duration)
        XCTAssertEqual(rows, expected)
        let portable = try ArchiveIO.export(.json, from: db)
        XCTAssertFalse(String(decoding: portable, as: UTF8.self).contains(grant.id.uuidString))
        let revoked = try allowed.sharing(nil, duration: audio.duration)
        try service.changeCaptions(for: audio, revision: allowed.revision, to: revoked)
        XCTAssertThrowsError(try revoked.sharedCues(grant: grant.id, duration: audio.duration))
        XCTAssertThrowsError(try service.changeCaptions(for: audio, revision: track.revision, to: allowed))
        let again = try revoked.sharing(window, duration: audio.duration)
        XCTAssertNotEqual(grant.id, again.shared?.id)
        try service.changeCaptions(for: audio, revision: revoked.revision, to: again)
        let fresh = try ListeningCaptions(recording: audio, vtt: Data("WEBVTT\n\n00:01.150 --> 00:02.360\nNew material".utf8))
        try service.changeCaptions(for: audio, revision: again.revision, to: fresh)
        let read = try XCTUnwrap(try db.get(ListeningCaptions.self, id: audio.id))
        XCTAssertNil(read.shared)
        let secondID = try XCTUnwrap(again.shared?.id)
        XCTAssertThrowsError(try read.sharedCues(grant: secondID, duration: audio.duration))
    }

    func testListeningTaskUndoStaleReviewAndAtomicResearch() throws {
        let db = try database()
        let second = try Database(url: db.url)
        let service = ListeningService(database: db)
        let (item, _, captions) = try install(db)
        let passage = ListeningClip(quoting: captions.cues[1], title: "Train time", note: "Private annotation")
        let draft = try passage.excerptRequest()
        XCTAssertTrue(draft.prompt.contains(captions.cues[1].text) && draft.prompt.contains(passage.span.label))
        XCTAssertFalse(draft.prompt.contains(captions.cues[0].text) || draft.prompt.contains(passage.title) || draft.prompt.contains(passage.note))
        XCTAssertNil(draft.taskID)
        XCTAssertNil(draft.profileID)
        XCTAssertTrue(draft.noteIDs.isEmpty)
        XCTAssertThrowsError(try ListeningClip(title: "Manual", span: ListeningSpan(0)).excerptRequest())
        let later = try item.saving(passage)
        try service.replace(item, with: later)
        XCTAssertThrowsError(try ListeningService(database: second).replace(item, with: later))
        let receipt = try service.createTask(for: passage, in: later, title: "Check the timetable")
        let linked = try second.get(ListeningRecording.self, id: item.id)
        XCTAssertEqual(linked?.clips.first?.taskID, receipt.task.id)
        XCTAssertTrue(receipt.task.notes.isEmpty)
        try service.undo(receipt)
        let tasks = try second.all(WorkItem.self)
        XCTAssertTrue(tasks.isEmpty)
        let next = try service.createTask(for: passage, in: later, title: "Check again")
        var updated = next.task
        updated.title = "Existing work"
        try second.storeTask(updated)
        XCTAssertThrowsError(try service.undo(next))
        let kept = try db.get(WorkItem.self, id: updated.id)
        XCTAssertEqual(kept, updated)
        let research = ResearchService(database: second)
        let id = try research.saveQuestion(title: "When was the first train?", taskID: nil)
        let first = try XCTUnwrap(try second.get(ResearchQuestion.self, id: id))
        try research.saveQuestion(title: "What time?", taskID: nil, replacing: first)
        let current = try XCTUnwrap(try second.get(ListeningRecording.self, id: item.id))
        XCTAssertThrowsError(try service.saveQuote(current.clips[0], in: current, question: first))
        let initialNotes = try db.all(Note.self)
        XCTAssertTrue(initialNotes.isEmpty)
        let question = try XCTUnwrap(try second.get(ResearchQuestion.self, id: id))
        let sourceID = try service.saveQuote(current.clips[0], in: current, question: question)
        let note = try XCTUnwrap(try db.get(Note.self, id: sourceID))
        XCTAssertEqual(note.body, passage.quote)
        XCTAssertFalse(note.body.contains(passage.note))
        let saved = try second.get(ResearchQuestion.self, id: id)
        XCTAssertEqual(saved?.sourceIDs, [sourceID])
        XCTAssertEqual(saved?.highlights.first?.quote, note.body)
        let after = try XCTUnwrap(try second.get(ListeningRecording.self, id: item.id))
        XCTAssertEqual(after.clips[0].sourceID, sourceID)
        XCTAssertThrowsError(try service.saveQuote(after.clips[0], in: after, question: question))
    }

    func testListeningCaptionsConflictDeletionAndPortableRecovery() throws {
        let db = try database()
        let service = ListeningService(database: db)
        let (item, media, captions) = try install(db)
        let quote = ListeningClip(quoting: captions.cues[1], title: "Arrival", note: "Private context")
        let next = try item.saving(quote)
        try service.replace(item, with: next)
        let snapshot = try ArchiveIO.workspace(in: db)
        let bytes = try snapshot.data(sections: [.listening])
        let json = String(decoding: bytes, as: UTF8.self)
        XCTAssertTrue(json.contains("Private context"))
        XCTAssertTrue(json.contains("새벽"))
        let bytesOfAudio = try media.verifiedAudio(for: item)
        let digest = SHA256.hash(data: bytesOfAudio).map { String(format: "%02x", $0) }.joined()
        for secret in [digest, "Did you see", "PrivateFile", db.url.deletingLastPathComponent().path, "peaks", "listeningMedia"] {
            XCTAssertFalse(json.contains(secret))
        }
        let partial = try snapshot.data(sections: [.tasks])
        XCTAssertFalse(String(decoding: partial, as: UTF8.self).contains("Private context"))
        let backup = db.url.deletingLastPathComponent().appendingPathComponent("full.sqlite")
        try db.backup(to: backup)
        let full = try Database(url: backup)
        let recoveredMedia = try full.get(ListeningMedia.self, id: item.id)
        XCTAssertEqual(recoveredMedia, media)
        for format in [ArchiveFormat.json, .sqlite] {
            let destination = try database()
            let preview = try ArchiveIO.preview(format == .json ? bytes : Data(contentsOf: backup), format: format, in: destination)
            try preview.merge()
            let records = try destination.all(ListeningRecording.self)
            let paths = try destination.all(ListeningMedia.self)
            let transcripts = try destination.all(ListeningCaptions.self)
            XCTAssertEqual(records, [next])
            XCTAssertTrue(paths.isEmpty && transcripts.isEmpty)
            let replay = try ArchiveIO.preview(bytes, format: .json, in: destination)
            XCTAssertEqual(replay.additions, 0)
            let (_, relink) = try ListeningMedia.inspect(db.url.deletingLastPathComponent().appendingPathComponent("PrivateFile.wav"), matching: next)
            try ListeningService(database: destination).relink(next, previous: nil, to: relink)
        }
        XCTAssertThrowsError(try service.delete(next, media: media, revision: nil))
        try service.changeCaptions(for: next, revision: captions.revision, to: nil)
        XCTAssertThrowsError(try service.changeCaptions(for: next, revision: captions.revision, to: captions))
        let retained = try db.get(ListeningRecording.self, id: next.id)
        XCTAssertEqual(retained, next)
        let deletion = try service.remove(quote, from: next)
        try service.undo(deletion)
        XCTAssertThrowsError(try service.undo(deletion))
        let restored = try db.get(ListeningRecording.self, id: next.id)
        XCTAssertEqual(restored, next)
        let stale = try next.saving(ListeningClip(quoting: captions.cues[0], title: "Removed cue"))
        XCTAssertThrowsError(try service.replace(next, with: stale))
        try service.delete(next, media: media, revision: nil)
        let removed = try db.all(ListeningRecording.self)
        let removedMedia = try db.all(ListeningMedia.self)
        XCTAssertTrue(removed.isEmpty && removedMedia.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: db.url.deletingLastPathComponent().appendingPathComponent("PrivateFile.wav").path))
    }
}
