import Foundation

public struct FileClaimConflict: Equatable, Sendable {
    public enum Reason: String, Sendable {
        case exact, spelling, structure

        public var label: String {
            switch self {
            case .exact: "Same file"
            case .spelling: "Check case or Unicode"
            case .structure: "File or folder?"
            }
        }
    }

    public let requested: String
    public let held: String
    public let ownerID: UUID
    public let reason: Reason
}

/// Only granted paths block requests. Waiting for B and C does not reserve C.
struct FileClaimHolders {
    struct Holder {
        let runID: UUID
        let path: String
    }

    private var owners = [String: Holder]()
    private var orderedKeys = [String]()

    init(_ slots: [FileClaimSlot]) {
        for slot in slots {
            for path in slot.held?.paths ?? [] {
                let key = FileClaimPath.key(path)
                let holder = Holder(runID: slot.id, path: path)
                owners[key] = holder
            }
        }
        // A deep path should cost one index entry. Find its descendants
        // through a sorted prefix range rather than storing every ancestor.
        orderedKeys = owners.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }

    private func descendants(of key: String) -> [Holder] {
        let prefix = (key + "/").utf8
        var low = 0, high = orderedKeys.count
        while low < high {
            let mid = (low + high) / 2
            if orderedKeys[mid].utf8.lexicographicallyPrecedes(prefix) { low = mid + 1 }
            else { high = mid }
        }
        return orderedKeys[low...].prefix { $0.utf8.starts(with: prefix) }.compactMap { owners[$0] }
    }

    func conflicts(_ plan: FileClaimPlan?, for runID: UUID) -> [FileClaimConflict] {
        var result = [FileClaimConflict]()
        for path in plan?.paths ?? [] {
            let key = FileClaimPath.key(path)
            func record(_ holder: Holder, _ reason: FileClaimConflict.Reason) {
                guard holder.runID != runID else { return }
                result.append(FileClaimConflict(requested: path, held: holder.path, ownerID: holder.runID, reason: reason))
            }
            if let holder = owners[key] {
                record(holder, holder.path.utf8.elementsEqual(path.utf8) ? .exact : .spelling)
            }
            for prefix in FileClaimPath.ancestors(of: key) {
                if let holder = owners[prefix] { record(holder, .structure) }
            }
            for holder in descendants(of: key) { record(holder, .structure) }
        }
        return result
    }
}

public struct FileClaimIndex: Sendable {
    public struct Entry: Identifiable, Sendable {
        public let slot: FileClaimSlot
        public let run: AgentRun?
        public let conflicts: [FileClaimConflict]
        public let review: String?
        public var id: UUID { slot.id }
        public var canEdit: Bool { slot.worker.matches(run) }
        public var ready: Bool { canEdit && slot.waiting != nil && conflicts.isEmpty }
        public var mayTransfer: Bool { canEdit && !conflicts.isEmpty && conflicts.allSatisfy { $0.reason == .exact } }

        public var label: String {
            if let run, FileClaimWorker(run) == slot.worker { return run.teamMemberName ?? run.agent }
            return "Former worker"
        }
    }

    public let board: FileClaimBoard
    public let entries: [Entry]
    private let holders: FileClaimHolders

    public init(board: FileClaimBoard, runs: [AgentRun], now: Date = Date()) {
        let lookup = Dictionary(runs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        self.init(board: board, runsByID: lookup, now: now)
    }

    public init(board: FileClaimBoard, runsByID: [UUID: AgentRun], now: Date = Date()) {
        self.board = board
        let holders = FileClaimHolders(board.slots)
        self.holders = holders
        self.entries = board.slots.map { slot in
            let run = runsByID[slot.id]
            return Entry(slot: slot, run: run, conflicts: holders.conflicts(slot.waiting, for: slot.id),
                         review: Self.reason(slot, run: run, now: now))
        }
    }

    public func conflicts(_ plan: FileClaimPlan, for runID: UUID) -> [FileClaimConflict] {
        holders.conflicts(plan, for: runID)
    }

    /// An explicit correction preview for the desktop. Never guess which
    /// component to rename in a file-versus-folder dispute.
    public func usingOwnerSpellings(_ plan: FileClaimPlan, for runID: UUID) throws -> FileClaimPlan {
        var replacements = [String: String]()
        for conflict in conflicts(plan, for: runID) where conflict.reason == .spelling {
            replacements[conflict.requested] = conflict.held
        }
        return try FileClaimPlan(purpose: plan.purpose, paths: plan.paths.map { replacements[$0] ?? $0 }, now: plan.confirmedAt)
    }

    public func entry(_ id: UUID) -> Entry? { entries.first { $0.id == id } }

    public var files: Int { entries.reduce(0) { $0 + ($1.slot.held?.paths.count ?? 0) } }
    public var owners: [Entry] { entries.filter { $0.slot.held != nil } }
    public var blocked: [Entry] { entries.filter { !$0.conflicts.isEmpty } }
    public var ready: [Entry] { entries.filter(\.ready) }
    public var review: [Entry] { entries.filter { $0.review != nil } }

    private static func reason(_ slot: FileClaimSlot, run: AgentRun?, now: Date) -> String? {
        guard let run else { return "Run removed" }
        guard FileClaimWorker(run) == slot.worker else { return "Run identity changed" }
        if run.status.isTerminal { return "Run ended" }
        guard FileClaimWorker.eligible(run) else { return "Run unavailable" }
        let cutoff = now.addingTimeInterval(-12 * 3_600)
        if let held = slot.held, held.confirmedAt <= cutoff { return "Claim over 12 hours" }
        if let waiting = slot.waiting, waiting.confirmedAt <= cutoff { return "Waiting over 12 hours" }
        return nil
    }
}

public struct FileClaimCounts: Encodable, Sendable {
    public private(set) var repositories = 0
    public private(set) var files = 0
    public private(set) var owners = 0
    public private(set) var blocked = 0
    public private(set) var ready = 0
    public private(set) var review = 0

    public init(_ indexes: [FileClaimIndex]) {
        for index in indexes {
            repositories += 1
            files += index.files
            owners += index.owners.count
            blocked += index.blocked.count
            ready += index.ready.count
            review += index.review.count
        }
    }
}
