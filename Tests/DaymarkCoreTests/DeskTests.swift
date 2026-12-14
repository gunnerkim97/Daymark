import XCTest
@testable import DaymarkCore

final class DeskTests: XCTestCase {
    private func location() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testDeskURLsAllowOnlyExplicitWebLinksWithoutSignInFields() throws {
        for unsafe in ["file:///tmp/doc", "javascript:alert(1)", "mailto:test@example.com", "daymark://today", "http:/",
                       "https://", "https://person@site.test/path", "http://site.test/a\nb", "https://a.test\\b", "a.test"] {
            XCTAssertThrowsError(try DeskResource(website: unsafe))
        }
        let entry = try DeskResource(website: "https://example.org/notes?lang=ko#part")
        XCTAssertEqual(entry.review().status, .ready)
        XCTAssertEqual(try entry.review().checked().host, "example.org")
        XCTAssertEqual(entry.title, "example.org")
    }

    func testDeskFileChangeReplacementAndRemoval() throws {
        let folder = try location()
        let file = folder.appendingPathComponent("회의록.txt")
        try Data("Notes".utf8).write(to: file)
        let entry = try DeskResource(file: file)
        let first = entry.review()
        XCTAssertEqual(first.status, .ready)
        XCTAssertEqual(try first.checked().path, file.standardizedFileURL.path)
        try Data("Added meeting summary".utf8).write(to: file)
        XCTAssertThrowsError(try first.checked())
        let edited = entry.review()
        XCTAssertEqual(edited.status, .edited)
        XCTAssertEqual(try edited.checked().lastPathComponent, "회의록.txt")
        let other = folder.appendingPathComponent("temporary.txt")
        try Data("Replacement".utf8).write(to: other)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: other, to: file)
        XCTAssertThrowsError(try edited.checked())
        XCTAssertFalse(entry.review().available)
        XCTAssertEqual(entry.review().status, .replaced)
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(entry.review().status, .missing)
    }

    func testDeskRejectsShortcutsProgramsAndExecutableDocuments() throws {
        let folder = try location()
        let doc = folder.appendingPathComponent("record.txt")
        try Data("File".utf8).write(to: doc)
        XCTAssertEqual(try DeskResource(file: folder).kind, .folder)
        let alias = folder.appendingPathComponent("alias.txt")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: doc)
        XCTAssertThrowsError(try DeskResource(file: alias))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: doc.path)
        XCTAssertThrowsError(try DeskResource(file: doc))
        for name in ["document.command","archive.app","notes.scpt","preview.html","site.webloc","tool.workflow"] {
            let item = folder.appendingPathComponent(name)
            try Data("fixture".utf8).write(to: item)
            XCTAssertThrowsError(try DeskResource(file: item))
        }
    }

    func testDeskRechecksSelectedRowsAndDatabaseSnapshotTogether() throws {
        let folder = try location()
        let db = try Database(url: folder.appendingPathComponent("desk.sqlite"))
        let service = DeskService(database: db)
        let file = folder.appendingPathComponent("Working draft.md")
        try Data("hello".utf8).write(to: file)
        let a = try DeskResource(file: file)
        let b = try DeskResource(website: "https://example.com")
        let set = WorkDesk(title: "Edit", resources: [a,b])
        XCTAssertThrowsError(try WorkDesk(title: "Nothing").validate())
        XCTAssertThrowsError(try WorkDesk(title: "Duplicates", resources: [b,b]).validate())
        try service.replace(nil, with: set)
        let rows = set.resources.map { $0.review() }
        XCTAssertEqual(try service.check(set, reviewed: rows, selected: [a.id,b.id]).map(\.id), [a.id,b.id])
        XCTAssertThrowsError(try service.check(set, reviewed: rows, selected: [UUID()]))
        try FileManager.default.removeItem(at: file)
        XCTAssertThrowsError(try service.check(set, reviewed: rows, selected: [a.id,b.id]))
        XCTAssertEqual(try service.check(set, reviewed: rows, selected: [b.id]).map(\.id), [b.id])
        try DeskService(database: Database(url: db.url)).replace(set, with: set.opened())
        XCTAssertThrowsError(try service.check(set, reviewed: rows, selected: [b.id]))
        XCTAssertThrowsError(try service.replace(set, with: nil))
    }
}
