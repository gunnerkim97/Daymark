import Foundation
import CryptoKit

/// Results of a real insert and read-back in an empty, isolated workspace.
public struct BackupRecovery: Sendable {
    public let counts: [ArchiveSection: Int]
    public var total: Int { counts.values.reduce(0, +) }
    public let unresolved: Int
    public let conflicts: Int
    public let skippedTimers: Int
    public let skippedRunLinks: Int

    init(_ data: Data, format: ArchiveFormat) throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Trial.sqlite"))
        let preview = try ArchiveIO.preview(data, format: format, in: db)
        try Task.checkCancellation()
        if preview.additions > 0 { try preview.merge() }
        let restored = try ArchiveIO.workspace(in: db)
        counts = restored.counts
        conflicts = preview.counts.reduce(0) { $0 + $1.conflicts }
        skippedTimers = preview.skippedTimers
        skippedRunLinks = preview.ignoredRunLinks
        unresolved = restored.unresolvedLinks(in: Set(ArchiveSection.allCases))
        guard preview.counts.allSatisfy({ restored.counts[$0.id, default: 0] == $0.added }),
              total == preview.additions else {
            throw DaymarkError("Recovered record counts did not match the file. Check another copy.")
        }
    }
}

public struct BackupReport: Sendable {
    public let format: ArchiveFormat
    public let digest: String
    public let bytes: Int
    public let checkedAt: Date
    public let recovery: BackupRecovery?
    public let limitation: String?

    public enum Comparison: Sendable { case empty, invalid, different, match }

    /// A transfer can span accounts or devices. Accept a digest copied as two
    /// lines, while rejecting malformed text and all abbreviated checksums.
    public func compare(_ reference: String) -> Comparison {
        guard reference.utf8.count <= 256 else { return .invalid }
        let compact = reference.utf8.filter { ![9, 10, 13, 32].contains($0) }
        guard !compact.isEmpty else { return .empty }
        guard compact.count == 64, compact.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }) else { return .invalid }
        return String(decoding: compact, as: UTF8.self).lowercased() == digest ? .match : .different
    }
}

public struct BackupSaved: Sendable {
    public let report: BackupReport
    public let receiptSaved: Bool
}

public enum BackupFiles {
    /// A verified snapshot comes from VACUUM INTO, including committed WAL
    /// updates. Finish the copy privately before making the final name visible.
    public static func save(from db: Database, to destination: URL) throws -> BackupSaved {
        let files = FileManager.default
        try checkLocation(destination, separateFrom: db.url)
        guard !files.fileExists(atPath: destination.path) else {
            throw DaymarkError("Choose a new backup filename. Existing backups stay intact.")
        }
        let directory = destination.deletingLastPathComponent().appendingPathComponent(".\(UUID())", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }
        let draft = directory.appendingPathComponent("Snapshot.sqlite")
        try db.backup(to: draft)
        let inventory = try BackupInventory.scan(draft, copy: true)
        let snapshot = try ReadFile(draft, allowLarge: true)
        guard snapshot.format == .sqlite else { throw DaymarkError("The snapshot is incomplete. Save a new backup.") }

        // A full database is still valuable if its portable records cannot be
        // imported by this version. Make the limitation explicit and preserve
        // the previous receipt if a supported-size recovery actually failed.
        let report: BackupReport
        var saveReceipt = true
        if let data = snapshot.contents {
            do {
                report = try snapshot.report(recovery: BackupRecovery(data, format: .sqlite))
            } catch is CancellationError { throw CancellationError() }
            catch {
                saveReceipt = false
                report = snapshot.report(limitation: "The database passed its integrity check. Selective recovery failed. \(error.localizedDescription)")
            }
        } else {
            report = snapshot.report(limitation: largeFile)
        }
        try Task.checkCancellation()
        try files.moveItem(at: draft, to: destination)
        guard let written = try? ReadFile(destination, allowLarge: true, keepContents: false),
              written.digest == snapshot.digest, written.bytes == snapshot.bytes else {
            throw DaymarkError("The backup was written but could not be confirmed. Keep the original and verify the file.")
        }

        if saveReceipt {
            let receipt = BackupReceipt(report: report, inventory: inventory)
            do { try receipt.persist(for: db.url) } catch { saveReceipt = false }
        }
        return BackupSaved(report: report, receiptSaved: saveReceipt)
    }

