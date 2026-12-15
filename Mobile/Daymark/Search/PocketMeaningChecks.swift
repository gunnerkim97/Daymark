#if DEBUG
import Foundation

/// These checks inject tiny vectors. They never require device language assets.
enum PocketMeaningChecks {
    private static func require(_ value: Bool, _ label: String) throws {
        if !value { throw DaymarkError("Meaning search failed: " + label) }
    }

    static func run(passed: (String) -> Void) throws {
        let linked = WorkItem(title: "Check equipment")
        var direct = Note(title: "North bank walk", body: "Adjust lens")
        direct.taskID = linked.id
        var related = WorkItem(title: "Digitize photographs")
        let korean = Note(title: "한글 교정", body: "문서 수정")
        var hidden = WorkItem(title: "secret-marker")
        hidden.tags = ["#PRIVATE"]
        var privateNote = Note(title: "안녕", body: "secret-marker")
        privateNote.tags = ["비공개"]
        let project = Project(name: "Check water")
        func snapshot() throws -> PocketConnections {
            try PocketConnections(.init(tasks: [linked, related, hidden], projects: [project],
                                        notes: [direct, korean, privateNote]))
        }
        let graph = try snapshot()
        let existing = try graph.search("lens", kind: nil)
        try require(existing.direct.map(\.id) == [.init(.note, direct.id)]
                    && existing.linked.map(\.id) == [.init(.task, linked.id)], "exact and saved routes")
        var index = PocketMeaningIndex()
        var calls = [String]()
        func vector(_ text: String, _ language: PocketMeaningIndex.Language) -> [Double] {
            calls.append(text)
            return text.contains("water") ? [0, 1] : [1, 0]
        }
        let result = try index.search("lens", in: graph, kind: nil, excluding: existing, vector: vector)
        try require(result.status == .ready(.english, 4) && result.matches.map(\.id) == [.init(.task, related.id)],
                    "English suggestions exclude text and saved links")
        try require(!calls.contains { $0.contains("secret-marker") || $0.contains("한글") }, "visible fields and model")
        _ = try index.search("camera", in: graph, kind: nil, excluding: .init(), vector: vector)
        try require(calls.count == 6 && calls.last == "camera", "only document vectors cached")
        let other = try index.search("문장", in: graph, kind: .note, excluding: .init(), vector: vector)
        try require(other.status == .ready(.korean, 1) && other.matches.map(\.id) == [.init(.note, korean.id)],
                    "Korean model and notes filter")
        let scoped = try index.search("camera", in: graph, kind: .task, excluding: existing, vector: vector)
        try require(scoped.matches.map(\.id) == [.init(.task, related.id)], "task filter")
        related.tags = ["#no-memory"]
        let changed = try index.search("camera", in: snapshot(), kind: .task, excluding: existing, vector: vector)
        try require(changed.status == .noExcerpts(.english) && changed.matches.isEmpty, "privacy change")
        try require(try graph.keyboardRepair("ㅣ둔", kind: .note)?.result == "lens", "English layout")
        try require(try graph.keyboardRepair("gksrmf", kind: .note)?.result == "한글", "Korean layout")
        try require(try graph.keyboardRepair("dkssud", kind: nil) == nil, "private repairs")
        passed("Meaning suggestions, saved routes, English and Korean filters, privacy and keyboard repairs")

        for (query, expected) in [("日本語", PocketMeaningIndex.Status.unsupported), ("#photo", .tag),
                                  ("a", .short), (String(repeating: "a", count: 241), .long)] {
            let skipped = try index.search(query, in: graph, kind: nil, excluding: .init()) { _, _ in
                throw CancellationError()
            }
            try require(skipped.status == expected, "skips unsupported queries before inference")
        }
        let missing = try index.search("camera", in: graph, kind: nil, excluding: .init()) { _, _ in
            throw PocketMeaningIndex.Problem.assets
        }
        try require(missing.status == .missing(.english) && missing.matches.isEmpty, "unavailable model")
        for invalid in [[0.0, 0], [Double.nan], [Double.infinity], []] {
            let failed = try index.search("camera", in: graph, kind: nil, excluding: .init()) { _, _ in invalid }
            try require(failed.status == .failed && failed.matches.isEmpty, "invalid vectors")
        }
        do {
            _ = try index.search("camera", in: graph, kind: nil, excluding: .init()) { _, _ in
                throw CancellationError()
            }
            throw DaymarkError("Meaning search swallowed cancellation")
        } catch is CancellationError { }
        passed("Meaning unsupported scripts, missing assets, unusable vectors and cancellation")

        let tasks = (0..<45).map { i -> WorkItem in
            var task = WorkItem(title: "Task \(i)")
            task.createdAt = Date(timeIntervalSince1970: TimeInterval(i))
            task.notes = String(repeating: "x", count: 300)
            return task
        }
        let large = try PocketConnections(.init(tasks: tasks, projects: [], notes: []))
        var capped = PocketMeaningIndex()
        var counts = 0
        func sample(_ text: String, _: PocketMeaningIndex.Language) throws -> [Double] {
            try require(text.unicodeScalars.count <= 240, "excerpt size")
            counts += 1
            return text == "topic" || text.hasPrefix("Task 4") ? [1, 0] : [0, 1]
        }
        let top = try capped.search("topic", in: large, kind: .task, excluding: .init(), vector: sample)
        try require(top.status == .ready(.english, 40) && counts == 41, "recent record limit")
        try require(top.matches.map(\.id) == tasks.reversed().prefix(4).map { WorkReference(.task, $0.id) },
                    "centered rank, recency tie and suggestion limit")
        for _ in 1..<PocketMeaningIndex.searchLimit {
            _ = try capped.search("topic", in: large, kind: .task, excluding: .init(), vector: sample)
        }
        let limit = try capped.search("topic", in: large, kind: .task, excluding: .init(), vector: sample)
        try require(limit.status == .exhausted && counts == 80, "session budget")
        passed("Meaning excerpt, recency, suggestion and session limits")
    }
}
#endif
