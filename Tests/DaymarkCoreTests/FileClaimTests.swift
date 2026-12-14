import XCTest
@testable import DaymarkCore

final class FileClaimTests: XCTestCase {
    private func open() throws -> (FileClaimService, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("test.sqlite")
        return (FileClaimService(database: try Database(url: url)), url)
    }

    private func run(_ service: FileClaimService, _ name: String) throws -> AgentRun {
        try AgentService(database: service.database).beginExternal(title: "Private task", agent: name)
    }

    private func board(_ service: FileClaimService) throws -> FileClaimBoard {
        try XCTUnwrap(service.database.all(FileClaimBoard.self).first)
    }

    private func ask(_ paths: String...) -> FileClaimAction {
        .request(.submit(purpose: "Adjust column widths", paths: paths))
    }

    func testBlockedPlanReservesNothingAndOnlyExplicitRetryGrantsIt() throws {
        let (s, url) = try open()
        let atlas = try FileClaimWorker(run(s, "Atlas"))
        let oak = try FileClaimWorker(run(s, "Oak"))
        let wren = try FileClaimWorker(run(s, "Wren"))
        var b = try s.save(name: "통합 화면")
        b = try s.apply(ask("A", "B"), on: b, to: atlas)
        b = try s.apply(ask("B", "C"), on: b, to: oak)
        XCTAssertEqual(b.slot(oak.id)?.waiting?.paths, ["B", "C"])
        XCTAssertNil(b.slot(oak.id)?.held)
        b = try s.apply(ask("C"), on: b, to: wren)
        XCTAssertEqual(b.slot(wren.id)?.held?.paths, ["C"])
        let reopened = try FileClaimService(database: Database(url: url))
        XCTAssertEqual(try board(reopened), b)
        let runs = try s.database.all(AgentRun.self)
        let blocked = FileClaimIndex(board: b, runs: runs).blocked
        XCTAssertEqual(blocked.map(\.id), [oak.id])
        XCTAssertEqual(blocked.first?.conflicts.map(\.ownerID), [atlas.id, wren.id])
        let previous = b
        b = try reopened.apply(.request(.release), on: b, to: atlas)
        XCTAssertThrowsError(try s.apply(.handoff, on: previous, to: oak))
        XCTAssertThrowsError(try s.apply(.request(.release), on: previous, to: wren))
        XCTAssertNil(b.slot(oak.id)?.held)
        b = try s.apply(.request(.release), on: b, to: wren)
        XCTAssertNil(b.slot(oak.id)?.held)
        XCTAssertEqual(FileClaimIndex(board: b, runs: runs).ready.map(\.id), [oak.id])
        XCTAssertThrowsError(try s.apply(.handoff, on: b, to: oak))
        b = try s.apply(.request(.retry), on: b, to: oak)
        XCTAssertEqual(b.slot(oak.id)?.held?.paths, ["B", "C"])
        XCTAssertNil(b.slot(oak.id)?.waiting)
    }

    func testClientRaceAcrossConnectionsAndStaleReleaseAfterTransfer() async throws {
        let (s, url) = try open()
        let second = try FileClaimService(database: Database(url: url))
        let atlas = try FileClaimWorker(run(s, "Atlas"))
        let oak = try FileClaimWorker(run(s, "Oak"))
        let b = try s.save(name: "Aurora")
        let passA = try s.authorize(on: b, for: atlas)
        let passB = try s.authorize(on: board(s), for: oak)
        let a = try s.client(boardID: b.id, runID: atlas.id, pass: passA)
        let o = try second.client(boardID: b.id, runID: oak.id, pass: passB)
        async let left = s.client(boardID: b.id, runID: atlas.id, pass: passA, revision: a.revision,
                                  request: .submit(purpose: "Private A", paths: ["Panel", "Atlas"]))
        async let right = second.client(boardID: b.id, runID: oak.id, pass: passB, revision: o.revision,
                                       request: .submit(purpose: "Private B", paths: ["Panel", "Oak"]))
        let (l, r) = try await (left, right)
        XCTAssertEqual([l, r].filter { $0.held != nil }.count, 1)
        XCTAssertEqual([l, r].filter { $0.waiting != nil }.count, 1)
        let (from, to, pass, prior, remaining) = l.held != nil
            ? (atlas, oak, passA, l.revision, "Atlas") : (oak, atlas, passB, r.revision, "Oak")
        let before = try board(s)
        let after = try s.apply(.handoff, on: before, to: to)
        XCTAssertEqual(after.slot(from.id)?.held?.paths, [remaining])
        XCTAssertEqual(after.slot(to.id)?.held?.paths, before.slot(to.id)?.waiting?.paths)
        XCTAssertNil(after.slot(to.id)?.waiting)
        XCTAssertThrowsError(try second.client(boardID: b.id, runID: from.id, pass: pass, revision: prior, request: .release))
        XCTAssertThrowsError(try s.apply(.request(.release), on: before, to: from))
        XCTAssertThrowsError(try s.apply(.handoff, on: before, to: to))
        XCTAssertEqual(try board(s), after)
    }

