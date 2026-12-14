import Foundation
import DaymarkCore
import NaturalLanguage

/// A mentions two interests. B shows the one to de-emphasize. Rank the
/// remaining records and count pure examples of the other interest. The
/// other mixed records remain visible and do not count as hits.
@main
enum ExampleStudy {
    private static let themes = [
        ["The evening train stops at every station.", "Reserve group tickets on the express train.",
         "Check for delays at the central railway station.", "The last train departs from platform seven."],
        ["Serve sandwiches and hot soup for lunch.", "Order extra bread and rolls for the cafe.",
         "Prepare a warm meal for twelve guests.", "Lunch is served in the restaurant at noon."],
        ["Frame the painting in polished walnut.", "Restore the damaged gilt around the portrait.",
         "Repair the wood backing and mount the canvas.", "Replace the old picture frame without scratching the paint."],
        ["The children are coming on a school trip.", "Send separate permission forms to the parents.",
         "Assign two teachers to supervise the students.", "Prepare a classroom activity for the school group."],
        ["Water the seedlings in the greenhouse.", "Move the pots to a sunny spot in the garden.",
         "Plant the vegetable seeds in moist soil.", "Check for new leaves on the tomato plants."],
        ["The quartet will perform a new arrangement.", "Tune the piano before the rehearsal.",
         "Put the sheet music on the stands.", "The concert program opens with a violin solo."],
        ["Proofread the final chapter of the book.", "Check the footnotes in the printed edition.",
         "Return the edited manuscript to the publisher.", "Review the typeset pages before publication."],
        ["Keep a backup of the files on a separate drive.", "Test the restore process before deleting the folder.",
         "Encrypt the external disk and label it.", "Check the copies of the archived data each month."],
        ["Get the bicycle tires up to pressure.", "Adjust the height of the saddle before riding.",
         "Check the brakes on the rental bike.", "Wear a helmet when cycling in traffic."],
        ["Send the customer an invoice for the deposit.", "Reconcile the bank statement and record the payment.",
         "Request a receipt for the purchase.", "Add the outstanding balance to the billing report."],
        ["Replace the batteries in the camera.", "Use a tripod to photograph the interior.",
         "Set the shutter speed for the group photo.", "Clean the lens before taking pictures."],
        ["Check the weather forecast for the weekend.", "Rain is expected early tomorrow morning.",
         "The temperature will fall below freezing tonight.", "Strong winds are forecast for the afternoon."]
    ]
    private static let mixed: [(Int, Int, String)] = [
        (0, 1, "Order a warm lunch on the evening train."),
        (2, 3, "Repair the painting frame before the school children arrive."),
        (4, 5, "Move the plants in the garden for the outdoor concert."),
        (6, 7, "Back up the final manuscript before printing the book."),
        (8, 9, "Check the payment receipt for the bicycle rental."),
        (10, 11, "Check tomorrow’s weather before taking outdoor photographs."),
        (0, 8, "Find a train that accepts bicycles without removing the wheels."),
        (1, 4, "Use the vegetables from the garden in the lunch menu."),
        (2, 10, "Take a photograph of the damage to the portrait frame."),
        (3, 6, "Have the students review the new edition of the book in class."),
        (5, 9, "Send an invoice for the piano concert and rehearsal."),
        (7, 11, "Back up the weather data from the storm on an external drive.")
    ]

