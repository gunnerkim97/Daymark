import Foundation

extension ArchiveIO {
    // ISO8601DateFormatter also accepts suffixes and normalizes invalid leap
    // days. Require whole-second timestamps with a zone, as stored by Daymark.
    static func timestampFormatter() -> DateFormatter {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.calendar = Calendar(identifier: .gregorian)
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "yyyy-MM-dd'T'HH:mm:ssXXXXX"
        parser.isLenient = false
        return parser
    }

    static func archiveDecoder() -> JSONDecoder {
        let decoder = Database.decoder()
        decoder.dateDecodingStrategy = .formatted(timestampFormatter())
        return decoder
    }
}

extension ArchiveContent {
    /// Validate the complete input before computing additions. In particular,
    /// no malformed ID arrays should reach SwiftUI ForEach or the graph index.
    func validate() throws {
        guard format == "daymark.workspace", version == 1 else {
            throw DaymarkError("Choose a Daymark workspace archive in format version 1.")
        }
        guard count <= ArchiveIO.maximumRecords else {
            throw DaymarkError("Import up to 50,000 records at once.")
        }
        let ids = identifiers.values.reduce(into: Set<UUID>()) { $0.formUnion($1) }
        guard ids.count == count else { throw DaymarkError("This file contains duplicate record IDs.") }

        func validTitle(_ value: String, limit: Int = 8192) -> Bool {
            !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                value.count <= limit && !value.contains("\0")
        }
        func validDate(_ value: Date?) -> Bool {
            guard let value else { return true }
            let calendar = Calendar(identifier: .gregorian)
            return calendar.component(.era, from: value) == 1 && (1...9999).contains(calendar.component(.year, from: value))
        }
        func validTags(_ tags: [String]) -> Bool {
            tags.count <= 1000 && tags.allSatisfy { $0.utf8.count <= 4096 && !$0.contains("\0") }
        }
        func validSite(_ value: String?) -> Bool {
            guard let value else { return true }
            return value.utf8.count <= 16_384 && LibraryDocuments.website(value) != nil
        }
        func issue(_ type: String, _ index: Int) -> DaymarkError {
            DaymarkError("Check \(type) \(index + 1) for invalid text, dates, links or values outside the supported range.")
        }
        try validatePlanning()
        for recording in listening { try recording.validate() }
        for (index, row) in canvases.enumerated() {
            try row.validate()
            guard validDate(row.updatedAt), row.versions.allSatisfy({ validDate($0.savedAt) }) else {
                throw issue("canvas", index)
            }
        }
        for (index, row) in goals.enumerated() {
            try row.validate()
            guard validDate(row.start), validDate(row.end), row.checkIns.allSatisfy({ validDate($0.day) }) else {
                throw issue("goal", index)
            }
        }
        for row in transforms { try row.validate() }
        for row in rehearsal { try row.validate() }
        for entry in diary { try entry.validate() }
        for row in shows { try row.validate() }
        for (index, row) in manuscripts.enumerated() {
            try row.draft.validate()
            guard validDate(row.updatedAt) else { throw issue("manuscript", index) }
        }
        for row in people { try row.validate() }
        for (index, row) in habits.enumerated() {
            try row.validate()
            guard row.goals.allSatisfy({ validDate($0.from) }), row.logs.allSatisfy({ validDate($0.day) })
            else { throw issue("habit", index) }
        }
        for (index, row) in bookmarks.enumerated() {
            try row.validate()
            guard validDate(row.savedAt), validDate(row.snapshot.day), validDate(row.snapshot.deadline) else {
                throw issue("task bookmark", index)
            }
        }
        for (index, row) in projects.enumerated() {
            try RoadmapMilestone.validate(row.milestones ?? [])
            guard validTitle(row.name), validDate(row.createdAt), row.tint.utf8.count <= 80,
                  row.details.utf8.count <= 4_194_304 else { throw issue("project", index) }
        }
        for (index, row) in tasks.enumerated() {
            try TaskDependencies.validateLinks(of: row)
            try row.recurrence?.validate(for: row.repetition)
            guard validDate(row.recurrence?.until), validDate(row.recurrence?.adjustment?.day) else {
                throw issue("task repeat", index)
            }
            guard validTitle(row.title), validTags(row.tags), row.notes.utf8.count <= 4_194_304,
                  validDate(row.day), validDate(row.deadline), validDate(row.completedAt), validDate(row.createdAt),
                  (1...1440).contains(row.duration), (0...3).contains(row.priority),
                  (row.minute.map { row.day != nil && (0...1439).contains($0) } ?? true),
                  (row.reminder.map { (0...10080).contains($0) } ?? true),
                  row.part?.valid(for: row.id) != false, row.nextID != row.id, row.steps.count <= 5_000, Set(row.steps.map(\.id)).count == row.steps.count,
                  row.steps.allSatisfy({ validTitle($0.title) }) else { throw issue("task", index) }
        }
        if tasks.contains(where: { !$0.waitsFor.isEmpty }) {
            try TaskDependencies(tasks).checkForCycles()
        }
        for (index, row) in notes.enumerated() {
            guard validTitle(row.title), validSite(row.sourceURL), validTags(row.tags), row.validReferenceChoices,
                  row.digest == nil || row.displayDigest != nil,
                  row.meeting == nil || row.displayMeeting != nil,
                  row.decision?.valid(in: row) != false, validDate(row.decision?.reviewOn),
                  row.origin.utf8.count <= 4096, row.body.utf8.count <= 8_388_608,
                  validDate(row.createdAt), validDate(row.updatedAt),
                  row.links.count <= 5_000, Set(row.links).count == row.links.count, !row.links.contains(row.id)
            else { throw issue("note", index) }
        }
        for (index, row) in reflections.enumerated() {
            guard validDate(row.day), row.win.utf8.count + row.next.utf8.count <= 4_194_304 else {
                throw issue("reflection", index)
            }
        }
        for (index, row) in focusHistory.enumerated() {
            guard row.validDetails, validTitle(row.title), validDate(row.startedAt), validDate(row.endedAt), validDate(row.resumedAt),
                  (60...28_800).contains(row.targetSeconds), (0...row.targetSeconds).contains(row.accumulated),
                  row.active || (row.resumedAt == nil && (row.endedAt ?? .distantPast) >= row.startedAt)
            else { throw issue("focus session", index) }
        }
        for (index, row) in questions.enumerated() {
            let sources = Set(row.sourceIDs)
            guard validTitle(row.title, limit: 300), validDate(row.createdAt), validDate(row.updatedAt),
                  row.bibliography?.valid(for: row.synthesisID) != false,
                  sources.count <= ResearchService.sourceLimit, sources.count == row.sourceIDs.count,
                  row.reviewedIDs.isSubset(of: sources), row.highlights.count <= 300,
                  Set(row.highlights.map(\.id)).count == row.highlights.count,
                  row.synthesisID.map({ !sources.contains($0) }) ?? true else { throw issue("research question", index) }
            for mark in row.highlights {
                guard sources.contains(mark.sourceID), validTitle(mark.sourceTitle), validSite(mark.sourceURL),
                      validTitle(mark.quote, limit: 1_200), mark.comment.count <= 1_200,
                      (0...8_388_608).contains(mark.location), validDate(mark.createdAt),
                      mark.page.map({ (1...1_000_000).contains($0) }) ?? true
                else { throw issue("research question", index) }
            }
        }
    }
}