    func testCorrectionsRetainHoldingsUntilEveryFileIsFree() throws {
        let (s, _) = try open()
        let atlas = try FileClaimWorker(run(s, "Atlas"))
        let oak = try FileClaimWorker(run(s, "Oak"))
        var b = try s.save(name: "Board")
        b = try s.apply(ask("A"), on: b, to: atlas)
        b = try s.apply(ask("B"), on: b, to: oak)
        b = try s.apply(ask("A", "C"), on: b, to: oak)
        XCTAssertEqual(b.slot(oak.id)?.held?.paths, ["B"])
        XCTAssertEqual(b.slot(oak.id)?.waiting?.paths, ["A", "C"])
        b = try s.apply(.request(.withdraw), on: b, to: oak)
        XCTAssertEqual(b.slot(oak.id)?.held?.paths, ["B"])
        XCTAssertNil(b.slot(oak.id)?.waiting)
        b = try s.apply(ask("C", "D"), on: b, to: oak)
        XCTAssertEqual(b.slot(oak.id)?.held?.paths, ["C", "D"])
        b = try s.apply(ask("B"), on: b, to: atlas)
        XCTAssertEqual(b.slot(atlas.id)?.held?.paths, ["B"])
    }

    func testLiteralRelativePathsOnly() throws {
        let valid = ["Sources/App, Next.swift", "제품/[page]/.config", "읽기 전용/테스트.swift"]
        let lines = FileClaimPlan.lines(valid.joined(separator: "\r\n") + "\r\n")
        XCTAssertEqual(lines, valid)
        XCTAssertEqual(try FileClaimPlan(purpose: "수정", paths: lines).paths, valid)
        for value in ["", ".", "..", "/", "/a", "a//b", "a/./b", "../A", "a/../b", "a/", "C:\\Title", "a:b",
                      "a\\b", "a/\u{202e}b", "a/\u{200b}b", "a/\nb", "./a", "a\tb", "＊.swift", "~/.zshrc",
                      "*/b", "file?", "a /b", " b.swift", "b.swift ", "．．/a", "dir／name",
                      String(repeating: "X", count: 513)] {
            XCTAssertThrowsError(try FileClaimPlan(purpose: "Fix", paths: [value]), value)
        }
        for paths in [[], ["a", "a"], ["a", "A"], ["a", "A/b"], ["src/a", "Src"], ["A", "", "B"],
                      (1...65).map({ "file\($0)" })] {
            XCTAssertThrowsError(try FileClaimPlan(purpose: "Fix", paths: paths))
        }
        XCTAssertThrowsError(try FileClaimPlan(purpose: "multi\nline", paths: ["a"]))
        XCTAssertThrowsError(try FileClaimPlan(purpose: " ", paths: ["a"]))
    }

