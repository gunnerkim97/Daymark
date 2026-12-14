import XCTest
@testable import DaymarkCore

final class WorkspaceSearchFastTests: XCTestCase {
    func testByteScannerAndUnicodeFallbackReturnFoundationRanges() {
        let values = [
            "Discuss “image quality” and testing…", "대학—계획", "‘’", "–—‒‐‑", "…", "…...",
            "편집자와 원고 검토 / Proof 31", "一丁人 龘\u{9fff} \(String(repeating: "z", count: 140))",
            "가각 한국어 힣", "각각 학교 학생", "각각", "日曜日", "Full ＷＩＤＴＨ", "L'été à Paris",
            "Gödel, Escher, Bach", "ﬁrst", "İstanbul", "Cafe\u{301}teria", "CAFÉ", "ß", "K",
            "🙂🙃🙂", "👩🏽‍💻", "🚀é🚀", "한글…문서", "\r\n", "東京大学", "紙", "Σ ς", "مرحبا",
            "🖼️ 행사 photo #사진", "aaaab", " Ｋ k ", String(repeating: "문서", count: 80)
        ]
        let terms = [
            "…", "...", "—", "-", "“", "”", "‘", "’", "proof", "검토", "30", "Z", "一", "\u{9fff}", "가", "힣", "각", "각", "요일",
            "width", "ete", "godel", "first", "istanbul", "cafe", "fé", "ss", "K", "🙂", "👩",
            "문서", "photo", "사진", "東京", "大学", "紙", "σ", "مرحبا", "aab", "공급자",
            String(repeating: "z", count: 65), "\n"
        ]
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        for term in terms {
            let plain = WorkspaceSearchToken(term)
            let tag = WorkspaceSearchToken("#" + term)
            for value in values {
                XCTAssertEqual(plain.match(value), value.range(of: term, options: options))
                XCTAssertEqual(tag.match(value), value.range(of: term, options: options.union(.anchored)))
            }
        }
    }

    func testInteractiveMatchesStayStableAcrossPartitionsAndRecordKinds() async {
        var projects = [Project]()
        for n in 0..<12 {
            var project = Project(name: "café \(n)")
            project.milestones = [RoadmapMilestone(title: "Cafe \(n)", day: Date())]
            projects.append(project)
        }
        var tasks = [WorkItem]()
        var notes = [Note]()
        var runs = [AgentRun]()
        for n in 0..<7_000 {
            var task = WorkItem(title: n % 2 == 0 ? "전시 사진 \(n)" : "Cafe \(n)")
            task.projectID = projects[n % projects.count].id
            task.tags = ["편집", "tag\(n % 13)"]
            if n % 6 == 4 { task.completedAt = Date() }
            tasks.append(task)
            if n % 2 == 0 {
                var note = Note(title: "사진", body: "ＣＡＦＥ 자료 \(n)")
                note.tags = task.tags
                notes.append(note)
            }
            if n % 3 == 0 {
                var run = AgentRun(title: "사진", agent: "Cafe", provider: .omlx)
                run.summary = "기록 \(n)"
                runs.append(run)
            }
        }
        let source = WorkspaceSearch(tasks: tasks, notes: notes, projects: projects, runs: runs)
        for term in ["Cafe", "사진", "자료 #편", "기록", "#tag1", "Cafe 6999", "NoMatch", ""] {
            let expected = source.matches(term, limit: 200)
            let concurrent = await source.matching(term, limit: 200)
            XCTAssertEqual(concurrent, expected)
        }
        let equalScore = await source.matching("사진", only: .note, limit: 500)
        XCTAssertEqual(equalScore.map(\.id), Array(notes.prefix(200)).map(\.id))
        let short = await source.matching("사진", limit: -5)
        XCTAssertTrue(short.isEmpty)
    }

    func testDisabledKindsAreRemovedBeforeRanking() async {
        var project = Project(name: "Paper")
        project.milestones = (0..<40).map { _ in RoadmapMilestone(title: "Paper", day: Date()) }
        var task = WorkItem(title: "Review the proof")
        task.projectID = project.id
        let hidden: Set<WorkspaceSearch.Kind> = [.project, .milestone]
        let source = WorkspaceSearch(tasks: [task], projects: [project])
        XCTAssertTrue(source.matches("Paper", limit: 1).first?.kind == .project)
        XCTAssertEqual(source.matches("Paper", limit: 1, excluding: hidden).first?.id, task.id)
        let unavailable = await source.matching("Paper", only: .project, excluding: hidden)
        XCTAssertTrue(unavailable.isEmpty)
    }

    func testCancelledWorkerDoesNotDeliverPartialResults() async {
        let source = WorkspaceSearch(tasks: (0..<7_000).map { WorkItem(title: "Proof \($0)") })
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await source.matching("Proof")
        }
        let answer = await task.value
        XCTAssertTrue(answer.isEmpty)
    }

    func testFreshSnapshotPicksUpExternalAddEditAndRemoval() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try Database(url: root.appendingPathComponent("search.sqlite"))
        let writer = try Database(url: store.url)
        var before = Note(title: "선택", body: "Review the cover")
        try store.save(before)
        let first = try store.snapshot(Note.self)
        let firstResult = await WorkspaceSearch(notes: first.items).matching("cover")
        XCTAssertEqual(firstResult.map(\.id), [before.id])
        before.body = "Review the binding"
        try writer.save(before)
        let later = Note(title: "Cover")
        try writer.save(later)
        let revised = try store.snapshot(Note.self, updating: first)
        let lookup = WorkspaceSearch(notes: revised.items)
        let fresh = await lookup.matching("cover")
        XCTAssertEqual(fresh.map(\.id), [later.id])
        XCTAssertEqual(lookup.matches("binding").first?.id, before.id)
        try writer.delete(Note.self, id: later.id)
        let removed = try store.snapshot(Note.self, updating: revised)
        XCTAssertTrue(WorkspaceSearch(notes: removed.items).matches("cover").isEmpty)
    }
}
