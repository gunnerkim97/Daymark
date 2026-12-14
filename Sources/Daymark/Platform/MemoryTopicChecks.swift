#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

extension InteractionChecks {
    /// Exercise the native view with actual local vectors and a temporary store.
    /// Never fall back to a network endpoint or to generated coordinates.
    func memoryTopicChecks(in folder: URL) async throws {
        guard model.isPreview, window is SnapshotWindow, NSApp.activationPolicy() == .accessory else {
            throw DaymarkError("Use the isolated preview mode.")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try Database(url: dir.appendingPathComponent("Topics.sqlite"))
        let engine = MemoryService(database: db)
        let env = ProcessInfo.processInfo.environment
        let narrow = env["DAYMARK_LONG"] == "1"
        let long = "보존과학팀과 어린이 프로그램 운영팀이 함께 결정한 전시물 이동 및 보관 절차"
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.statements]
        policy.embedding = .init(provider: .appleEnglish)
        try engine.configure(policy)
        let sample: [(String, String, String)] = [
            (narrow ? long : "Preserving plant dyes", "light protection", "Keep the indigo fabric in a dark cabinet to protect it from the sun."),
            ("Conservation notes", "shade", "Keep the indigo fabric in a dark cabinet to protect it from the sun."),
            ("Silk and linen", "closed blinds", "Direct sunlight fades the colors of delicate textiles. Close the window blinds."),
            ("Indigo quilts", "cool storage", "Store historic dyed fabrics in a cool cabinet away from sunlight."),
            ("West window", "a new curtain", "Cover the west window with a dark curtain to keep light off the woven shawl."),
            ("Museum cafe", "a bread order", "Order sixty loaves of rye bread for the exhibition opening."),
            ("Sunday lunch", "plates for sixty", "Ask the cafe to prepare a light meal with soup and fresh bread for sixty visitors."),
            ("Baking workshop", "a list of ingredients", "The cafe needs flour and yeast for the sourdough baking class."),
            ("Train timetable", "a later arrival", "The local train now arrives at the station thirty minutes later."),
            ("Visitor guide", "a route diagram", "Add a map to the station entrance showing the walking route to the museum."),
            ("Station meeting", "a sign at the gate", "Our guides meet the group at the ticket office after their train arrives."),
            ("Volunteer schedule", "two more guides", "Two guides will wait at the station for visitors arriving on the evening train.")
        ]
        let baseline = Date(timeIntervalSince1970: 1_769_000_000)
        for (i, entry) in sample.enumerated() {
            try db.save(MemoryEntry(subject: entry.0, predicate: "requires", object: entry.1,
                                    category: i % 4 == 0 ? .decision : .semantic, details: entry.2,
                                    method: i == 4 ? .worker : .person, now: baseline.addingTimeInterval(-Double(i) * 20)))
        }
        _ = try await engine.embedLocally(batches: 10)
        var request = MemoryAtlasRequest()
        request.lens = .topics
        let original = try request.read(from: engine)
        guard let map = original.map, map.points.count == sample.count,
              let first = original.facts.first, let point = map.point(first.id),
              let second = map.neighbors(of: first.id).first else {
            throw DaymarkError("Install Apple’s English contextual model to check the semantic map.")
        }
        try expect(second.point.fact.subject.name == "Conservation notes" && abs(second.cosine - 1) < 1e-6,
                   "A repeated excerpt has the closest score without an invented graph link")
        let plane = TopicPlane(points: map.points, size: .init(width: 560, height: 308), camera: AtlasCamera())
        guard let location = plane.locate(point.id) else { throw DaymarkError("The selected point was not drawn.") }
        try expect(plane.pick(at: location, after: point.id) == second.id &&
                   plane.pick(at: location, after: second.id) == point.id, "Repeated clicks reach both identical excerpts")
        try expect(plane.pick(at: location, after: point.id, allowed: [point.id]) == point.id &&
                   plane.pick(at: location, after: point.id, allowed: []) == nil,
                   "Filtered neighbors cannot intercept a click on an overlapping passage")
        let zoomed = TopicPlane(points: map.points, size: plane.size,
                                camera: AtlasCamera().moving(in: plane.size, by: .init(width: 8, height: 12), factor: 1.25))
        try expect(zoomed.locate(point.id).map { zoomed.pick(at: $0, after: point.id) } == second.id,
                   "Zoom and pan preserve the projected click location")
        let size = narrow ? NSSize(width: 570, height: 940) : NSSize(width: 1030, height: 1015)
        var inspected: MemoryFact?
        func root(_ version: Int64) -> some View {
            PageScroll {
                MemoryAtlas(service: engine, project: nil, revision: version) { inspected = $0 }
            }.padding(12).environmentObject(model).foregroundStyle(.ink).tint(.brand)
                .frame(width: size.width, height: size.height).background(.canvas)
        }
        let host = NSHostingView(rootView: root(1))
        let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                                   backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.contentView = host
        panel.workspace = model
        panel.setFrameOrigin(NSPoint(x: -16300, y: -16300))
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }
        func capture(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(550))
            host.layoutSubtreeIfNeeded()
            guard panel.frame.maxX < 0, panel.frame.maxY < 0, panel.alphaValue == 0,
                  let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                throw DaymarkError("Unable to capture the hidden semantic map.")
            }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
        }
        func tap(_ x: CGFloat, _ y: CGFloat) async throws {
            try await click(panel, x: x, y: size.height - y)
        }
        func sendKey(_ text: String, code: UInt16, flags: NSEvent.ModifierFlags = []) async throws {
            guard panel.frame.maxX < 0, panel.frame.maxY < 0, panel.alphaValue == 0 else {
                throw DaymarkError("Expected an invisible test window.")
            }
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                                   timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: panel.windowNumber, context: nil, characters: text,
                                                   charactersIgnoringModifiers: text, isARepeat: false,
                                                   keyCode: code) else { throw DaymarkError("Could not create a test key.") }
                panel.sendEvent(event)
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        try await Task.sleep(for: .milliseconds(480))
        try await tap(narrow ? 273 : 327, 29)
        try await capture("topics")
        let plotSize = CGSize(width: narrow ? 520 : 619, height: 308)
        let plot = TopicPlane(points: map.points, size: plotSize, camera: AtlasCamera())
        guard let a = plot.locate(first.id) else { throw DaymarkError("Missing plot location.") }
        let docX: CGFloat = narrow ? 526 : 986
        let firstY: CGFloat = narrow ? 575 : 132
        let rowY: CGFloat = narrow ? 852 : 650
        try await tap(docX, firstY)
        try expect(inspected?.id == first.id, "Starting point opens its own source")
        inspected = nil
        try await tap(docX, rowY)
        try expect(inspected?.id == second.id, "Match evidence opens the exact ranked source")
        inspected = nil
        try await tap(a.x + (narrow ? 25 : 30), a.y + (narrow ? 149 : 154))
        try await capture("pair")
        try await sendKey("\r", code: 36)
        try expect(inspected?.id == second.id, "Clicking a stack and pressing Return opens the repeated excerpt")
        inspected = nil
        try await sendKey("\u{f703}", code: 124)
        try await sendKey("\r", code: 36)
        let third = map.neighbors(of: first.id)[1]
        try expect(inspected?.id == third.id, "Right arrow follows the score order")
        inspected = nil
        try await sendKey("+", code: 24)
        try await sendKey("\u{f700}", code: 126, flags: .shift)
        try await capture("zoom")
        try await sendKey("0", code: 29)
        try await tap(docX, firstY + (narrow ? 105 : 123))
        try expect(inspected?.id == third.id, "Comparison opens its own evidence after keyboard zoom and fit")
        inspected = nil
        try await tap(narrow ? 120 : 755, firstY + (narrow ? 194 : 230))
        try await capture("swap")
        try await tap(docX, firstY)
        try expect(inspected?.id == third.id, "Use B as start changes the ranking anchor")
        inspected = nil
        try await tap(144, 74)
        try await capture("claims")
        try await tap(52, 74)
        try await capture("restored")
        try await tap(docX, firstY)
        guard let active = inspected else { throw DaymarkError("No starting point after changing fields.") }
        try engine.review(active, as: .forget)
        inspected = nil
        try await tap(docX, firstY)
        try await capture("expired")
        try expect(inspected == nil, "A removed passage cannot open through the stale map")
    }
}
#endif