    func testDifferentSpellingAndFileFolderConflictsRequireCorrection() throws {
        let (s, _) = try open()
        let atlas = try run(s, "Atlas")
        let oak = try run(s, "Oak")
        let original = "소스/안녕.swift"
        let decomposition = original.decomposedStringWithCanonicalMapping
        var b = try s.save(name: "Daymark")
        XCTAssertThrowsError(try s.save(name: "ＤayMark"))
        b = try s.apply(ask(original, "Dir/File.swift", "Settings"), on: b, to: FileClaimWorker(atlas))
        b = try s.apply(ask(decomposition, "DIR/file.swift", "Settings/value"), on: b, to: FileClaimWorker(oak))
        let index = FileClaimIndex(board: try board(s), runs: [atlas, oak])
        let entry = try XCTUnwrap(index.entry(oak.id))
        XCTAssertEqual(entry.conflicts.map(\.reason), [.spelling, .spelling, .structure])
        XCTAssertTrue(entry.conflicts[0].requested.utf8.elementsEqual(decomposition.utf8))
        XCTAssertTrue(entry.conflicts[0].held.utf8.elementsEqual(original.utf8))
        XCTAssertFalse(entry.mayTransfer)
        let prior = try XCTUnwrap(entry.slot.waiting)
        let corrected = try index.usingOwnerSpellings(prior, for: oak.id)
        XCTAssertNotEqual(prior, corrected)
        XCTAssertTrue(corrected.paths[0].utf8.elementsEqual(original.utf8))
        XCTAssertEqual(corrected.paths[1], "Dir/File.swift")
        XCTAssertEqual(corrected.paths[2], "Settings/value")
        XCTAssertEqual(index.conflicts(corrected, for: oak.id).map(\.reason), [.exact, .exact, .structure])
        XCTAssertEqual(try board(s), b)
        XCTAssertThrowsError(try s.apply(.handoff, on: b, to: FileClaimWorker(oak)))
        b = try s.apply(ask("Dir"), on: b, to: FileClaimWorker(oak))
        XCTAssertNil(b.slot(oak.id)?.held)
        b = try s.apply(ask(original), on: b, to: FileClaimWorker(oak))
        b = try s.apply(.handoff, on: b, to: FileClaimWorker(oak))
        XCTAssertEqual(b.slot(oak.id)?.held?.paths, [original])
    }

    func testStaleEndedAndMissingWorkersNeverReleasePathsAutomatically() throws {
        let (s, _) = try open()
        var atlas = try run(s, "Atlas")
        let worker = FileClaimWorker(atlas)
        let oak = try run(s, "Oak")
        let start = Date(timeIntervalSince1970: 1_730_607_000)
        let later = start.addingTimeInterval(43_200)
        var b = try s.save(name: "Aurora", sharesCounts: true)
        let pass = try s.authorize(on: b, for: worker)
        b = try s.apply(ask("A"), on: board(s), to: worker, now: start)
        XCTAssertEqual(try s.sharedCounts(now: later.addingTimeInterval(-1)).review, 0)
        XCTAssertEqual(try s.sharedCounts(now: later).review, 1)
        b = try s.apply(.confirm, on: b, to: worker, now: later)
        XCTAssertEqual(try s.sharedCounts(now: later).review, 0)
        atlas.status = .completed
        try s.database.save(atlas)
        XCTAssertThrowsError(try s.client(boardID: b.id, runID: atlas.id, pass: pass))
        XCTAssertThrowsError(try s.apply(.confirm, on: b, to: worker))
        XCTAssertEqual(try s.sharedCounts(now: later).review, 1)
        try s.database.delete(AgentRun.self, id: atlas.id)
        b = try s.apply(ask("A"), on: b, to: FileClaimWorker(oak))
        XCTAssertNil(b.slot(oak.id)?.held)
        XCTAssertEqual(FileClaimIndex(board: b, runs: [oak]).entry(atlas.id)?.review, "Run removed")
        b = try s.apply(.removeWorker, on: b, to: worker)
        XCTAssertNil(b.slot(atlas.id))
        XCTAssertEqual(try s.sharedCounts().ready, 1)
        XCTAssertEqual(try s.sharedCounts().owners, 0)
    }

