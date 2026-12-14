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

    static func verify() async throws {
        guard CommandLine.arguments.count == 2 else { throw Failure(message: "Supply a scratch path.") }
        let output = URL(fileURLWithPath: CommandLine.arguments[1])
        let reader = Inspector()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 714), styleMask: .borderless,
                              backing: .buffered, defer: false)
        let host = NSHostingView(rootView: DeliveryView(reader: reader))
        host.sizingOptions = []
        window.alphaValue = 0
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setContentSize(NSSize(width: 1080, height: 714))
        window.setFrameOrigin(NSPoint(x: -14400, y: -14400))
        window.orderBack(nil)
        defer { window.orderOut(nil) }

        func pause() async throws { try await Task.sleep(for: .milliseconds(420)) }
        func stable() async throws {
            for _ in 0..<120 where reader.progress != nil { try await Task.sleep(for: .milliseconds(50)) }
            try check(reader.progress == nil && reader.error == nil, "Read selected input")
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
        try await click(540, 225)
        try check(reader.demoMode, "Example button opens sample records")
        try check(reader.comparing && reader.differences == 4 && reader.rows.count == 7, "Four discrepancies in seven rows")
        try check(reader.selection == "Print/표지.txt" && !reader.canSave, "Sample is separate and cannot be exported")
        try await capture("delivery")
        try await click(301, 390)
        try check(reader.selected?.kind == .missing, "Missing item opens the manifest entry")
        try await click(89, 345)
        try check(reader.filter == .relocated && reader.visible.count == 1, "Moved control shows the unique relocated file")
        reader.query = "Texts/Essay"
        try check(reader.visible.first?.path == "Texts/Final/Essay.md", "Search the old path and see the new location")
        reader.query = "Texts/Final"
        try check(reader.visible.count == 1, "Find a moved file by its new name")
        reader.selection = reader.visible[0].id
        window.setContentSize(NSSize(width: 896, height: 600))
        window.appearance = NSAppearance(named: .darkAqua)
        try await capture("delivery-compact")
        let folder = output.appendingPathComponent("Delivery", isDirectory: true)
        let file = folder.appendingPathComponent("표지.txt")
        let manifest = output.appendingPathComponent("Manifest.json")
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data("25000".utf8).write(to: file)
        reader.open(folder, manifest: false)
        try await stable()
        try check(reader.canSave && !reader.demoMode && !reader.comparing && reader.query.isEmpty &&
                  reader.filter == nil && reader.original == nil && reader.rows.count == 1, "Selection replaces example and clears search")
        let forbidden = folder.appendingPathComponent("Manifest.json")
        reader.save(to: forbidden)
        try check(reader.error != nil && !fm.fileExists(atPath: forbidden.path), "Refuse to save inside the source folder")
        reader.save(to: manifest)
        try check(reader.error == nil && reader.saved == manifest.lastPathComponent, "Save only a new manifest outside the folder")
        let bytes = try Data(contentsOf: manifest)
        let text = String(decoding: bytes, as: UTF8.self)
        try check(!text.contains(folder.path) && !text.contains("25000"), "Manifest omits absolute paths and file contents")
        reader.save(to: manifest)
        try check(reader.error != nil && (try Data(contentsOf: manifest)) == bytes, "Refuse to overwrite an existing file")
        reader.open(manifest, manifest: true)
        try await stable()
        try check(reader.comparing && reader.differences == 0, "Original folder still matches")
        reader.clear()
        try Data("2500".utf8).write(to: file)
        reader.open(manifest, manifest: true)
        try await stable()
        try check(!reader.canSave && !reader.comparing && reader.rows.count == 1, "Read a manifest before checking its folder")
        reader.open(folder, manifest: false)
        try await stable()
        try check(reader.differences == 1 && reader.rows.first?.kind == .changed, "Editing the same path invalidates the comparison")
        try Data("25000".utf8).write(to: file)
        reader.recheck()
        try await stable()
        try check(reader.comparing && reader.differences == 0 && reader.checkedAt != nil, "Recheck verifies a repaired file")
        reader.open(file, manifest: true)
        for _ in 0..<120 where reader.progress != nil { try await Task.sleep(for: .milliseconds(50)) }
        try check(reader.error != nil && !reader.comparing && reader.rows.count == 1 && reader.destination != nil && reader.original == nil, "Malformed manifest preserves the checked folder alone")
        reader.open(folder, manifest: false)
        reader.cancel()
        try check(!reader.canSave && !reader.comparing, "Cancel discards an incomplete second scan")
        reader.clear()
        try await pause()
        try check(!reader.canSave && !reader.comparing && reader.rows.isEmpty && reader.visible.isEmpty &&
                  reader.error == nil, "Clearing cancels pending work")
        let many = try DeliveryManifest(files: (0...1080).map {
            DeliveryFile(path: "Book/Part-\($0).txt", size: 10, sha256: String(repeating: "a", count: 64))
        })
        let index = output.appendingPathComponent("Index.json")
        try many.encoded().write(to: index)
        reader.open(index, manifest: true)
        try await stable()
        try check(reader.visible.count == 1081, "Large manifest is available without a second file")
        reader.query = "Part"
        reader.query = "Part-1080"
        for _ in 0..<100 where reader.visible.count != 1 { try await Task.sleep(for: .milliseconds(40)) }
        try check(reader.visible.first?.path == "Book/Part-1080.txt" && reader.visible.count == 1,
                  "Only the latest search is shown")
        reader.query = "Part"
        reader.clear()
        try await pause()
        try check(reader.visible.isEmpty, "Discard queued searches after closing a manifest")
    }
}
