import Foundation
import CryptoKit

/// Local proof of an explicit Save backup. It contains fixed categories,
/// counts, a time and hashes. The backup path and record contents stay out.
public struct BackupReceipt: Codable, Sendable {
    private let version: Int
    public let verifiedAt: Date
    public let digest: String
    public let bytes: Int
    public let testedRecords: Int?
    let inventory: BackupInventory

    public func count(_ category: BackupCategory) -> Int { inventory.entries[category]?.count ?? 0 }

    init(report: BackupReport, inventory: BackupInventory) {
        self.version = 1
        self.verifiedAt = report.checkedAt
        self.digest = report.digest
        self.bytes = report.bytes
        self.testedRecords = report.recovery?.total
        self.inventory = inventory
    }

    static func location(for workspace: URL) -> URL {
        let file = workspace.resolvingSymlinksInPath()
        let key = SHA256.hash(data: Data(file.lastPathComponent.utf8)).backupHex
        return file.deletingLastPathComponent().appendingPathComponent(".daymark-backup-\(key.prefix(24)).json")
    }

    static func read(for workspace: URL) throws -> BackupReceipt? {
        let url = location(for: workspace)
        if !FileManager.default.fileExists(atPath: url.path) { return nil }
        let failure = DaymarkError("This Mac’s backup receipt is unreadable. Your backup files are separate. Verify a file or save a new backup.")
        func valid(_ digest: String) -> Bool {
            digest.utf8.count == 64 && digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        do {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isRegularFile == true, values.isSymbolicLink == false,
                  let size = values.fileSize, (1...65_536).contains(size) else { throw failure }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            guard let data = try handle.read(upToCount: 65_537), data.count == size else { throw failure }
            let value = try Database.decoder().decode(Self.self, from: data)
            guard value.version == 1, valid(value.digest), value.bytes > 0,
                  (0...ArchiveIO.maximumRecords).contains(value.testedRecords ?? 0),
                  value.inventory.entries.values.allSatisfy({ $0.count > 0 && $0.count <= value.bytes && valid($0.digest) }) else {
                throw failure
            }
            return value
        } catch { throw failure }
    }

    /// The old receipt remains untouched if encoding, permissions or space fail.
    func persist(for workspace: URL) throws {
        let files = FileManager.default
        let url = Self.location(for: workspace)
        let directory = url.deletingLastPathComponent().appendingPathComponent(".\(UUID())", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }
        let draft = directory.appendingPathComponent("receipt.json")
        try Database.encoder().encode(self).write(to: draft, options: .withoutOverwriting)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: draft.path)
        if files.fileExists(atPath: url.path) {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true && values.isSymbolicLink == false else {
                throw DaymarkError("The receipt location is in use.")
            }
        }
        guard rename(draft.path, url.path) == 0 else { throw DaymarkError("The backup receipt could not be saved.") }
    }
}

/// A historical receipt never proves the file is still on this Mac. Comparing
/// categories needs only the current database, with no automatic file access.
public struct BackupStatus: Sendable {
    public let receipt: BackupReceipt?
    public let changed: [BackupCategory]
    private let current: BackupInventory

    public init(workspace: URL) throws {
        let saved = try BackupReceipt.read(for: workspace)
        let snapshot = try BackupInventory.scan(workspace, copy: false)
        receipt = saved
        current = snapshot
        if let saved {
            changed = BackupCategory.allCases.filter { saved.inventory.entries[$0] != snapshot.entries[$0] }
        } else { changed = [] }
    }

    public func count(_ category: BackupCategory) -> Int { current.entries[category]?.count ?? 0 }
}
