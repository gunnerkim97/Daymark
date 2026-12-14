import SwiftUI

@main @MainActor enum Preview {
    struct Failure: Error { let message: String }
    static func check(_ value: Bool, _ text: String) throws {
        guard value else { throw Failure(message: text) }
        print("Passed " + text)
    }
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do { try await verify(); exit(0) }
            catch { print("Preview failed", error); exit(1) }
        }
        app.run()
    }

    static func passageTests(_ sample: SnapshotFact) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        func item(_ quote: String, duplicate: Bool = false, more: Bool = false, moved: Bool = false) throws -> SnapshotFact {
            var obj = try JSONSerialization.jsonObject(with: encoder.encode(sample)) as! [String: Any]
            var passage = (obj["evidence"] as! [[String: Any]])[0]
            passage["quote"] = quote
            if moved { passage["location"] = "line 15" }
            obj["evidence"] = duplicate ? [passage, passage] : [passage]
            obj["evidenceCount"] = more ? 16 : (duplicate ? 2 : 1)
            let copy = try Snapshot(bytes: JSONSerialization.data(withJSONObject: obj))
            return copy.rows[sample.key]!
        }
        let a = try item("표지 색상은 파랑입니다. 🎨")
        let b = try item("표지 색상은 초록입니다. 🎨")
        func difference(_ old: SnapshotFact, _ new: SnapshotFact, _ side: Side) -> PassageChange? {
            let row = Change(key: old.key, earlier: old, later: new)
            return PassageChange.compare(0, side: side, row: row)
        }
        let before = difference(a, b, .earlier)?.highlight
        let after = difference(a, b, .later)?.highlight
        try check(before.map { String(a.evidence[0].quote[$0]) } == "파랑" &&
                  after.map { String(b.evidence[0].quote[$0]) } == "초록", "Keep Korean edits on character boundaries")
        try check(difference(try item("A", duplicate: true), b, .later)?.state == .ambiguous,
                  "Repeated source locations cannot be paired")
        let new = try item("New", moved: true)
        try check(difference(a, new, .later)?.state == .added && difference(a, new, .earlier)?.state == .removed,
                  "Different locations never produce a fabricated quote edit")
        try check(difference(try item("A", more: true), new, .later) == nil,
                  "An omitted passage can predate its first appearance in a limited export")
    }

    static func verify() async throws {
        let reader = Reader()
        let args = CommandLine.arguments
        guard args.count == 3 else { throw Failure(message: "Supply the example directory and output folder.") }
        let samples = URL(fileURLWithPath: args[1])
        let output = URL(fileURLWithPath: args[2])
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 735), styleMask: .borderless,
                              backing: .buffered, defer: false)
        let host = NSHostingView(rootView: Browser(reader: reader))
        host.sizingOptions = []
        window.alphaValue = 0
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setContentSize(NSSize(width: 1040, height: 735))
        window.setFrameOrigin(NSPoint(x: -14400, y: -14400))
        window.orderBack(nil)
        defer { window.orderOut(nil) }

        func pause() async throws { try await Task.sleep(for: .milliseconds(420)) }
        func stable() async throws {
            for _ in 0..<80 where reader.loading { try await Task.sleep(for: .milliseconds(50)) }
            try check(!reader.loading && reader.error == nil, "Opened selected export")
        }
        func capture(_ name: String) async throws {
            try await pause()
            host.layoutSubtreeIfNeeded()
            guard window.frame.maxX < 0, window.frame.maxY < 0, window.alphaValue == 0,
                  let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                throw Failure(message: "An invisible preview window is required.")
            }
            host.cacheDisplay(in: host.bounds, to: image)
            try image.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent(name + ".png"))
        }
        func click(_ x: CGFloat, _ y: CGFloat) async throws {
            guard window.alphaValue == 0, window.frame.maxX < 0, window.frame.maxY < 0 else {
                throw Failure(message: "Only click this invisible window.")
            }
            func event(_ kind: NSEvent.EventType) throws -> NSEvent {
                guard let event = NSEvent.mouseEvent(with: kind, location: NSPoint(x: x, y: y),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { throw Failure(message: "Invalid event") }
                return event
            }
            NSApp.postEvent(try event(.leftMouseUp), atStart: true)
            window.sendEvent(try event(.leftMouseDown))
            try await pause()
        }

        window.appearance = NSAppearance(named: .aqua)
        try await capture("start")
        reader.read(.later, url: samples.appendingPathComponent("Later.jsonl"))
        try await stable()
        try check(reader.comparison == nil && reader.files.earlier == nil, "Later file can be opened first")
        reader.read(.earlier, url: samples.appendingPathComponent("Earlier.jsonl"))
        try await stable()
        try check(reader.results.count == 6 && !reader.revealed, "Comparison starts with earlier text hidden")
        try await capture("comparison")
        try await click(714, 644)
        try check(reader.filter == .absent && reader.results.count == 1, "Earlier only shows one hidden claim")
        try await capture("hidden")
        reader.query = "Flyer"
        try await pause()
        try check(reader.results.isEmpty, "Search cannot find an earlier-only title before reveal")
        try await click(868, 699)
        try check(reader.revealed, "Revelation requires the explicit button")
        reader.query = "Flyer"
        try await pause()
        try check(reader.results.count == 1 && reader.selected != nil, "Revealing makes the earlier title searchable")
        try await capture("revealed")
        reader.select(.revised)
        guard let changes = reader.comparison, let first = changes.find(reader.selected), let fact = first.later,
              let next = changes.replacement(of: fact) else { throw Failure(message: "Expected the replacement.") }
        try await pause()
        try await click(510, 393)
        try check(reader.selected == next.id && reader.filter == .added, "Follow the revised decision")
        try await click(410, 579)
        try check(reader.selected == first.id && reader.filter == .revised, "Return to the same claim")
        window.appearance = NSAppearance(named: .darkAqua)
        window.setContentSize(NSSize(width: 840, height: 550))
        try await capture("compact")
        try passageTests(fact)
        reader.query = "ink"
        try await pause()
        try check(reader.results.count == 1 && reader.selected != nil, "Filter to the ink source")
        try await capture("ink")
        reader.read(.earlier, url: samples.appendingPathComponent("Earlier.jsonl"))
        try await stable()
        try check(!reader.revealed && reader.query.isEmpty && reader.trail.isEmpty, "Replacing a file resets earlier text")
        reader.query = "River"
        reader.clear()
        try await pause()
        try check(reader.comparison == nil && reader.results.isEmpty && reader.selected == nil,
                  "Clear cancels pending searches and selections")
        let pair = try Files.demo(in: samples)
        reader.show(pair, pair.pair)
        reader.read(.later, url: samples.appendingPathComponent("Later.jsonl"))
        try await stable()
        try check(!reader.files.example && reader.files.earlier == nil && reader.comparison == nil,
                  "Real files never mix with an example")
        let failed = Reader()
        failed.read(.earlier, url: samples.appendingPathComponent("Earlier.jsonl"))
        for _ in 0..<80 where failed.loading { try await Task.sleep(for: .milliseconds(50)) }
        failed.read(.later, url: samples.appendingPathComponent("missing.jsonl"))
        for _ in 0..<80 where failed.loading { try await Task.sleep(for: .milliseconds(50)) }
        try check(failed.files.earlier != nil && failed.files.later == nil && failed.error != nil
                  && !failed.revealed && failed.comparison == nil, "A bad second file preserves only the first selection")
        reader.read(.earlier, url: samples.appendingPathComponent("Earlier.jsonl"))
        reader.clear()
        try await pause()
        try check(reader.comparison == nil && reader.files.later == nil && reader.files.earlier == nil,
                  "Clear cancels an in-flight file read")
    }
}
