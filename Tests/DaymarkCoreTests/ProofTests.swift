import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import DaymarkCore

final class ProofTests: XCTestCase {
    private func database() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("copy.sqlite"))
    }

    private func bitmap(_ size: Int = 50, value: CGFloat = 0.4) throws -> CGImage {
        let canvas = try XCTUnwrap(CGContext(data: nil, width: size * 2, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.setFillColor(gray: value, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: size * 2, height: size))
        return try XCTUnwrap(canvas.makeImage())
    }

    private func sample() throws -> (VisualProof, ProofImage) {
        let copy = try ProofRaster(bitmap: bitmap())
        let proof = VisualProof(title: "Check spacing", locale: "ko-KR", appearance: .dark, original: copy.version(name: "Baseline", scale: 1))
        let issue = VisualProof.Issue(title: "Clipped", expected: "Keep full text", version: proof.current.id,
                                      region: .init(x: 80, y: 44, width: 20, height: 6))
        return (try proof.adding(issue), copy.image)
    }

    func testOrientedWorkingCopyStripsFileMetadataAndCanSurviveDeletingInput() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("jpeg")
        defer { try? FileManager.default.removeItem(at: file) }
        let data = NSMutableData()
        let stream = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        let meta: [CFString: Any] = [kCGImagePropertyOrientation: 6, kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "Private name"]]
        CGImageDestinationAddImage(stream, try bitmap(), meta as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(stream))
        try data.write(to: file)
        let prepared = try ProofRaster(file: file)
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(prepared.width, 50)
        XCTAssertEqual(prepared.height, 100)
        let copy = try ProofRaster(data: prepared.image.png)
        XCTAssertEqual(copy.image.fingerprint, prepared.image.fingerprint)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(prepared.image.png as CFData, nil))
        let metadata = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil))
        XCTAssertFalse(String(describing: metadata).contains("Private name"))
        XCTAssertThrowsError(try ProofRaster(data: Data()))
        XCTAssertThrowsError(try ProofRaster(data: Data("plain text".utf8)))
    }

    func testReversedDragClipsToDisplayAndIncludesLastPixel() throws {
        let bounds = CGRect(x: 50, y: 25, width: 100, height: 50)
        let pixel = ProofRegion.drawing(from: CGPoint(x: 300, y: 100), to: CGPoint(x: 149.5, y: 74.5),
                                        display: bounds, width: 200, height: 100)
        XCTAssertEqual(pixel, .init(x: 199, y: 99, width: 1, height: 1))
        XCTAssertEqual(pixel?.frame(in: bounds, pixelWidth: 200, pixelHeight: 100), CGRect(x: 149.5, y: 74.5, width: 0.5, height: 0.5))
        XCTAssertEqual(pixel?.scaled(from: 2, to: 1), .init(x: 99, y: 49, width: 1, height: 1))
        XCTAssertNil(ProofRegion.drawing(from: .zero, to: .zero, display: bounds, width: 60, height: 40))
        XCTAssertFalse(ProofRegion(x: 1, y: 1, width: Int.max, height: Int.max).fits(width: 100, height: 100))
        XCTAssertFalse(ProofRegion(x: Int.min, y: 1, width: 1, height: 1).fits(width: 100, height: 100))
    }

    func testLocaleAppearanceAndScaleMatterAndRevisionCannotAutomaticallyPass() throws {
        let (proof, image) = try sample()
        let originalIssue = proof.issues[0]
        let first = try proof.reviewing(originalIssue.id, verdict: .accepted, note: "")
        let raster = try ProofRaster(bitmap: bitmap(100, value: 0.9))
        let two = raster.version(name: "Second", scale: 2)
        XCTAssertThrowsError(try first.revising(two, locale: "en", appearance: .dark))
        XCTAssertThrowsError(try first.revising(two, locale: "ko-KR", appearance: .light))
        XCTAssertThrowsError(try first.revising(raster.version(name: "Large", scale: 1), locale: "ko-KR", appearance: .dark))
        XCTAssertThrowsError(try first.revising(proof.current, locale: "ko-KR", appearance: .dark))
        XCTAssertThrowsError(try image.decode(against: two))
        let second = try first.revising(two, locale: "ko-KR", appearance: .dark)
        XCTAssertEqual(second.count(.accepted), 0)
        XCTAssertEqual(second.count(.check), 1)
        XCTAssertEqual(second.region(for: originalIssue, on: second.current), .init(x: 160, y: 88, width: 40, height: 12))
        let accepted = try second.reviewing(originalIssue.id, verdict: .accepted, note: "Fits")
        let region = ProofRegion(x: 151, y: 65, width: 44, height: 30)
        let moved = try accepted.moving(originalIssue.id, to: region)
        XCTAssertEqual(moved.region(for: moved.issues[0], on: first.current), originalIssue.region)
        XCTAssertEqual(moved.region(for: moved.issues[0], on: second.current), region)
        XCTAssertEqual(moved.count(.check), 1)
        let final = try moved.reviewing(originalIssue.id, verdict: .unresolved, note: "Check the moved button too")
        XCTAssertEqual(final.count(.open), 1)
        XCTAssertEqual(final.issues[0].history.map(\.verdict), [.accepted, .accepted, .unresolved])
    }

    func testSharedProofTransactionsUndoAndDeletionKeepTasks() throws {
        let (proof, image) = try sample()
        let db = try database()
        let service = ProofService(database: db)
        let other = ProofService(database: try Database(url: db.url))
        let task = WorkItem(title: "Existing task")
        let linked = try proof.linking(proof.issues[0].id, to: task.id)
        XCTAssertThrowsError(try service.replace(nil, with: linked, image: image))
        XCTAssertNil(try db.get(ProofImage.self, id: image.id))
        try db.storeTask(task)
        try service.replace(nil, with: linked, image: image)
        XCTAssertEqual(try service.image(for: proof.current).width, 100)
        let revised = try ProofRaster(bitmap: bitmap(value: 0.7))
        let next = try linked.revising(revised.version(name: "New", scale: 1), locale: "ko-KR", appearance: .dark)
        try other.replace(linked, with: next, image: revised.image)
        XCTAssertThrowsError(try service.replace(linked, with: nil))
        XCTAssertEqual(try db.all(ProofImage.self).count, 2)
        try service.replace(next, with: linked)
        XCTAssertEqual(try db.all(ProofImage.self).map(\.id), [image.id])
        try service.replace(linked, with: nil)
        XCTAssertEqual(try db.all(ProofImage.self).count, 0)
        XCTAssertNotNil(try db.get(WorkItem.self, id: task.id))
    }

    func testReviewBriefProjectsSelectedOpenIssuesOnly() throws {
        let (initial, image) = try sample()
        let pin = initial.issues[0]
        let another = VisualProof.Issue(title: "Private other issue", expected: "private", version: initial.current.id, region: pin.region)
        let proof = try initial.adding(another).reviewing(pin.id, verdict: .unresolved, note: "Private verdict")
        let text = try ProofBrief(proof, selected: [pin.id], includeGuidance: false).prompt()
        XCTAssertFalse(text.contains("Private"))
        XCTAssertFalse(text.contains(pin.expected))
        XCTAssertFalse(text.contains(image.png.base64EncodedString()))
        XCTAssertTrue(text.contains(pin.id.uuidString))
        XCTAssertTrue(text.contains(proof.current.hash))
        XCTAssertTrue(try ProofBrief(proof, selected: [pin.id], includeGuidance: true).prompt().contains(pin.expected))
        let accepted = try proof.reviewing(pin.id, verdict: .accepted, note: "")
        XCTAssertThrowsError(try ProofBrief(accepted, selected: [pin.id], includeGuidance: true))
        XCTAssertThrowsError(try ProofBrief(accepted, selected: [], includeGuidance: true))
    }

    func testTaskCreationAndUndoRejectChangedOrNewlyLinkedWork() throws {
        let (proof, image) = try sample()
        let db = try database()
        let service = ProofService(database: db)
        try service.replace(nil, with: proof, image: image)
        let receipt = try service.createTask(for: proof.issues[0].id, on: proof, title: "Check date")
        let linked = try XCTUnwrap(db.get(VisualProof.self, id: proof.id))
        XCTAssertEqual(linked.issues[0].taskID, receipt.task.id)
        XCTAssertEqual(receipt.task.notes, proof.issues[0].expected)
        XCTAssertThrowsError(try service.createTask(for: proof.issues[0].id, on: proof, title: "Duplicate"))
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
        var edited = receipt.task
        edited.title = "A change"
        try db.storeTask(edited)
        XCTAssertThrowsError(try service.undo(receipt))
        try db.storeTask(receipt.task)
        var other = WorkItem(title: "Next job")
        other.waitsFor = [edited.id]
        try db.storeTask(other)
        XCTAssertThrowsError(try service.undo(receipt))
        XCTAssertEqual(try db.get(VisualProof.self, id: proof.id), linked)
        try db.delete(WorkItem.self, id: other.id)
        try service.undo(receipt)
        XCTAssertEqual(try db.get(VisualProof.self, id: proof.id), proof)
        XCTAssertNil(try db.get(WorkItem.self, id: edited.id))
    }
}
