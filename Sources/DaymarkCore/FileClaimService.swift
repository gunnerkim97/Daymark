import CryptoKit
import Foundation

private struct FileClaimPreferences: Record {
    static let kind = "preferences"
    let id: UUID
    let disabled: Set<String>
}

/// The CLI can change a single worker's plan. Transfers, access, and stale
/// cleanup require a desktop review of the entire board revision.
public enum FileClaimRequest: Sendable {
    case submit(purpose: String, paths: [String])
    case retry
    case withdraw
    case release
}

public enum FileClaimAction: Sendable {
    case request(FileClaimRequest)
    case confirm
    case handoff
    case revoke
    case removeWorker
}

/// Never return another worker's spelling, identity or plan to a CLI client.
public struct FileClaimReceipt: Encodable, Sendable {
    public let revision: UUID
    public let held: FileClaimPlan?
    public let waiting: FileClaimPlan?
    public let conflicts: [Dispute]
    public let ready: Bool

    public struct Dispute: Encodable, Sendable {
        public let requested: String
        public let reason: String
    }

    init(_ slot: FileClaimSlot, on board: FileClaimBoard) {
        revision = slot.revision
        held = slot.held
        waiting = slot.waiting
        let clashes = FileClaimHolders(board.slots).conflicts(slot.waiting, for: slot.id)
        var seen = Set<String>()
        conflicts = clashes.compactMap { conflict in
            guard seen.insert(conflict.requested).inserted else { return nil }
            return Dispute(requested: conflict.requested, reason: conflict.reason.rawValue)
        }
        ready = slot.waiting != nil && clashes.isEmpty
    }
}