    func testAccessIsBoundToOneBoardAndRunRevocableAndNeverSharedByDefault() throws {
        let (s, _) = try open()
        let atlas = try run(s, "Atlas")
        let worker = FileClaimWorker(atlas)
        let oak = try run(s, "Oak")
        var b = try s.save(name: "Aurora")
        let pass = try s.authorize(on: b, for: worker)
        XCTAssertThrowsError(try s.authorize(on: b, for: worker))
        let current = try s.client(boardID: b.id, runID: atlas.id, pass: pass)
        XCTAssertThrowsError(try s.client(boardID: b.id, runID: atlas.id, pass: ""))
        XCTAssertThrowsError(try s.client(boardID: b.id, runID: oak.id, pass: pass))
        XCTAssertThrowsError(try s.client(boardID: UUID(), runID: atlas.id, pass: pass))
        XCTAssertThrowsError(try s.client(boardID: b.id, runID: atlas.id, pass: pass,
                                          request: .submit(purpose: "Guard stale", paths: ["A"])))
        _ = try s.client(boardID: b.id, runID: atlas.id, pass: pass, revision: current.revision,
                         request: .submit(purpose: "Fix", paths: ["A"]))
        XCTAssertEqual(try s.sharedCounts().repositories, 0)
        XCTAssertEqual(try s.sharedCounts().files, 0)
        b = try board(s)
        XCTAssertFalse(String(decoding: try Database.encoder().encode(b), as: UTF8.self).contains(pass))
        XCTAssertThrowsError(try s.delete(b))
        XCTAssertThrowsError(try s.save(b, name: "Another repository"))
        b = try s.save(b, name: b.name, sharesCounts: true)
        XCTAssertEqual(try s.sharedCounts().files, 1)
        let replacement = try s.authorize(on: b, for: worker)
        XCTAssertNotEqual(pass, replacement)
        XCTAssertThrowsError(try s.client(boardID: b.id, runID: atlas.id, pass: pass))
        b = try s.apply(.revoke, on: board(s), to: worker)
        XCTAssertThrowsError(try s.client(boardID: b.id, runID: atlas.id, pass: replacement))
        XCTAssertEqual(b.slot(atlas.id)?.held?.paths, ["A"])
        b = try s.apply(.request(.release), on: b, to: worker)
        try s.delete(b)
        XCTAssertThrowsError(try s.apply(ask("A"), on: b, to: worker))
        XCTAssertEqual(try s.sharedCounts().repositories, 0)
    }


    func testOnlyActiveExternalRunWithTheOriginalIdentityCanUseItsPass() throws {
        let (s, _) = try open()
        var b = try s.save(name: "Onyx")
        var local = AgentRun(title: "Task", agent: "Codex", provider: .codex)
        local.status = .running
        try s.database.save(local)
        XCTAssertThrowsError(try s.authorize(on: b, for: FileClaimWorker(local)))
        local.diaryAssist = true
        try s.database.save(local)
        XCTAssertThrowsError(try s.apply(ask("A"), on: b, to: FileClaimWorker(local)))
        let original = try run(s, "Atlas")
        let worker = FileClaimWorker(original)
        let pass = try s.authorize(on: b, for: worker)
        b = try s.apply(ask("A"), on: board(s), to: worker)
        for n in 0..<4 {
            var changed = original
            switch n {
            case 0: changed.createdAt.addTimeInterval(1)
            case 1: changed.provider = .codex
            case 2: changed.taskID = UUID()
            default: changed.maskedDraft = true
            }
            try s.database.save(changed)
            XCTAssertThrowsError(try s.client(boardID: b.id, runID: original.id, pass: pass))
            XCTAssertThrowsError(try s.apply(ask("B"), on: b, to: FileClaimWorker(changed)))
            XCTAssertEqual(FileClaimIndex(board: b, runs: [changed]).review.map(\.id), [original.id])
            XCTAssertEqual(try board(s).slot(original.id)?.held?.paths, ["A"])
        }
    }

    func testConflictsConsiderWholeComponentsAndAllDescendants() throws {
        let (s, _) = try open()
        let a = try run(s, "One")
        let b = try run(s, "Two")
        let c = try run(s, "Three")
        var scope = try s.save(name: "Shared")
        scope = try s.apply(ask("Settings/First", "setting", "settings!"), on: scope, to: FileClaimWorker(a))
        scope = try s.apply(ask("Settings/Second", "SettingsBeta", "Settings.ini"), on: scope, to: FileClaimWorker(b))
        scope = try s.apply(ask("settings"), on: scope, to: FileClaimWorker(c))
        let index = FileClaimIndex(board: scope, runs: [a, b, c])
        XCTAssertEqual(index.blocked.first?.conflicts.map(\.held), ["Settings/First", "Settings/Second"])
        XCTAssertThrowsError(try s.apply(.handoff, on: scope, to: FileClaimWorker(c)))
        scope = try s.apply(ask("Settings/Third"), on: scope, to: FileClaimWorker(c))
        XCTAssertEqual(scope.slot(c.id)?.held?.paths, ["Settings/Third"])
        XCTAssertEqual(FileClaimIndex(board: scope, runs: [a,b,c]).files, 7)
    }

