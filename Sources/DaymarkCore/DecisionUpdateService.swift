import Foundation
import SQLite3

private struct UpdatePreferences: Record {
    static let kind = "preferences"
    let id: UUID
    let disabled: Set<String>
}

public struct DecisionUpdateService: Sendable {
    public let db: Database
    public init(database: Database) { db = database }

    public enum Change: Sendable {
        case include(String)
        case link(UpdateContact)
        case remove(UUID)
        case record(member: UUID, version: UUID, state: DecisionAudience.State?, day: Date, reason: String)
        case shareCounts(Bool)
        case clear
    }

    public struct Receipt: Sendable {
        let original: DecisionAudience?
        let latest: DecisionUpdateBoard
        let sequence: Int64?
    }

    public struct Counts: Codable, Equatable, Sendable {
        public let topics: Int
        public let needsUpdate: Int
        public let notYetTold: Int
        public let awaitingReply: Int
    }

    private var changed: DaymarkError {
        DaymarkError("The decision, participants or conversation log changed. Review the latest version.")
    }

    private func access() throws -> Bool {
        let disabled = try db.all(UpdatePreferences.self, limit: 1).first?.disabled ?? []
        guard disabled.isDisjoint(with: ["updates", "library"]) else {
            throw DaymarkError("Enable Library and Decision updates to review this history.")
        }
        return !disabled.contains("people")
    }

    /// Include every revision in a series, even a fork that is not reachable
    /// from the current note. Avoid decoding unrelated text and plain notes
    /// inside the transaction when saving a single conversation.
    private func decisions(about id: UUID? = nil) throws -> DecisionIndex {
        let decoder = Database.decoder()
        var notes = [Note]()
        let match = id == nil ? " IS NOT NULL" : " = ? COLLATE NOCASE"
        let args = [Note.kind] + (id.map { [$0.uuidString] } ?? [])
        try db.memoryQuery("""
            SELECT json FROM records
            WHERE kind=? AND json_extract(json, '$.decision.seriesID')\(match)
            """, args) { row in
            let data = Data(bytes: sqlite3_column_blob(row, 0), count: Int(sqlite3_column_bytes(row, 0)))
            notes.append(try decoder.decode(Note.self, from: data))
        }
        return DecisionIndex(notes: notes)
    }

    private func load(_ id: UUID) throws -> DecisionUpdateBoard {
        let people = try access()
        let saved = try db.get(DecisionAudience.self, id: id)
        var contacts = [UUID: UpdateContact]()
        if people {
            for member in saved?.members ?? [] {
                if let key = member.personID, let person = try db.get(PersonRecord.self, id: key) {
                    contacts[key] = UpdateContact(person)
                }
            }
        }
        let index = try decisions(about: id)
        return DecisionUpdateBoard(series: id, head: index.latest.first { $0.decision?.seriesID == id },
                                   index: index, saved: saved, directory: people ? contacts : nil)
    }

    public func board(_ id: UUID) throws -> DecisionUpdateBoard {
        try db.memoryRead { try load(id) }
    }

    public func correction(_ expected: DecisionUpdateBoard, member: UUID) throws -> String {
        try db.memoryRead {
            let current = try load(expected.id)
            guard current == expected, let text = current.correction(for: member) else { throw changed }
            return text
        }
    }

    public func sharedCounts() throws -> Counts {
        try db.memoryRead {
            let people = try access()
            let shared = try db.all(DecisionAudience.self).filter(\.shareCounts)
            guard !shared.isEmpty else {
                throw DaymarkError("Choose a decision and enable count sharing first.")
            }
            let index = try decisions()
            let values = DecisionUpdateBoard.list(index: index, audiences: shared,
                                                  contacts: people ? try db.all(PersonRecord.self) : nil)
                .filter { $0.shareCounts && $0.current != nil }
            let rows = values.flatMap(\.rows)
            return Counts(topics: values.count, needsUpdate: rows.filter { $0.need == .correction }.count,
                          notYetTold: rows.filter { $0.need == .introduction }.count,
                          awaitingReply: rows.filter { $0.need == .waiting }.count)
        }
    }

