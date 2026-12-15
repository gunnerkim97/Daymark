import Foundation

public enum LibraryDocuments {
    private static func matches(_ stored: Note?, _ snapshot: Note?) throws -> Bool {
        if stored == snapshot { return true }
        // The database's ISO 8601 encoding discards subsecond precision. A note inserted by
        // another Swift caller may still carry fractions until its next reload.
        return try Database.encoder().encode(stored) == Database.encoder().encode(snapshot)
    }

    /// Promote an explicitly chosen website to a clickable source. Never launch local paths,
    /// pasted custom schemes, or URLs with embedded credentials.
    public static func website(_ text: String?) -> URL? {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, !raw.contains(where: { $0.isWhitespace }),
              let parts = URLComponents(string: raw),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil else { return nil }
        return parts.url
    }

    public static func tags(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(whereSeparator: { $0 == "," || $0 == "，" || $0.isNewline }).compactMap {
            let value = String($0.trimmingCharacters(in: .whitespaces).drop(while: { $0 == "#" }))
                .trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, seen.insert(value.lowercased()).inserted else { return nil }
            return value
        }
    }

#if !os(iOS)
    /// Optimistic conflict detection protects unsaved human edits against background writers.
    /// Copying a draft to a new ID is always available to the editor.
    public static func save(_ note: Note, replacing original: Note?, in db: Database) throws {
        try db.transaction {
            guard try matches(db.get(Note.self, id: note.id), original) else {
                throw DaymarkError("This note changed elsewhere. Save a copy to keep your draft.")
            }
            if let original, let decision = original.decision {
                let reserved = Set(decision.sources.map(\.id) + [decision.previousID].compactMap { $0 })
                let attached = reserved.intersection(original.links)
                guard note.decision == decision, note.title == original.title, note.body == original.body,
                      attached.isSubset(of: Set(note.links)) else {
                    throw DaymarkError("Record a new decision to preserve the previous reasoning and evidence.")
                }
            }
            var item = note
            item.discardAbsentChoices()
            item.title = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !item.title.isEmpty else { throw DaymarkError("Enter a title.") }
            if let raw = note.sourceURL, raw != original?.sourceURL, website(raw) == nil {
                throw DaymarkError("Enter a full HTTP or HTTPS address for the source.")
            }
            if let taskID = note.taskID, try db.get(WorkItem.self, id: taskID) == nil {
                throw DaymarkError("This task was deleted. Choose a different task or remove the link.")
            }
            var seen = Set([note.id])
            item.links = try note.links.filter { id in
                guard seen.insert(id).inserted else { return false }
                return try db.get(Note.self, id: id) != nil
            }
            if let previous = original?.digest, previous != item.digest {
                try db.delete(ReadingReceipt.self, id: item.id)
            }
            item.updatedAt = Date()
            try db.save(item)
        }
    }

    public static func delete(_ note: Note, in db: Database) throws {
        try db.transaction {
            guard try matches(db.get(Note.self, id: note.id), note) else {
                throw DaymarkError("This note changed since you opened it. Review it before deleting.")
            }
            for var referring in try db.all(Note.self) where referring.links.contains(note.id) {
                referring.links.removeAll { $0 == note.id }
                try db.save(referring)
            }
            if note.digest != nil { try db.delete(ReadingReceipt.self, id: note.id) }
            try db.delete(Note.self, id: note.id)
        }
    }

