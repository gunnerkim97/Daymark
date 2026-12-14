import Foundation

private struct WaitPreferences: Record {
    static let kind = "preferences"
    let id: UUID
    let disabled: [String]
}

public struct WaitAccess: Sendable {
    public let board: UUID
    public let delivery: UUID
    public let ticket: UUID
    public let revision: UUID
}

public struct WaitAvailability: Codable, Sendable {
    public let revision: UUID
    public let state: WaitState
    public let canReportDelivery: Bool
}

public struct WaitService: Sendable {
    private let db: Database
    public init(_ database: Database) { db = database }

    private var unavailable: DaymarkError { DaymarkError("This report ticket is unavailable.") }

    private func requireAccess(tools: Bool = false) throws {
        let off = try db.all(WaitPreferences.self, limit: 1).first?.disabled ?? []
        guard !off.contains("waits") else {
            if tools { throw unavailable }
            throw DaymarkError("Turn on Waiting on whom? in Settings.")
        }
    }

    private func requireCurrent(_ snapshot: WaitBoard) throws {
        try requireAccess()
        guard let actual = try db.get(WaitBoard.self, id: snapshot.id), actual == snapshot else {
            throw DaymarkError("A delivery changed. Reopen the board before saving.")
        }
    }

    private func validateLink(_ id: UUID?) throws {
        guard let id else { return }
        guard !(try db.all(WaitPreferences.self, limit: 1).first?.disabled ?? []).contains("agents"),
              let run = try db.get(AgentRun.self, id: id), !run.reviewedMemoryRun,
              run.maskedDraft != true, run.diaryAssist != true, run.memoryReceiptID == nil,
              !(try MemoryPolicy.current(db).exclusions.contains(.init(run))) else {
            throw DaymarkError("This run cannot be linked. Choose another or leave it unlinked.")
        }
    }

    @discardableResult
    public func create(title: String, deliveries: [String] = [], example: Bool = false) throws -> WaitBoard {
        guard deliveries.count <= WaitBoard.limit, !example || deliveries.isEmpty else {
            throw DaymarkError("Choose up to 48 names or start with the example.")
        }
        let board = try example ? WaitBoard.example(title) :
            WaitBoard(title, items: deliveries.map { WaitItem(.init($0)) })
        return try db.transaction {
            try requireAccess()
            try db.save(board)
            return board
        }
    }

    @discardableResult
    public func apply(_ change: WaitChange, to snapshot: WaitBoard) throws -> WaitBoard {
        let proposed = try snapshot.applying(change)
        return try db.transaction {
            try requireCurrent(snapshot)
            switch change {
            case .add(let rule), .edit(_, let rule): try validateLink(rule.run)
            default: break
            }
            try db.save(proposed)
            return proposed
        }
    }

    public func delete(_ snapshot: WaitBoard) throws {
        try db.transaction {
            try requireCurrent(snapshot)
            try db.delete(WaitBoard.self, id: snapshot.id)
        }
    }

    private func digest(_ ticket: UUID) -> String {
        MemoryKey.digest(Data(ticket.uuidString.utf8))
    }

    /// One active report grant per item. The random ticket is returned only
    /// once. A later issue makes the previous ticket unusable.
    public func issue(_ id: UUID, on snapshot: WaitBoard) throws -> WaitAccess {
        let ticket = UUID()
        var board = snapshot
        guard let i = board.items.firstIndex(where: { $0.id == id }), board.items[i].report == nil else {
            throw DaymarkError("Review any previous report before issuing a ticket.")
        }
        board.items[i].ticketDigest = digest(ticket)
        board.updated = MemoryKey.second(Date())
        board.revision = UUID()
        try board.validated()
        return try db.transaction {
            try requireCurrent(snapshot)
            try db.save(board)
            return WaitAccess(board: board.id, delivery: id, ticket: ticket, revision: board.revision)
        }
    }

    private func target(_ board: UUID, _ id: UUID, _ ticket: UUID) throws -> (WaitBoard, Int) {
        try requireAccess(tools: true)
        guard let record = try db.get(WaitBoard.self, id: board), record.id == board,
              let i = record.items.firstIndex(where: { $0.id == id }),
              record.items[i].ticketDigest == digest(ticket), record.items[i].report == nil else {
            throw unavailable
        }
        do { try record.validated() } catch { throw unavailable }
        return (record, i)
    }

    public func status(board: UUID, delivery: UUID, ticket: UUID) throws -> WaitAvailability {
        try db.memoryRead {
            let (snapshot, _) = try target(board, delivery, ticket)
            let info = try snapshot.analysis()
            guard let state = info.states[delivery] else { throw unavailable }
            return WaitAvailability(revision: snapshot.revision, state: state,
                                    canReportDelivery: info.readyOptions(delivery).count == 1)
        }
    }

    /// A worker never marks a delivery received. Even an accurate report
    /// awaits human review. No owner names, contents or other IDs are sent.
    public func report(board: UUID, delivery: UUID, ticket: UUID, revision: UUID, signal: WaitSignal) throws {
        try db.transaction {
            let (current, index) = try target(board, delivery, ticket)
            var snapshot = current
            guard snapshot.revision == revision else { throw DaymarkError("Read the current report status first.") }
            let inputs = try signal == .delivered ? snapshot.analysis().bindings(for: delivery) : []
            let now = MemoryKey.second(Date())
            snapshot.items[index].report = WaitReport(signal: signal, date: now, inputs: inputs)
            snapshot.items[index].ticketDigest = nil
            snapshot.updated = now
            snapshot.revision = UUID()
            try db.save(snapshot)
        }
    }
}