    func testConfirmingAHoldingDoesNotRefreshAnOldWaitingRequest() throws {
        let (s, _) = try open()
        let a = try run(s, "One")
        let b = try run(s, "Two")
        let instant = Date(timeIntervalSince1970: 1_791_234_567)
        let next = instant.addingTimeInterval(48_000)
        var scope = try s.save(name: "Shared")
        scope = try s.apply(ask("A"), on: scope, to: FileClaimWorker(a), now: instant)
        scope = try s.apply(ask("B"), on: scope, to: FileClaimWorker(b), now: instant)
        scope = try s.apply(ask("A"), on: scope, to: FileClaimWorker(b), now: instant)
        scope = try s.apply(.confirm, on: scope, to: FileClaimWorker(b), now: next)
        let index = FileClaimIndex(board: scope, runs: [a, b], now: next)
        XCTAssertEqual(index.entry(b.id)?.review, "Waiting over 12 hours")
        XCTAssertEqual(index.entry(b.id)?.slot.held?.confirmedAt, next)
        XCTAssertEqual(index.entry(b.id)?.slot.waiting?.confirmedAt, instant)
    }

    func testFullBackupIncludesBoardAndPortableRecoveryOmitsIt() throws {
        let (s, url) = try open()
        let task = WorkItem(title: "A portable task")
        try s.database.storeTask(task)
        let worker = try FileClaimWorker(run(s, "Worker"))
        var b = try s.save(name: "Private repository")
        let secret = try s.authorize(on: b, for: worker)
        b = try s.apply(ask("Private.swift"), on: board(s), to: worker)
        let workspace = try ArchiveIO.workspace(in: s.database).data()
        let json = String(decoding: workspace, as: UTF8.self)
        XCTAssertFalse(json.contains(b.name))
        XCTAssertFalse(json.contains("Private.swift"))
        XCTAssertFalse(json.contains(secret))
        let file = url.deletingLastPathComponent().appendingPathComponent("archive.sqlite")
        _ = try BackupFiles.save(from: s.database, to: file)
        let bytes = try Data(contentsOf: file)
        XCTAssertNil(bytes.range(of: Data(secret.utf8)))
        let (target, _) = try open()
        try ArchiveIO.preview(bytes, format: .sqlite, in: target.database).merge()
        XCTAssertEqual(try target.database.get(WorkItem.self, id: task.id)?.title, task.title)
        XCTAssertNil(try target.database.get(FileClaimBoard.self, id: b.id))
        let full = try Database(url: file)
        XCTAssertEqual(try full.get(FileClaimBoard.self, id: b.id), b)
    }

    func testDisabledModulesBlockAccessAndPreserveClaims() throws {
        struct Prefs: Record {
            static let kind = "preferences"
            var id = UUID()
            var disabled: Set<String>
            init(_ names: Set<String>) { disabled = names }
        }
        let (s, _) = try open()
        let worker = try FileClaimWorker(run(s, "Atlas"))
        let b = try s.save(name: "Aurora", sharesCounts: true)
        let pass = try s.authorize(on: b, for: worker)
        let snapshot = try s.apply(ask("A"), on: board(s), to: worker)
        var prefs = Prefs(["agents"])
        for name in ["agents", "claims"] {
            prefs.disabled = [name]
            try s.database.save(prefs)
            XCTAssertThrowsError(try s.sharedCounts())
            XCTAssertThrowsError(try s.apply(.removeWorker, on: snapshot, to: worker))
            XCTAssertThrowsError(try s.client(boardID: b.id, runID: worker.id, pass: pass))
            XCTAssertThrowsError(try s.save(name: "Other"))
        }
        prefs.disabled = []
        try s.database.save(prefs)
        XCTAssertEqual(try s.client(boardID: b.id, runID: worker.id, pass: pass).held?.paths, ["A"])
    }
}
