import Foundation
import CryptoKit

/// The source is immutable. Row numbers identify logical CSV records, so
/// line breaks inside a quoted cell never shift later references.
public struct TableSource: Record {
    public static let kind = "tableSource"
    public static let byteLimit = 3 * 1024 * 1024
    public static let rowLimit = 10_000
    public static let cellLimit = 160_000

    public enum Separator: String, Codable, Sendable, CaseIterable {
        case comma, tab, semicolon
        public var title: String { rawValue.capitalized }
        fileprivate var byte: UInt8 {
            switch self {
            case .comma: return 44
            case .tab: return 9
            case .semicolon: return 59
            }
        }
    }

    public let id: UUID
    public let separator: Separator
    public let digest: String
    public let columns: [String]
    public let rows: [[String]]
    public let byteCount: Int

    public init(data: Data, separator: Separator = .comma) throws {
        guard !data.isEmpty && data.count <= Self.byteLimit else { throw DaymarkError("Choose a nonempty table up to 3 MB.") }
        guard !data.contains(0), String(data: data, encoding: .utf8) != nil else {
            throw DaymarkError("Use a UTF-8 text file. Export CSV or tab-separated text from your spreadsheet first.")
        }
        id = UUID()
        self.separator = separator
        byteCount = data.count
        digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let prefix = data.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        var parser = TableParser(bytes: Array(data.dropFirst(prefix)), separator: separator.byte)
        try parser.parse()
        columns = parser.names
        rows = parser.records
    }

    public static func read(_ url: URL) throws -> Data {
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw DaymarkError("Choose a local file.")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: byteLimit + 1) ?? Data()
        guard data.count <= byteLimit else { throw DaymarkError("Choose a table up to 3 MB.") }
        return data
    }

    public func column(_ name: String) throws -> Int {
        guard let index = columns.firstIndex(of: name) else { throw DaymarkError("Missing column “\(name)”. Check the headings.") }
        return index
    }
}

private struct TableParser {
    let bytes: [UInt8]
    let separator: UInt8
    var names = [String]()
    var records = [[String]]()
    var current = [String]()
    var field = [UInt8]()
    var row: Int { names.isEmpty ? 1 : records.count + 2 }

    mutating func parse() throws {
        var index = 0
        var quoted = false, closed = false, started = false
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            if quoted {
                if byte != 34 { field.append(byte) }
                else if index < bytes.count && bytes[index] == 34 { field.append(34); index += 1 }
                else { quoted = false; closed = true }
            } else if byte == separator {
                try finishField()
                started = true
                closed = false
            } else if byte == 13 || byte == 10 {
                if byte == 13 && index < bytes.count && bytes[index] == 10 { index += 1 }
                if started || !field.isEmpty || !current.isEmpty { try finishRow() }
                started = false
                closed = false
            } else if closed {
                throw DaymarkError("Unexpected text after the closing quote in record \(row).")
            } else if byte == 34 {
                guard field.isEmpty else { throw DaymarkError("Unexpected quote in record \(row). Quote the entire field.") }
                quoted = true
                started = true
            } else {
                field.append(byte)
                started = true
            }
            guard field.count <= 32_768 else { throw DaymarkError("A cell in record \(row) exceeds 32 KB.") }
        }
        guard !quoted else { throw DaymarkError("Missing closing quote in record \(row).") }
        if started || !field.isEmpty || !current.isEmpty { try finishRow() }
        guard !records.isEmpty else { throw DaymarkError("Include a header and at least one row of data.") }
    }

    mutating func finishField() throws {
        guard current.count < 64 else { throw DaymarkError("Keep at most 64 columns.") }
        current.append(String(decoding: field, as: UTF8.self))
        field.removeAll(keepingCapacity: true)
    }

    mutating func finishRow() throws {
        try finishField()
        if names.isEmpty {
            let headings = current.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard headings.allSatisfy({ !$0.isEmpty && $0.count <= 100 && !$0.contains(where: { $0.isNewline }) }),
                  Set(headings.map { $0.lowercased() }).count == headings.count else {
                throw DaymarkError("Use a different short name for every column in the first record.")
            }
            names = headings
        } else {
            guard current.count == names.count else {
                throw DaymarkError("Record \(row) has \(current.count) fields. The header has \(names.count). Check the separator and quotes.")
            }
            guard records.count < TableSource.rowLimit, (records.count + 1) * names.count <= TableSource.cellLimit else {
                throw DaymarkError("Use at most 10,000 rows and 160,000 cells.")
            }
            records.append(current)
        }
        current = []
    }
}
