import Foundation

public struct TableService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    public func load(_ version: TableRevision) throws -> TableSource {
        guard let source = try database.get(TableSource.self, id: version.id),
              TableRevision(source, now: version.added) == version else {
            throw DaymarkError("The source data for this version is unavailable. Check your backup.")
        }
        return source
    }

    public func store(_ source: TableSource, name: String, appendingTo previous: TableWorkbook? = nil) throws -> TableWorkbook {
        let book = try previous?.appending(source) ?? TableWorkbook(title: name, source: source)
        return try database.transaction {
            guard try database.get(TableWorkbook.self, id: book.id) == previous,
                  try database.get(TableSource.self, id: source.id) == nil else { throw stale }
            try database.save(source)
            try database.save(book)
            return book
        }
    }
    private var stale: DaymarkError {
        DaymarkError("The table changed. Review the current data before saving.")
    }

    /// Construct the Library snapshot from the stored source. A UI preview
    /// cannot supply totals, record IDs or hidden cell data for this note.
    public func pin(_ book: TableWorkbook, name: String, version: UUID, query: TableQuery,
                    group: String? = nil, saveNote: Bool = false) throws -> TableWorkbook {
        guard let revision = book.all.first(where: { $0.id == version }) else { throw stale }
        let report = try TableReport(source: load(revision), query: query)
        var note = Note(title: name.trimmingCharacters(in: .whitespacesAndNewlines))
        let finding = try TableFinding(title: name, report: report, group: group, noteID: saveNote ? note.id : nil)
        let next = try book.adding(finding)
        if saveNote {
            note.tags = ["finding"]
            note.body = try finding.citation(report: report, source: revision)
            note.origin = "Table Lab"
        }
        return try database.transaction {
            guard try database.get(TableWorkbook.self, id: book.id) == book else { throw stale }
            if saveNote { try database.save(note) }
            try database.save(next)
            return next
        }
    }

    /// Pin removal never deletes a Library note. Shares expire when a pin
    /// is removed. Appending a revision does not share its results.
    public func update(_ original: TableWorkbook, to after: TableWorkbook) throws {
        guard original.id == after.id, original.all == after.all else { throw stale }
        try database.transaction {
            guard try database.get(TableWorkbook.self, id: original.id) == original else { throw stale }
            try database.save(after)
        }
    }

    public func delete(_ book: TableWorkbook) throws {
        try database.transaction {
            guard try database.get(TableWorkbook.self, id: book.id) == book else { throw stale }
            for version in book.all { try database.delete(TableSource.self, id: version.id) }
            try database.delete(TableWorkbook.self, id: book.id)
        }
    }
}