public struct FileClaimService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    private func requireEnabled() throws {
        let disabled = try database.all(FileClaimPreferences.self, limit: 1).first?.disabled ?? []
        guard disabled.isDisjoint(with: ["agents", "claims"]) else {
            throw DaymarkError("Enable Agents and File claims on the desktop to use file claims.")
        }
    }

    private func current(_ snapshot: FileClaimBoard) throws -> FileClaimBoard {
        try requireEnabled()
        guard let board = try database.get(FileClaimBoard.self, id: snapshot.id),
              board.id == snapshot.id, board.revision == snapshot.revision else {
            throw DaymarkError("The repository changed. Review its current claims before trying again.")
        }
        try board.validate()
        return board
    }

    @discardableResult
    public func save(_ previous: FileClaimBoard? = nil, name: String, sharesCounts: Bool = false) throws -> FileClaimBoard {
        try database.transaction {
            try requireEnabled()
            var board = try previous.map(current) ?? FileClaimBoard(name: name, sharesCounts: sharesCounts)
            try FileClaimBoard.validateName(name)
            guard board.name.utf8.elementsEqual(name.utf8) || board.slots.isEmpty else {
                throw DaymarkError("Remove the workers and their access before renaming this repository.")
            }
            let key = FileClaimPath.key(name)
            guard try !database.all(FileClaimBoard.self).contains(where: {
                $0.id != board.id && FileClaimPath.key($0.name) == key
            }) else {
                throw DaymarkError("A repository already uses that name or a similar spelling. Use the same one across branches.")
            }
            board.name = name
            board.sharesCounts = sharesCounts
            board.revision = UUID()
            try database.save(board)
            return board
        }
    }

    public func delete(_ snapshot: FileClaimBoard) throws {
        try database.transaction {
            let board = try current(snapshot)
            guard board.slots.isEmpty else {
                throw DaymarkError("Remove each worker from this repository before deleting it.")
            }
            try database.delete(FileClaimBoard.self, id: board.id)
        }
    }

    public func sharedCounts(now: Date = Date()) throws -> FileClaimCounts {
        try database.transaction {
            try requireEnabled()
            let boards = try database.all(FileClaimBoard.self).filter(\.sharesCounts)
            let runs = try Set(boards.flatMap { $0.slots.map(\.id) }).compactMap { try database.get(AgentRun.self, id: $0) }
            let lookup = Dictionary(uniqueKeysWithValues: runs.map { ($0.id, $0) })
            return FileClaimCounts(boards.map { FileClaimIndex(board: $0, runsByID: lookup, now: now) })
        }
    }

    @discardableResult
    public func apply(_ action: FileClaimAction, on snapshot: FileClaimBoard, to worker: FileClaimWorker,
                      now: Date = Date()) throws -> FileClaimBoard {
        try database.transaction {
            var board = try current(snapshot)
            var slot = board.slot(worker.id) ?? FileClaimSlot(worker: worker)
            guard slot.worker == worker else { throw DaymarkError("Review the original worker before changing its claims.") }
            switch action {
            case .request(.release), .request(.withdraw), .removeWorker, .revoke:
                guard board.slot(worker.id) != nil else { throw DaymarkError("That worker is no longer on the board.") }
            default:
                guard worker.matches(try database.get(AgentRun.self, id: worker.id)) else {
                    throw DaymarkError("Select an active run. Ended or missing runs keep their files until you release or transfer them.")
                }
            }
            switch action {
            case .request(let request):
                try perform(request, slot: &slot, board: board, now: now)
            case .confirm:
                guard let held = slot.held else { throw DaymarkError("No files to confirm.") }
                slot.held = try FileClaimPlan(purpose: held.purpose, paths: held.paths, now: now)
            case .handoff:
                try transfer(to: &slot, on: &board, now: now)
            case .revoke:
                guard slot.hasGrant else { throw DaymarkError("This worker has no tool access.") }
                slot.verifier = nil
            case .removeWorker:
                slot = FileClaimSlot(worker: worker)
            }
            try commit(&slot, to: &board)
            return board
        }
    }

    /// Display the random pass just once. Only a verifier bound to both IDs
    /// is persisted. Issuing a new pass invalidates the previous one.
    public func authorize(on snapshot: FileClaimBoard, for worker: FileClaimWorker) throws -> String {
        try database.transaction {
            var board = try current(snapshot)
            var slot = board.slot(worker.id) ?? FileClaimSlot(worker: worker)
            guard slot.worker == worker, worker.provider == .external,
                  worker.matches(try database.get(AgentRun.self, id: worker.id)) else {
                throw DaymarkError("Choose the original active external run to grant tool access.")
            }
            let pass = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
            slot.verifier = Self.verifier(board.id, slot.id, pass)
            try commit(&slot, to: &board)
            return pass
        }
    }

    private static func verifier(_ board: UUID, _ worker: UUID, _ pass: String) -> Data {
        Data(SHA256.hash(data: Data("daymark-file-claim-\(board.uuidString)-\(worker.uuidString)-\(pass)".utf8)))
    }

    /// A worker revision guards a single run, so independent workers can
    /// contend for paths without having to read the entire repository.
    public func client(boardID: UUID, runID: UUID, pass: String, revision: UUID? = nil,
                       request: FileClaimRequest? = nil, now: Date = Date()) throws -> FileClaimReceipt {
        try database.transaction {
            try requireEnabled()
            guard pass.utf8.count == 44, var board = try database.get(FileClaimBoard.self, id: boardID),
                  board.id == boardID, var slot = board.slot(runID), slot.verifier == Self.verifier(boardID, runID, pass),
                  slot.worker.provider == .external, slot.worker.matches(try database.get(AgentRun.self, id: runID)) else {
                throw DaymarkError("Check DAYMARK_CLAIM_PASS and the active repository and run authorization in File claims.")
            }
            try board.validate()
            if let request {
                guard revision == slot.revision else {
                    throw DaymarkError("The worker’s claim changed. Read claim status and review the current plan.")
                }
                try perform(request, slot: &slot, board: board, now: now)
                try commit(&slot, to: &board)
            }
            return FileClaimReceipt(slot, on: board)
        }
    }

    private func perform(_ request: FileClaimRequest, slot: inout FileClaimSlot, board: FileClaimBoard, now: Date) throws {
        let proposed: FileClaimPlan
        switch request {
        case .withdraw:
            guard slot.waiting != nil else { throw DaymarkError("No waiting request to withdraw.") }
            slot.waiting = nil
            return
        case .release:
            guard slot.held != nil || slot.waiting != nil else { throw DaymarkError("There are no files or requests to clear.") }
            slot.held = nil
            slot.waiting = nil
            return
        case .submit(let purpose, let paths):
            proposed = try FileClaimPlan(purpose: purpose, paths: paths, now: now)
        case .retry:
            guard let prior = slot.waiting else { throw DaymarkError("No waiting request to retry.") }
            proposed = try FileClaimPlan(purpose: prior.purpose, paths: prior.paths, now: now)
        }
        if FileClaimHolders(board.slots).conflicts(proposed, for: slot.id).isEmpty {
            slot.held = proposed
            slot.waiting = nil
        } else {
            slot.waiting = proposed
        }
    }

    private func transfer(to recipient: inout FileClaimSlot, on board: inout FileClaimBoard, now: Date) throws {
        guard let plan = recipient.waiting else { throw DaymarkError("No request to hand off.") }
        let clashes = FileClaimHolders(board.slots).conflicts(plan, for: recipient.id)
        guard !clashes.isEmpty, clashes.allSatisfy({ $0.reason == .exact }) else {
            throw DaymarkError("Handoffs require exact matches. Correct ambiguous paths or retry a free request.")
        }
        for (id, disputes) in Dictionary(grouping: clashes, by: \.ownerID) {
            guard let index = board.slots.firstIndex(where: { $0.id == id }), let held = board.slots[index].held else {
                throw DaymarkError("The owner changed. Review this repository again.")
            }
            let moving = Set(disputes.map(\.held))
            let remaining = held.paths.filter { !moving.contains($0) }
            board.slots[index].held = remaining.isEmpty ? nil :
                try FileClaimPlan(purpose: held.purpose, paths: remaining, now: held.confirmedAt)
            board.slots[index].revision = UUID()
        }
        recipient.held = try FileClaimPlan(purpose: plan.purpose, paths: plan.paths, now: now)
        recipient.waiting = nil
    }

    private func commit(_ slot: inout FileClaimSlot, to board: inout FileClaimBoard) throws {
        slot.revision = UUID()
        if let index = board.slots.firstIndex(where: { $0.id == slot.id }) { board.slots[index] = slot }
        else { board.slots.append(slot) }
        board.slots.removeAll { !$0.hasGrant && $0.held == nil && $0.waiting == nil }
        board.revision = UUID()
        try board.validate()
        try database.save(board)
    }
}