    static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Examples.sqlite")
        let db = try Database(url: url)
        let engine = MemoryService(database: db)
        guard let english = NLContextualEmbedding(language: .english), english.hasAvailableAssets else {
            throw DaymarkError("Install Apple’s English contextual model before running this study.")
        }
        try english.load()
        defer { english.unload() }
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.allowTools = true
        policy.providers = [.statements]
        policy.embedding = .init(provider: .appleEnglish)
        try engine.configure(policy)
        var names = [String: Int]()
        let count = themes.flatMap { $0 }.count
        let texts = themes.flatMap { $0 } + mixed.map { $0.2 }
        for (i, text) in texts.enumerated() {
            let name = "Card \(i)"
            names[name] = i
            try db.save(MemoryEntry(subject: name, predicate: "requires", object: "Review \(i)",
                                    category: .semantic, details: text))
        }
        guard try await engine.embedLocally(batches: 100)?.remaining == 0 else {
            throw DaymarkError("Local model did not cover the fixture.")
        }
        let facts = try engine.timeline(limit: 100)
        guard facts.count == texts.count else { throw DaymarkError("Expected one claim per card.") }
        var ids = [Int: String]()
        var vectors = [String: [Double]]()
        var labels = [String: Int]()
        for fact in facts {
            guard let i = names[fact.subject.name], let passage = MemoryTopicField.passage.excerpt(fact),
                  passage == texts[i] else { throw DaymarkError("A different field was indexed.") }
            ids[i] = fact.id
            if i < count { labels[fact.id] = i / 4 }
            let result = try english.embeddingResult(for: passage, language: .english)
            var v = [Double](repeating: 0, count: english.dimension)
            result.enumerateTokenVectors(in: passage.startIndex..<passage.endIndex) { row, _ in
                for k in row.indices { v[k] += row[k] }
                return true
            }
            let length = sqrt(v.reduce(0) { $0 + $1 * $1 })
            guard length > 0 else { throw DaymarkError("No reference vector.") }
            vectors[fact.id] = v.map { $0 / length }
        }
        let clock = ContinuousClock()
        var durations = [Double]()
        var top = [String: Int](), hits = top, unwanted = top
        var worst: Double = 0
        var comparisons = 0
        var calls = [[String: Any]]()
        for (i, probe) in mixed.enumerated() {
            for (target, excluded) in [(probe.0, probe.1), (probe.1, probe.0)] {
                guard let a = ids[count + i], let b = ids[4 * excluded] else { throw DaymarkError("Missing examples.") }
                let start = clock.now
                let result = try engine.matchExamples(toward: a, away: b)
                let elapsed = (clock.now - start).components
                durations.append(Double(elapsed.seconds) * 1e3 + Double(elapsed.attoseconds) / 1e15)
                func score(_ left: String, _ right: String) throws -> Double {
                    guard let u = vectors[left], let v = vectors[right] else { throw DaymarkError("Missing comparison.") }
                    return zip(u, v).reduce(0.0) { $0 + $1.0 * $1.1 }
                }
                for row in result.matches {
                    guard row.id != a, row.id != b, row.separate else { throw DaymarkError("Returned example.") }
                    worst = max(worst, abs(row.toward - (try score(a, row.id))), abs(row.away - (try score(b, row.id))))
                    comparisons += 2
                }
                for mode in MemoryExamples.Emphasis.allCases {
                    let ranked = Array(result.ranked(mode, differentSources: true).prefix(3))
                    guard ranked.count == 3 else { throw DaymarkError("Three matches required.") }
                    let name = mode.rawValue
                    if labels[ranked[0].id] == target { top[name, default: 0] += 1 }
                    hits[name, default: 0] += ranked.filter { labels[$0.id] == target }.count
                    unwanted[name, default: 0] += ranked.filter { labels[$0.id] == excluded }.count
                    if i == 0 {
                        calls.append(["a": a, "b": b, "mode": name, "ids": ranked.map(\.id),
                                      "scores": ranked.map { $0.score(mode) }])
                    }
                }
            }
        }
        guard worst < 0.00001 else { throw DaymarkError("Disagreement with unprojected model vectors.") }
        print("Apple \(english.modelIdentifier), \(texts.count) passages, \(durations.count) contrasts")
        for mode in MemoryExamples.Emphasis.allCases.map(\.rawValue) {
            print("\(mode) first \(top[mode, default: 0]), top three \(hits[mode, default: 0]), unwanted \(unwanted[mode, default: 0])")
        }
        print("Cosines \(comparisons), max error \(worst), median read ms \(durations.sorted()[11])")
        guard try engine.receipts().isEmpty else { throw DaymarkError("Unexpected receipt.") }
        if CommandLine.arguments.count == 2 {
            let child = Process()
            child.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            child.arguments = ["python3", "-B", "Tests/CLI/ExampleStudy.py", CommandLine.arguments[1]]
            var env = ProcessInfo.processInfo.environment
            env["DAYMARK_DATABASE"] = url.path
            child.environment = env
            let pipe = Pipe()
            child.standardInput = pipe
            try child.run()
            try pipe.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject: calls))
            try pipe.fileHandleForWriting.close()
            child.waitUntilExit()
            guard child.terminationStatus == 0 else { throw DaymarkError("Comparison tools disagreed.") }
        }
    }
}
