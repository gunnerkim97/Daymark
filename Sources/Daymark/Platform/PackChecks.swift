#if DEBUG
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func packChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden reader fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("fixture.sqlite"))
        let local = Workspace(database: db)
        var note = Note(title: "Private", body: "Private contact. The boat departed at five.")
        let clip = try PackSource(note: note).pick("The boat departed at five.")
        let pack = try PackReceipt(title: "Interview", clips: [clip])
        try db.save(note)
        try db.save(pack)
        local.reload()
        try expect(local.packShelf.changed.isEmpty, "The saved excerpt matches its source")
        note.body = "The first crossing was at six."
        try db.save(note)
        local.reload()
        try expect(local.packShelf.changed.first?.id == pack.id, "A source change puts its pack under To check")
        for width: CGFloat in [234, 300, 530, 950] {
            let host = NSHostingView(rootView: PacksWidget().environmentObject(local)
                .frame(width: width, height: 200).foregroundStyle(.ink))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            defer { panel.orderOut(nil) }
            try await Task.sleep(for: .milliseconds(370))
            try await click(panel, x: 46, y: 186)
            try expect(local.location == Location(page: .packs, section: .packChanges), "Changed count opens only changed packs")
            try await click(panel, x: 51, y: 142)
            try expect(local.location == Location(page: .packs, id: pack.id), "Reading pack row opens exact edition")
            try await click(panel, x: width - 13, y: 186)
            try expect(local.location == Location(page: .packs, section: .packNew), "Plus opens new pack at \(width)")
        }
        let data = try pack.reader().encoded()
        let settings = try PackReaderPreview.configuration(file: folder.appendingPathComponent("Reader.json"),
                                                           executable: MCPInventory.executable, data: data)
        try expect(!settings.contains("Private") && !settings.contains(clip.text) && settings.contains(ReadingPack.fingerprint(data)),
                   "Reader configuration pins the bytes without embedding titles or passages")
        local.prefs.disabled.insert(.library)
        try expect(local.packShelf.rows.first?.reviews.first == .hidden && local.packSource(clip.origin) == nil,
                   "A disabled module hides current source text from the pack")
        local.prefs.disabled.insert(.packs)
        try expect(local.page == .dashboard && local.item(PackReceipt.self, id: pack.id) == pack,
                   "Turning off reading packs keeps the edition intact")
    }
}
#endif