    public func apply(_ change: Change, to expected: DecisionUpdateBoard, now: Date = Date(),
                      calendar: Calendar = .current) throws -> Receipt {
        try db.transaction {
            let board = try load(expected.id)
            guard board == expected else { throw changed }
            var audience = board.saved ?? DecisionAudience(board.id)
            if case .clear = change {
                guard board.saved != nil else { throw changed }
                try db.delete(DecisionAudience.self, id: board.id)
            } else {
                let revoke: Bool
                if case .shareCounts(false) = change { revoke = true } else { revoke = false }
                guard board.current != nil || revoke else { throw changed }
                switch change {
                case .include(let name):
                    let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !label.isEmpty, label.count <= 100, MemoryExtraction.safeText(label),
                          !label.contains(where: \.isNewline), !label.contains("\t") else {
                        throw DaymarkError("Use a one-line label of up to 100 characters.")
                    }
                    guard !audience.members.contains(where: { $0.localLabel?.localizedCaseInsensitiveCompare(label) == .orderedSame }) else {
                        throw DaymarkError("That label is already here. Add a role or another distinguishing detail.")
                    }
                    audience.members.append(.init(id: UUID(), personID: nil, localLabel: label, events: []))
                case .link(let link):
                    guard board.contactsEnabled, let person = try db.get(PersonRecord.self, id: link.id),
                          UpdateContact(person) == link else { throw changed }
                    guard !audience.members.contains(where: { $0.personID == link.id }) else {
                        throw DaymarkError("That person is already on this list.")
                    }
                    audience.members.append(.init(id: UUID(), personID: link.id, localLabel: nil, events: []))
                case .remove(let id):
                    guard board.row(id) != nil else { throw changed }
                    audience.members.removeAll { $0.id == id }
                case let .record(id, version, state, day, reason):
                    guard let note = board.version(version), board.row(id) != nil,
                          let index = audience.members.firstIndex(where: { $0.id == id }) else { throw changed }
                    var events = audience.members[index].events.filter { $0.id != version }
                    if let state {
                        let day = calendar.startOfDay(for: day)
                        guard day <= calendar.startOfDay(for: now), day >= calendar.startOfDay(for: note.timestamp) else {
                            throw DaymarkError("Choose a day between this revision and today.")
                        }
                        let reason = state == .unnecessary ? reason.trimmingCharacters(in: .whitespacesAndNewlines) : ""
                        guard state != .unnecessary || (!reason.isEmpty && reason.count <= 500 && MemoryExtraction.safeText(reason)) else {
                            throw DaymarkError("Add a reason of up to 500 characters for skipping this revision.")
                        }
                        events.append(.init(id: version, version: note.number, state: state, day: day,
                                            reason: reason, fingerprint: note.fingerprint))
                        events.sort { $0.version < $1.version }
                    }
                    var earlier: DecisionAudience.Event?
                    var hasTold = false
                    for event in events {
                        if event.state == .unnecessary && !hasTold {
                            throw DaymarkError("Record the earlier conversation before skipping a later update.")
                        }
                        if let earlier, event.day < earlier.day {
                            throw DaymarkError("Those dates are out of order. Check the conversations on either side of this revision.")
                        }
                        earlier = event
                        if event.communicated { hasTold = true }
                    }
                    audience.members[index].events = events
                case .shareCounts(let value):
                    guard !value || !board.rows.isEmpty else { throw DaymarkError("Add a participant before sharing counts.") }
                    audience.shareCounts = value
                case .clear: throw changed
                }
                guard audience.members.count <= 200 else { throw DaymarkError("A decision can track up to 200 participants.") }
                if audience.members.isEmpty { audience.shareCounts = false }
                audience.revision = UUID()
                try db.save(audience)
            }
            return Receipt(original: expected.saved, latest: try load(board.id),
                           sequence: try db.proposalSequence(DecisionAudience.self, id: board.id))
        }
    }

    public func undo(_ receipt: Receipt) throws {
        try db.transaction {
            let board = try load(receipt.latest.id)
            guard board == receipt.latest,
                  try db.proposalSequence(DecisionAudience.self, id: board.id) == receipt.sequence else { throw changed }
            if let original = receipt.original { try db.save(original) }
            else { try db.delete(DecisionAudience.self, id: board.id) }
        }
    }
}
