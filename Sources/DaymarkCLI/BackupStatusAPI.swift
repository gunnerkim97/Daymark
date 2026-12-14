import DaymarkCore
import Foundation

extension DaymarkAPI {
    /// A receipt describes a historical check. Only the Mac app can select
    /// a fresh file. Keep checksums, names and paths out of this report.
    func backupStatus() throws -> Object {
        let status = try BackupStatus(workspace: db.url)
        let rows = BackupCategory.allCases.compactMap { category -> Object? in
            let current = status.count(category)
            let previous = status.receipt?.count(category)
            guard current > 0 || (previous ?? 0) > 0 else { return nil }
            var row: Object = ["category": category.rawValue, "workspaceRows": current]
            row["importCategory"] = category.portable?.rawValue
            if let previous {
                row["backupRows"] = previous
                row["changed"] = status.changed.contains(category)
            }
            return row
        }
        var report: Object = ["receipt": "absent", "fileRechecked": false, "categories": rows]
        if let receipt = status.receipt {
            report["receipt"] = receipt.testedRecords == nil ? "databaseOnly" : "tested"
            report["verifiedAt"] = ISO8601DateFormatter().string(from: receipt.verifiedAt)
            report["testedRecords"] = receipt.testedRecords
            report["changedCategories"] = status.changed.map(\.rawValue)
        }
        return report
    }
}