    /// Only the selected bytes and a private throwaway database are used for
    /// the trial. Checking an older file cannot supersede the local receipt.
    public static func verify(_ file: URL, workspace: URL) throws -> BackupReport {
        try checkLocation(file, separateFrom: workspace)
        let prior = try? BackupReceipt.read(for: workspace)
        let snapshot = try ReadFile(file, allowLarge: prior.map { $0.bytes == fileSize(file) } ?? false)
        if let data = snapshot.contents {
            return try snapshot.report(recovery: BackupRecovery(data, format: snapshot.format))
        }
        guard snapshot.format == .sqlite, prior?.digest == snapshot.digest else { throw DaymarkError(largeFile) }
        return snapshot.report(limitation: largeFile)
    }

    /// Require the exact byte sequence the user just reviewed. The normal
    /// import preview still compares records against the real destination and
    /// asks for confirmation before any write.
    public static func preview(_ file: URL, reviewed: BackupReport, in db: Database) throws -> ArchivePreview {
        try checkLocation(file, separateFrom: db.url)
        guard reviewed.recovery != nil else { throw DaymarkError("This file has no tested import.") }
        let snapshot = try ReadFile(file)
        guard let data = snapshot.contents, snapshot.digest == reviewed.digest, snapshot.format == reviewed.format else {
            throw DaymarkError("The file changed after verification. Check it again before importing.")
        }
        return try ArchiveIO.preview(data, format: reviewed.format, in: db)
    }

    private static let largeFile = "Selective recovery accepts files up to 64 MiB. Export smaller Workspace JSON files by category. Larger backups can only be matched against this Mac’s last verified copy."

    public static func checkLocation(_ file: URL, separateFrom workspace: URL) throws {
        guard file.isFileURL, workspace.isFileURL else {
            throw DaymarkError("Choose a local file.")
        }
        let active = workspace.resolvingSymlinksInPath().path
        let resolved = file.resolvingSymlinksInPath().path
        let protected = [active, active + "-wal", active + "-shm", active + "-journal", BackupReceipt.location(for: workspace).path]
        func sameFile(_ path: String) -> Bool {
            var a = stat(), b = stat()
            return stat(resolved, &a) == 0 && stat(path, &b) == 0 && a.st_dev == b.st_dev && a.st_ino == b.st_ino
        }
        guard !protected.contains(where: { $0 == resolved || sameFile($0) }) else {
            throw DaymarkError("Choose a file separate from your working database and its support files.")
        }
    }

    private static func fileSize(_ file: URL) -> Int? {
        var info = stat()
        guard stat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return Int(info.st_size)
    }

    private struct ReadFile {
        let digest: String
        let format: ArchiveFormat
        let bytes: Int
        let contents: Data?

        init(_ file: URL, allowLarge: Bool = false, keepContents: Bool = true) throws {
            // A URL may outlive an atomic file replacement. Read fresh metadata
            // from the exact descriptor used for hashing.
            guard let length = fileSize(file), length > 0 else {
                throw DaymarkError("Choose a nonempty Daymark backup or Workspace JSON file.")
            }
            guard allowLarge || length <= ArchiveIO.maximumBytes else { throw DaymarkError(largeFile) }
            let stream = try FileHandle(forReadingFrom: file)
            defer { try? stream.close() }
            var before = stat()
            let changed = DaymarkError("The file changed during verification. Try again.")
            guard fstat(stream.fileDescriptor, &before) == 0, before.st_size == length,
                  before.st_mode & S_IFMT == S_IFREG else { throw changed }
            var data: Data? = keepContents && length <= ArchiveIO.maximumBytes ? Data() : nil
            var hash = SHA256()
            var count = 0
            var prefix = Data()
            while let chunk = try stream.read(upToCount: 1_048_576), !chunk.isEmpty {
                try Task.checkCancellation()
                if prefix.count < 16 { prefix.append(chunk.prefix(16 - prefix.count)) }
                count += chunk.count
                if count > length { break }
                hash.update(data: chunk)
                data?.append(chunk)
            }
            var after = stat()
            guard count == length, stat(file.path, &after) == 0,
                  after.st_size == before.st_size, before.st_ino == after.st_ino, after.st_dev == before.st_dev,
                  after.st_mtimespec.tv_sec == before.st_mtimespec.tv_sec,
                  after.st_mtimespec.tv_nsec == before.st_mtimespec.tv_nsec else { throw changed }
            format = prefix == Data("SQLite format 3\0".utf8) ? .sqlite : .json
            contents = data
            bytes = count
            digest = hash.finalize().backupHex
        }

        func report(recovery: BackupRecovery? = nil, limitation: String? = nil) -> BackupReport {
            BackupReport(format: format, digest: digest, bytes: bytes,
                         checkedAt: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)),
                         recovery: recovery, limitation: limitation)
        }
    }
}
