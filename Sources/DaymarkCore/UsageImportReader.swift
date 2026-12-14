import Foundation
import CryptoKit
import Darwin

/// Parse each file in isolation. No filename, free text or arbitrary model label
/// can cross this boundary, including when a read or JSON decode fails.
struct UsageImportReader {
    private typealias Object = [String: Any]
    private struct Group: Hashable {
        let day: String
        let family: UsageImportFamily
    }
    private struct Count {
        var input = 0
        var output = 0
        func contains(_ other: Self) -> Bool { input >= other.input && output >= other.output }
    }
    private var identity: (AgentProvider, UUID)?
    private var messages: [UUID: (Group, Count)] = [:]
    private var groups = [Group: Count]()
    private var cumulative = Count()

    static func read(_ file: URL, remaining: inout Int) throws -> UsageImportRecord {
        let ext = file.pathExtension.lowercased()
        guard ["json", "jsonl"].contains(ext) else { throw UsageImportIssue.unsupported }
        guard file.isFileURL, file.host?.isEmpty != false else { throw UsageImportIssue.unavailable }
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        let fd = file.withUnsafeFileSystemRepresentation { path in
            path.map { open($0, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW) } ?? -1
        }
        guard fd >= 0 else { throw UsageImportIssue.unavailable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var metadata = stat()
        guard fstat(fd, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG else {
            throw UsageImportIssue.unavailable
        }
        let maximum = min(remaining, (ext == "json" ? 16 : 64) * 1024 * 1024)
        guard metadata.st_size <= maximum else { throw UsageImportIssue.tooLarge }
        remaining -= Int(metadata.st_size)
        guard let data = try? handle.read(upToCount: Int(metadata.st_size) + 1),
              data.count == metadata.st_size else { throw UsageImportIssue.unavailable }
        var reader = Self()
        if ext == "json" {
            let object = try Self.object(data)
            guard object["messages"] != nil else { throw UsageImportIssue.unsupported }
            try reader.consume(object)
        } else {
            var start = data.startIndex
            while start < data.endIndex {
                try Task.checkCancellation()
                let end = data[start...].firstIndex(of: 10) ?? data.endIndex
                let line = data[start..<end]
                guard line.count <= 8 * 1024 * 1024 else { throw UsageImportIssue.tooLarge }
                if !line.allSatisfy({ $0 == 13 || $0 == 32 || $0 == 9 }) {
                    try autoreleasepool { try reader.consume(Self.object(line)) }
                }
                start = end + 1
            }
        }
        return try reader.finish()
    }

    private static func object(_ data: Data) throws -> Object {
        guard let value = try? JSONSerialization.jsonObject(with: data) as? Object else {
            throw UsageImportIssue.invalid
        }
        return value
    }

    private mutating func consume(_ row: Object) throws {
        let type = row["type"] as? String
        let payload = row["payload"] as? Object
        let metadata = row["$set"] as? Object ?? row
        if type == "session_meta", let payload {
            // Copies of a parent history can include counters from before the fork.
            for field in ["forked_from_id", "history_base", "subagent_history_start_ordinal"] {
                if let marker = payload[field], !(marker is NSNull) { throw UsageImportIssue.fork }
            }
            try identify(.codex, payload["id"])
        } else if type == "event_msg", let payload, payload["type"] as? String == "token_count" {
            guard let info = payload["info"], !(info is NSNull) else { return }
            guard identity?.0 == .codex,
                  let usage = (info as? Object)?["total_token_usage"] as? Object else {
                throw UsageImportIssue.invalid
            }
            try codex(usage, at: row["timestamp"])
        } else if type == "assistant", let message = row["message"] as? Object,
                  let usage = message["usage"] as? Object {
            try claude(usage, message: message, row: row)
        } else if type == "gemini" {
            try gemini(row)
        } else if metadata["projectHash"] is String || row["$set"] != nil {
            if let session = metadata["sessionId"] { try identify(.geminiCLI, session) }
            if let messages = metadata["messages"] as? [Object] {
                for item in messages where item["type"] as? String == "gemini" {
                    try Task.checkCancellation()
                    try gemini(item)
                }
            }
        }
    }

    private mutating func identify(_ provider: AgentProvider, _ value: Any?) throws {
        let id = try Self.identifier(value)
        let canonical = UUID(uuidString: id)?.uuidString ?? id
        let key = Self.key([provider.rawValue, "session", canonical])
        if let identity, identity.1 != key { throw UsageImportIssue.invalid }
        identity = (provider, key)
    }

    private mutating func codex(_ usage: Object, at timestamp: Any?) throws {
        let value = Count(input: try Self.count(usage["input_tokens"]),
                          output: try Self.count(usage["output_tokens"]))
        guard value.contains(cumulative) else { throw UsageImportIssue.invalid }
        if value.input == cumulative.input, value.output == cumulative.output { return }
        let key = Group(day: try Self.day(timestamp), family: .codex)
        groups[key, default: Count()].input += value.input - cumulative.input
        groups[key, default: Count()].output += value.output - cumulative.output
        cumulative = value
    }

    private mutating func claude(_ usage: Object, message: Object, row: Object) throws {
        let count = Count(input: try Self.count(usage["input_tokens"]) +
                          Self.count(usage["cache_read_input_tokens"] ?? 0) +
                          Self.count(usage["cache_creation_input_tokens"] ?? 0),
                          output: try Self.count(usage["output_tokens"]))
        // Unmetered local notices may look like assistant messages but have no request ID.
        guard count.input + count.output > 0 else { return }
        try identify(.claude, row["sessionId"])
        let model = message["model"] as? String ?? ""
        let family = [UsageImportFamily.haiku, .opus, .sonnet].first {
            model.utf8.count <= 128 && model.hasPrefix("claude-") && model.split(separator: "-").contains(Substring($0.rawValue))
        } ?? .otherClaude
        let key = Self.key(["claude", "message", try Self.identifier(message["id"]),
                            try Self.identifier(row["requestId"])])
        try record(key, group: Group(day: Self.day(row["timestamp"]), family: family), count: count)
    }

    private mutating func gemini(_ item: Object) throws {
        guard let tokens = item["tokens"], !(tokens is NSNull) else { return }
        guard identity?.0 == .geminiCLI, let usage = tokens as? Object else { throw UsageImportIssue.invalid }
        let count = Count(input: try Self.count(usage["input"]) + Self.count(usage["tool"] ?? 0),
                          output: try Self.count(usage["output"]) + Self.count(usage["thoughts"] ?? 0))
        guard try Self.count(usage["total"]) == count.input + count.output else { throw UsageImportIssue.invalid }
        let model = item["model"] as? String ?? ""
        let family = [UsageImportFamily.neon, .carbon, .hydrogen, .argon].first {
            model == "gemini-4-\($0.rawValue)" || model == $0.rawValue
        } ?? .otherGemini
        let key = Self.key(["gemini-cli", "message", try Self.identifier(item["id"])])
        try record(key, group: Group(day: Self.day(item["timestamp"]), family: family), count: count)
    }

    private mutating func record(_ id: UUID, group: Group, count: Count) throws {
        guard count.input + count.output > 0 else { return }
        if let (first, old) = messages[id] {
            guard first.family == group.family else { throw UsageImportIssue.invalid }
            // Streaming Claude responses can repeat with the final output count.
            if old.contains(count) { return }
            guard count.contains(old) else { throw UsageImportIssue.invalid }
            messages[id] = (first, count)
        } else {
            guard messages.count < 100_000 else { throw UsageImportIssue.tooLarge }
            messages[id] = (group, count)
        }
    }

    private mutating func finish() throws -> UsageImportRecord {
        guard let (provider, id) = identity else { throw UsageImportIssue.unsupported }
        for (key, count) in messages.values {
            groups[key, default: Count()].input += count.input
            groups[key, default: Count()].output += count.output
        }
        guard !groups.isEmpty else { throw UsageImportIssue.noUsage }
        let cells = groups.map { key, value in
            UsageImportCell(day: key.day, family: key.family, input: value.input, output: value.output)
        }.sorted { ($0.day, $0.family.rawValue) < ($1.day, $1.family.rawValue) }
        return UsageImportRecord(id: id, provider: provider, cells: cells, messageKeys: Set(messages.keys))
    }

    private static func identifier(_ input: Any?) throws -> String {
        guard let value = input as? String, (1...256).contains(value.utf8.count),
              !value.contains(where: \.isWhitespace) else { throw UsageImportIssue.invalid }
        return value
    }

    private static func key(_ fields: [String]) -> UUID {
        let bytes = fields.map { "\($0.utf8.count):\($0)" }.joined().utf8
        return SHA256.hash(data: Data(bytes)).withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    private static func count(_ value: Any?) throws -> Int {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let count = Int(number.stringValue), (0...1_000_000_000_000).contains(count) else {
            throw UsageImportIssue.invalid
        }
        return count
    }

    // ISO8601FormatStyle accepts trailing text and normalizes impossible calendar dates.
    // Strict formatters prevent those records from silently moving to another UTC day.
    private static let seconds = dateFormatter(fractional: false)
    private static let fractions = dateFormatter(fractional: true)

    private static func dateFormatter(fractional: Bool) -> DateFormatter {
        let value = DateFormatter()
        value.locale = Locale(identifier: "en_US_POSIX")
        value.calendar = UsageImportSummary.calendar
        value.timeZone = .gmt
        value.isLenient = false
        value.dateFormat = "yyyy-MM-dd'T'HH:mm:ss" + (fractional ? ".SSS" : "") + "XXXXX"
        return value
    }

    private static func day(_ value: Any?) throws -> String {
        guard let raw = value as? String, (20...40).contains(raw.utf8.count),
              let date = (raw.contains(".") ? fractions : seconds).date(from: raw) else {
            throw UsageImportIssue.invalid
        }
        return AgentUsageReport.dayKey(date, calendar: UsageImportSummary.calendar)
    }
}