    public static func createTask(for note: Note, title: String, in db: Database) throws -> WorkItem {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DaymarkError("Enter a task name.") }
        return try db.transaction {
            guard var item = try db.get(Note.self, id: note.id), try matches(item, note) else {
                throw DaymarkError("This note changed elsewhere. Reopen it before creating the task.")
            }
            if let taskID = item.taskID, try db.get(WorkItem.self, id: taskID) != nil {
                throw DaymarkError("This note already has a task.")
            }
            var task = WorkItem(title: trimmed)
            task.tags = item.tags
            task.notes = website(item.sourceURL)?.absoluteString ?? ""
            item.taskID = task.id
            item.updatedAt = Date()
            try db.storeTask(task)
            try db.save(item)
            return task
        }
    }

    /// Generate portable Markdown. Metadata is a flat YAML mapping with JSON-formatted values.
    /// The note body follows the closing delimiter byte for byte.
    public static func markdown(_ note: Note) throws -> String {
        var header = note
        header.body = ""
        let json = try Database.encoder().encode(header)
        guard var fields = try JSONSerialization.jsonObject(with: json) as? [String: Any] else {
            throw DaymarkError("Could not encode the note metadata.")
        }
        fields.removeValue(forKey: "body")
        var lines = ["---", "daymark: 1"]
        for key in fields.keys.sorted() {
            guard let value = fields[key] else { continue }
            let encoded = try JSONSerialization.data(withJSONObject: value,
                                                     options: [.fragmentsAllowed, .withoutEscapingSlashes])
            lines.append("\(key): " + String(decoding: encoded, as: UTF8.self))
        }
        return lines.joined(separator: "\n") + "\n---\n" + note.body
    }

    public static func parse(_ text: String, filename: String) throws -> Note {
        let input = text.hasPrefix("\u{feff}") ? String(text.dropFirst()) : text
        guard !input.contains("\0") else { throw DaymarkError("The file \(filename) contains binary data.") }
        let start = "---\ndaymark: 1\n"
        if input.hasPrefix(start) || input.hasPrefix("---\r\ndaymark: 1\r\n") {
            let invalid = DaymarkError("Could not read the Daymark metadata in \(filename).")
            let body = input.dropFirst(start.count)
            guard let end = body.range(of: "\n---\n") ?? body.range(of: "\r\n---\r\n") else { throw invalid }
            let values = body[..<end.lowerBound].split(whereSeparator: \.isNewline)
            var fields = [String: Any]()
            for line in values {
                guard let separator = line.firstIndex(of: ":") else { throw invalid }
                let key = String(line[..<separator])
                guard fields[key] == nil else { throw invalid }
                let raw = line[line.index(after: separator)...]
                guard let value = try? JSONSerialization.jsonObject(with: Data(raw.utf8),
                                                                   options: .fragmentsAllowed) else { throw invalid }
                fields[key] = value
            }
            fields["body"] = String(body[end.upperBound...])
            let json = try JSONSerialization.data(withJSONObject: fields)
            guard let note = try? Database.decoder().decode(Note.self, from: json), note.validReferenceChoices,
                  !note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw invalid }
            return note
        }

        // Preserve arbitrary Markdown (including another app's front matter) verbatim.
        let first = input.prefix(1024).split(whereSeparator: \.isNewline).first
        let heading = first?.hasPrefix("# ") == true ? first?.dropFirst(2).trimmingCharacters(in: .whitespaces) : nil
        let base = URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent
        let title = [heading ?? "", base, "Imported note"].first(where: { !$0.isEmpty }) ?? "Imported note"
        var note = Note(title: title, body: input)
        note.origin = "Markdown"
        return note
    }

    public static func filename(for note: Note) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\?*<>|\"").union(.controlCharacters)
        let value = note.title.components(separatedBy: forbidden).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespacesAndNewlines))
        // Leave enough room for decomposed file names on filesystems with a 255 byte limit.
        var clean = ""
        for char in value.prefix(64) {
            guard (clean + String(char)).decomposedStringWithCanonicalMapping.utf8.count <= 175 else { break }
            clean.append(char)
        }
        return "\(clean.isEmpty ? "Note" : clean) - \(note.id.uuidString.prefix(8)).md"
    }

    /// Export to a fresh directory so no existing user files are overwritten by bulk export.
    public static func export(_ notes: [Note], to directory: URL) throws -> URL {
        let folder = directory.appendingPathComponent("Daymark notes \(UUID().uuidString.prefix(8))", isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            for note in notes {
                let destination = folder.appendingPathComponent(filename(for: note))
                try Data(markdown(note).utf8).write(to: destination, options: .withoutOverwriting)
            }
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
        return folder
    }

    public static func read(_ urls: [URL]) throws -> [Note] {
        let megabyte = 1_048_576
        var remainingBytes = 32 * megabyte
        return try urls.map { url in
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            let limit = min(4 * megabyte, remainingBytes)
            let data = try file.read(upToCount: limit + 1) ?? Data()
            guard data.count <= limit else {
                throw DaymarkError("Choose files up to 4 MB each and 32 MB in total.")
            }
            remainingBytes -= data.count
            guard let text = String(data: data, encoding: .utf8) else {
                throw DaymarkError("Save \(url.lastPathComponent) as UTF-8 text, then try again.")
            }
            return try parse(text, filename: url.lastPathComponent)
        }
    }

    /// Idempotent for exported notes. Existing IDs always win, including edits made since export.
    /// Retain UUIDs in links so a later import of another file can resolve them.
    public static func insert(_ notes: [Note], in db: Database) throws -> [UUID] {
        try db.transaction {
            var added: [UUID] = []
            for var note in notes where try db.get(Note.self, id: note.id) == nil {
                if let taskID = note.taskID, try db.get(WorkItem.self, id: taskID) == nil { note.taskID = nil }
                try db.save(note)
                added.append(note.id)
            }
            return added
        }
    }
#endif
}
