#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

@MainActor
enum BackupFixture {
    static func install(_ db: Database, empty: Bool = false) throws -> BackupResult {
        let file = db.url.deletingLastPathComponent().appendingPathComponent("Daymark Workspace.sqlite")
        if !empty {
            let projects = [Project(name: "Field journal"), Project(name: "Studio")]
            for project in projects { try db.save(project) }
            for index in 1...24 {
                var item = WorkItem(title: "Contact sheet \(index)")
                item.projectID = projects[index % 2].id
                try db.storeTask(item)
            }
            for index in 1...8 { try db.save(Note(title: "Layout review \(index)")) }
            try db.save(Playbook(title: "Check the layout", body: "Read the review and list the next changes."))
        }
        let saved = try BackupFiles.save(from: db, to: file)
        if !empty {
            if var note = try db.all(Note.self).first {
                note.body = "Updated the last spread."
                try db.save(note)
            }
            for index in 1...3 { try db.storeTask(WorkItem(title: "Print proof \(index)")) }
        }
        let report = try BackupFiles.verify(file, workspace: db.url)
        return BackupResult(file: file, report: report, savedReceipt: nil, priorDigest: saved.report.digest)
    }

    static func pane(_ name: String, model: Workspace, size: NSSize) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        let env = ProcessInfo.processInfo.environment
        let empty = env["DAYMARK_EMPTY"] == "1"
        do {
            let dir = model.db.url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            let db = try Database(url: dir.appendingPathComponent("Preview.sqlite"))
            if name == "backup" {
                if !empty { _ = try install(db) }
                let local = Workspace(database: db)
                return (AnyView(ScrollView {
                    ArchiveSettings().environmentObject(local).padding(18)
                }.background(.canvas)), size)
            }
            var result = try install(db, empty: empty)
            if env["DAYMARK_LONG"] == "1" {
                let file = result.file.deletingLastPathComponent()
                    .appendingPathComponent("올해 마지막 인터뷰 기사 초안과 작가의 노트 및 월간 기록과 인쇄 요청을 포함한 작업용 컴퓨터의 전체 백업.sqlite")
                result = BackupResult(file: file, report: result.report, savedReceipt: nil, priorDigest: result.priorDigest)
            }
            if name == "backupReport" {
                let expected = env["DAYMARK_COMPARE"] == "1" ? String(repeating: "A", count: 64) : nil
                return (AnyView(BackupReportSheet(result: result, expected: expected) {}), .zero)
            }
            let page: BackupGuide.Page = name == "backupChecklist" ? .checklist : name == "backupScope" ? .scope : .receipt
            let status = try BackupStatus(workspace: db.url)
            return (AnyView(BackupGuide(page: page, status: status, done: .constant([.copy])) { _ in }), .zero)
        } catch { return nil }
    }
}
#endif
