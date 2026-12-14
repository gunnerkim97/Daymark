import CryptoKit
import Foundation

enum ArchiveCSV {
    static let header = [
        "daymark_csv", "title", "project", "day", "time", "duration_minutes", "deadline", "priority",
        "notes", "tags", "steps", "repeat", "reminder_minutes", "completed_at", "created_at", "id", "project_id", "next_id", "repeat_options"
    ]
    static let aliases = [
        "name": "title", "task": "title", "task_name": "title", "summary": "title", "content": "title", "제목": "title", "작업": "title",
        "project_name": "project", "프로젝트": "project",
        "scheduled_date": "day", "plan_date": "day", "start_date": "day", "date": "day", "날짜": "day",
        "start_time": "time", "시간": "time", "minutes": "duration_minutes", "duration": "duration_minutes", "estimate": "duration_minutes",
        "due": "deadline", "due_date": "deadline", "마감일": "deadline", "우선순위": "priority",
        "description": "notes", "detail": "notes", "메모": "notes", "labels": "tags", "태그": "tags",
        "checklist": "steps", "subtasks": "steps", "recurrence": "repeat", "reminder": "reminder_minutes",
        "done": "completed", "status": "completed", "완료": "completed", "task_id": "id"
    ]

    /// Quote every cell, escape embedded quotes and treat spreadsheet formula
    /// markers as literal text. Escape a leading apostrophe too, so a marked
    /// Daymark row can reverse the conversion without touching other CSV files.
    static func cell(_ value: String) -> String {
        let leading = value.unicodeScalars.drop(while: {
            CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) || $0.properties.generalCategory == .format
        }).first
        let formula = leading.map { "=+-@＝＋－＠".unicodeScalars.contains($0) } ?? false
        let marker = value.first == "'" || formula || value.utf8.first.map { [9,10,13].contains($0) } == true
        let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"" + (marker ? "'" : "") + escaped + "\""
    }

    static func encode(tasks: [WorkItem], projects: [Project]) throws -> Data {
        let names = Dictionary(projects.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let dates = ISO8601DateFormatter()
        let encoder = Database.encoder()
        let calendar = Calendar(identifier: .gregorian)
        func day(_ date: Date?) -> String { date.map { AgentUsageReport.dayKey($0, calendar: calendar) } ?? "" }
        var result = Data(("\u{FEFF}" + header.map(cell).joined(separator: ",") + "\r\n").utf8)
        for task in tasks {
            let tags = String(decoding: try encoder.encode(task.tags), as: UTF8.self)
            let steps = String(decoding: try encoder.encode(task.steps), as: UTF8.self)
            let project = task.projectID.flatMap { names[$0] } ?? ""
            let time = task.minute.map { String(format: "%02d:%02d", $0 / 60, $0 % 60) } ?? ""
            let options = try task.recurrence.map { String(decoding: try encoder.encode($0), as: UTF8.self) } ?? ""
            let row = [
                "1", task.title, project, day(task.day), time, String(task.duration), day(task.deadline), String(task.priority),
                task.notes, tags, steps, task.repetition.rawValue, task.reminder.map(String.init) ?? "",
                task.completedAt.map(dates.string(from:)) ?? "", dates.string(from: task.createdAt),
                task.id.uuidString, task.projectID?.uuidString ?? "", task.nextID?.uuidString ?? "", options
            ]
            guard row.allSatisfy({ $0.utf8.count <= 8_388_608 && !$0.utf8.contains(0) }) else {
                throw DaymarkError("A task contains text that cannot fit in a CSV cell. Export Workspace JSON instead.")
            }
            result.append(contentsOf: (row.map(cell).joined(separator: ",") + "\r\n").utf8)
            guard result.count <= ArchiveIO.maximumBytes else { throw DaymarkError("This task list exceeds 64 MB.") }
        }
        return result
    }

    private static func stableID(_ key: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data(("daymark.csv.v1/" + key).utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x80
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return bytes.withUnsafeBytes { NSUUID(uuidBytes: $0.bindMemory(to: UInt8.self).baseAddress!) as UUID }
    }

    static func decode(_ data: Data, existing: ArchiveContent, ignored: inout [String]) throws -> ArchiveContent {
        let known = Set(header + ["completed"])
        var mapping = [String]()
        var result = ArchiveContent()
        var seenRows = [UUID: Int]()
        var projectNames = Dictionary(grouping: existing.projects, by: { $0.name.archiveTrimmed.lowercased() })
        var projectIDs = Set(existing.projects.map(\.id))
        var newNames = [UUID: String]()
        let saved = Dictionary(existing.tasks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        let calendar = Calendar(identifier: .gregorian)
        let dates = ArchiveIO.timestampFormatter()
        let decoder = ArchiveIO.archiveDecoder()
        let encoder = Database.encoder()
        var ignoredHeaders = [String]()
        try parseRows(data) { values, record in
            if mapping.isEmpty {
                var mapped = Set<String>()
                for column in values {
                    let key = column.archiveTrimmed.lowercased().split { $0.isWhitespace || $0 == "-" }.joined(separator: "_")
                    let name = aliases[key] ?? key
                    guard known.contains(name) else {
                        ignoredHeaders.append(String(column.prefix(50)))
                        mapping.append("")
                        continue
                    }
                    guard mapped.insert(name).inserted else { throw DaymarkError("More than one column maps to \(name).") }
                    mapping.append(name)
                }
                guard mapped.contains("title") else { throw DaymarkError("Add a title, task or name column to the first row.") }
                return
            }
            func invalid(_ field: String) -> DaymarkError { DaymarkError("Check \(field) in CSV record \(record).") }
            guard values.count == mapping.count else { throw invalid("the number of columns") }
            var row = [String: String]()
            let native = mapping.firstIndex(of: "daymark_csv").map { values[$0] }
            guard native == nil || native == "1" else { throw invalid("daymark_csv version") }
            for (key, raw) in zip(mapping, values) where !key.isEmpty {
                row[key] = native != nil && raw.hasPrefix("'") ? String(raw.dropFirst()) : raw
            }
            func field(_ key: String) -> String { row[key]?.archiveTrimmed ?? "" }
            func uuid(_ key: String) throws -> UUID? {
                guard !field(key).isEmpty else { return nil }
                guard let value = UUID(uuidString: field(key)) else { throw invalid(key) }
                return value
            }
            func day(_ key: String) throws -> Date? {
                let raw = field(key)
                guard !raw.isEmpty else { return nil }
                guard let date = TaskCapture.date(raw, calendar: calendar) else {
                    throw invalid(key + " (use YYYY-MM-DD)")
                }
                return date
            }
            func instant(_ key: String) throws -> Date? {
                guard !field(key).isEmpty else { return nil }
                guard let value = dates.date(from: field(key)) else { throw invalid(key + " (use ISO 8601)") }
                return value
            }
            guard !field("title").isEmpty else { throw invalid("the task title") }
            var item = WorkItem(title: row["title"] ?? "")
            if let id = try uuid("id") { item.id = id }
            else {
                let fingerprint = stableID("row/" + String(decoding: try encoder.encode(row), as: UTF8.self))
                let occurrence = seenRows[fingerprint, default: 0]
                item.id = stableID("task/\(fingerprint)/\(occurrence)")
                seenRows[fingerprint] = occurrence + 1
            }
            let old = saved[item.id]
            item.createdAt = try instant("created_at") ?? old?.createdAt ?? now
            item.day = try day("day")
            item.deadline = try day("deadline")
            item.completedAt = try instant("completed_at")
            item.nextID = try uuid("next_id")
            item.notes = row["notes"] ?? ""
            switch field("completed").lowercased() {
            case "": break
            case "true", "yes", "1", "complete", "completed", "done", "완료":
                item.completedAt = item.completedAt ?? old?.completedAt ?? now
            case "false", "no", "0", "open", "in progress", "pending", "todo", "미완료":
                guard item.completedAt == nil else { throw invalid("conflicting completion fields") }
            default: throw invalid("completion status")
            }
            if !field("time").isEmpty {
                let parts = field("time").split(separator: ":", omittingEmptySubsequences: false)
                guard item.day != nil, parts.count == 2, parts[1].count == 2, (1...2).contains(parts[0].count),
                      parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
                      let hour = Int(parts[0]), let minute = Int(parts[1]), (0..<24).contains(hour), (0..<60).contains(minute)
                else { throw invalid("day and time (use HH:mm)") }
                item.minute = hour * 60 + minute
            }
            if !field("duration_minutes").isEmpty {
                let raw = field("duration_minutes").lowercased()
                let unit = raw.hasSuffix("h") ? 60 : 1
                let digits = (unit > 1 || raw.hasSuffix("m")) ? String(raw.dropLast()) : raw
                guard let value = Int(digits), (1...(1440 / unit)).contains(value) else { throw invalid("duration") }
                item.duration = value * unit
            }
            if !field("reminder_minutes").isEmpty {
                guard let value = Int(field("reminder_minutes")), (0...10080).contains(value) else { throw invalid("reminder_minutes") }
                item.reminder = value
            }
            let priority = field("priority").lowercased()
            let ranks = ["": 0, "none": 0, "low": 1, "medium": 2, "high": 3, "p1": 3, "p2": 2, "p3": 1, "p4": 0]
            guard let rank = ranks[priority] ?? Int(priority), (0...3).contains(rank) else { throw invalid("priority") }
            item.priority = rank
            if !field("repeat").isEmpty {
                guard let rule = Repetition(rawValue: field("repeat").lowercased()) else { throw invalid("repeat") }
                item.repetition = rule
            }
            if !field("repeat_options").isEmpty {
                guard let options = try? decoder.decode(Recurrence.self, from: Data(field("repeat_options").utf8)) else {
                    throw invalid("the repeat_options object")
                }
                try options.validate(for: item.repetition)
                item.recurrence = options
            }
            let tags = field("tags")
            if tags.hasPrefix("[") {
                guard let list = try? decoder.decode([String].self, from: Data(tags.utf8)) else { throw invalid("the tags array") }
                item.tags = list
            } else { item.tags = LibraryDocuments.tags(tags.replacingOccurrences(of: ";", with: ",")) }
            let steps = field("steps")
            if steps.hasPrefix("[") && !["[ ]", "[x]", "[X]"].contains(where: steps.hasPrefix) {
                guard let list = try? decoder.decode([Step].self, from: Data(steps.utf8)) else { throw invalid("the steps array") }
                item.steps = list
            } else {
                let parts = steps.split { $0 == "|" || $0.isNewline }
                guard parts.count <= 5000 else { throw invalid("the number of steps") }
                for (index, part) in parts.enumerated() {
                    let raw = String(part).archiveTrimmed
                    let done = raw.lowercased().hasPrefix("[x]")
                    let name = done || raw.hasPrefix("[ ]") ? String(raw.dropFirst(3)).archiveTrimmed : raw
                    var step = Step(title: name)
                    step.isDone = done
                    step.id = stableID("step/\(item.id)/\(index)")
                    item.steps.append(step)
                }
            }
            let name = field("project")
            let key = name.lowercased()
            var projectID = try uuid("project_id")
            if projectID == nil && !name.isEmpty {
                let matches = projectNames[key] ?? []
                guard matches.count <= 1 else { throw invalid("the ambiguous project name (add project_id)") }
                projectID = matches.first?.id ?? stableID("project/" + key)
            }
            if let id = projectID, !name.isEmpty, !projectIDs.contains(id) {
                var project = Project(name: name)
                project.createdAt = now
                project.id = id
                result.projects.append(project)
                projectNames[key, default: []].append(project)
                projectIDs.insert(id)
                newNames[id] = key
            } else if let id = projectID, !name.isEmpty, let oldName = newNames[id], oldName != key {
                throw invalid("inconsistent names for one project_id")
            }
            item.projectID = projectID
            result.tasks.append(item)
            guard result.count <= ArchiveIO.maximumRecords else { throw DaymarkError("The CSV exceeds 50,000 records.") }
        }
        guard !mapping.isEmpty else { throw DaymarkError("The CSV has no header row.") }
        ignored = ignoredHeaders
        return result
    }

    private enum Position { case start, plain, quoted, closed }

    /// Parse UTF-8 directly. A newline inside quotes belongs to its cell,
    /// including when Swift would otherwise group CRLF as a single character.
    private static func parseRows(_ data: Data, receive: ([String], Int) throws -> Void) throws {
        var position = Position.start
        var fields = [String](), bytes = [UInt8]()
        var skipLF = false, number = 1
        func finishCell() throws {
            guard fields.count < 100, let value = String(bytes: bytes, encoding: .utf8) else {
                throw DaymarkError("Use UTF-8 CSV with at most 100 columns.")
            }
            fields.append(value)
            bytes.removeAll(keepingCapacity: true)
            position = .start
        }
        func finishRow() throws {
            try finishCell()
            if fields.count > 1 || !fields[0].archiveTrimmed.isEmpty {
                try receive(fields, number)
                number += 1
            }
            fields.removeAll(keepingCapacity: true)
        }
        let start = data.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        for byte in data.dropFirst(start) {
            if skipLF { skipLF = false; if byte == 10 { continue } }
            if byte == 0 { throw DaymarkError("Save your CSV as UTF-8 text.") }
            if position == .quoted {
                if byte == 34 { position = .closed } else { bytes.append(byte) }
            } else if byte == 13 || byte == 10 {
                try finishRow()
                skipLF = byte == 13
            } else if byte == 44 {
                try finishCell()
            } else if byte == 34 && (position == .closed || position == .start) {
                if position == .closed { bytes.append(34) }
                position = .quoted
            } else if position == .closed || byte == 34 {
                throw DaymarkError("Check quotation marks in CSV record \(number).")
            } else {
                position = .plain
                bytes.append(byte)
            }
            if bytes.count > 8_388_608 { throw DaymarkError("A CSV cell exceeds 8 MB.") }
        }
        guard position != .quoted else { throw DaymarkError("Close the quoted cell in CSV record \(number).") }
        if !fields.isEmpty || !bytes.isEmpty || position != .start { try finishRow() }
    }
}

private extension String {
    var archiveTrimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
