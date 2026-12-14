#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func backupChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("A private backup fixture is required.") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try Database(url: root.appendingPathComponent("Sample.sqlite"))
        let target = try Database(url: root.appendingPathComponent("Target.sqlite"))
        let sample = try BackupFixture.install(source)
        let snapshot = try BackupStatus(workspace: source.url)
        let initial = target.version
        try expect(snapshot.changed == [.tasks, .notes] && sample.report.recovery?.total == 35,
                   "Backup checks the saved snapshot even after later edits")
        func panel<V: View>(_ content: V) async throws -> SnapshotWindow {
            let host = NSHostingView(rootView: content.foregroundStyle(.ink).tint(.brand).background(.canvas))
            let result = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                        styleMask: [.borderless], backing: .buffered, defer: false)
            result.isReleasedWhenClosed = false
            result.alphaValue = 0
            result.contentView = host
            result.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            result.orderBack(nil)
            try await Task.sleep(for: .milliseconds(420))
            return result
        }

        // Replace the two system file pickers with counters. No file dialogs,
        // pasteboard writes or foreground windows are involved in these tests.
        var saves = 0, checks = 0, exports = 0, imports = 0
        var destination: BackupGuide.Page?
        do {
            let buttons = BackupControls(status: snapshot, issue: nil, activity: nil, guide: { destination = $0 },
                                         save: { saves += 1 }, verify: { checks += 1 })
            let sheet = try await panel(buttons.padding(18).frame(width: 478, height: 212, alignment: .top))
            defer { sheet.orderOut(nil) }
            try await click(sheet, x: 90, y: 212 - 130)
            try await click(sheet, x: 224, y: 212 - 130)
            try expect(saves == 1 && checks == 1, "Save and verify have distinct compact controls")
            try await click(sheet, x: 369, y: 212 - 130)
            try expect(destination == .checklist, "Open transfer steps at 478 points")
            try await click(sheet, x: 387, y: 212 - 44)
            try expect(destination == .scope, "See transfer coverage")
            try await click(sheet, x: 287, y: 212 - 85)
            try expect(destination == .receipt, "Changed categories open the receipt")
        }
        do {
            var progress = Set<TransferStep>()
            let checked = Binding(get: { progress }, set: { progress = $0 })
            let guide = BackupGuide(page: .checklist, status: snapshot, done: checked) { action in
                switch action {
                case .save: saves += 1
                case .verify: checks += 1
                case .export: exports += 1
                case .importJSON: imports += 1
                case .preview: break
                }
            }
            let sheet = try await panel(guide)
            defer { sheet.orderOut(nil) }
            try await click(sheet, x: 30, y: 494 - 104)
            try expect(progress == [.copy] && saves == 1, "Checking off a transfer step never saves a file")
            for y in [120, 188, 256, 324] { try await click(sheet, x: 461, y: 494 - CGFloat(y)) }
            try expect(saves == 2 && exports == 1 && checks == 2 && imports == 1,
                       "Transfer steps route to all four distinct file actions")
            try await click(sheet, x: 203, y: 494 - 68)
            try await click(sheet, x: 81, y: 494 - 461)
            try expect(exports == 2, "Portable categories lead to export")
            // Collapse JSON first so the database row stays independent of
            // how many portable categories have been registered.
            try await click(sheet, x: 120, y: 494 - 114)
            try await click(sheet, x: 120, y: 494 - 169)
            try await click(sheet, x: 70, y: 494 - 461)
            try expect(saves == 3, "Full database details lead to Save backup")
            try await click(sheet, x: 345, y: 494 - 68)
            try await click(sheet, x: 64, y: 494 - 461)
            try expect(checks == 3, "Receipt opens a fresh file check")
        }
        do {
            var review: ArchivePreview?
            let sheet = try await panel(BackupReportSheet(result: sample) {
                review = try? BackupFiles.preview(sample.file, reviewed: sample.report, in: target)
            })
            defer { sheet.orderOut(nil) }
            try await key(sheet, "\r", code: 36, flags: [])
            try expect(review == nil && initial == target.version, "Return cannot import a checked archive")
            try await click(sheet, x: 451, y: 494 - 463)
            let rows = try target.all(WorkItem.self)
            try expect(review?.additions == 35 && initial == target.version && rows.isEmpty,
                       "Review checks the same file and leaves the destination unchanged")
        }
        for reference in [String(repeating: "0", count: 64), sample.report.digest] {
            var reviewing = false
            let sheet = try await panel(BackupReportSheet(result: sample, expected: reference) { reviewing = true })
            defer { sheet.orderOut(nil) }
            try await click(sheet, x: 451, y: 494 - 463)
            if reference == sample.report.digest {
                try expect(reviewing, "A matching checksum permits import review")
            } else {
                try expect(!reviewing, "A different checksum blocks import review")
            }
        }
    }
}
#endif
