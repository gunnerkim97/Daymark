import Foundation

/// Explicit parent links are the only edges. Neither a task, a team assignment,
/// a connection nor matching text makes two runs part of the same conversation.
public struct AgentThread: Sendable {
    public enum Gap: String, Sendable { case removed, cycle }
    public struct Turn: Identifiable, Sendable {
        public var id: UUID { run.id }
        public let run: AgentRun
        public let number: Int
        public let parentNumber: Int?
        public let depth: Int
        public let childCount: Int
        public let siblingCount: Int
        public let siblingNumber: Int
    }

    public let turns: [Turn]
    public let rootID: UUID
    public let gap: Gap?
    public let branchCount: Int
    private let positions: [UUID: Int]

    /// A pre-order walk keeps each branch together. Siblings use creation time
    /// rather than update time so a progress event never rearranges the list.
    public init?(runs: [AgentRun], containing id: UUID) {
        var byID = [UUID: AgentRun]()
        var children = [UUID: [AgentRun]]()
        byID.reserveCapacity(runs.count)
        for run in runs where byID[run.id] == nil {
            byID[run.id] = run
            if let parent = run.parentRunID { children[parent, default: []].append(run) }
        }
        guard var root = byID[id] else { return nil }
        var visited = Set<UUID>([root.id])
        var gap: Gap?
        while let parent = root.parentRunID {
            guard let next = byID[parent] else { gap = .removed; break }
            guard visited.insert(parent).inserted else { gap = .cycle; break }
            root = next
        }
        // A damaged cycle has no natural first item. Cut its one back edge.
        if gap == .cycle, let parent = root.parentRunID { children[parent]?.removeAll { $0.id == root.id } }
        self.rootID = root.id
        self.gap = gap
        var listed: [Turn] = []
        var positions = [UUID: Int]()
        var leaves = 0
        typealias Entry = (run: AgentRun, parent: Int?, depth: Int, number: Int, siblings: Int)
        var pending: [Entry] = [(root, nil, 0, 1, 1)]
        while let item = pending.popLast() {
            let run = item.run
            guard positions[run.id] == nil else { continue }
            let replies = (children[run.id] ?? []).sorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.id.uuidString < $1.id.uuidString
            }
            let number = listed.count + 1
            positions[run.id] = listed.count
            listed.append(Turn(run: run, number: number, parentNumber: item.parent, depth: item.depth,
                               childCount: replies.count, siblingCount: item.siblings, siblingNumber: item.number))
            if replies.isEmpty { leaves += 1 }
            for (index, reply) in replies.enumerated().reversed() {
                pending.append((reply, number, item.depth + 1, index + 1, replies.count))
            }
        }
        self.turns = listed
        self.positions = positions
        self.branchCount = leaves
    }

    public func turn(_ id: UUID) -> Turn? {
        positions[id].map { turns[$0] }
    }

    public func parent(of turn: Turn) -> Turn? {
        guard let index = turn.parentNumber, turns.indices.contains(index - 1) else { return nil }
        let candidate = turns[index - 1]
        return turn.run.parentRunID == candidate.id ? candidate : nil
    }
}

/// Exactly the history the model adapter receives when following a completed
/// answer. Excerpts are cut on extended grapheme boundaries, including Korean.
public struct AgentThreadContext: Sendable {
    public static let limit = 4
    public static let promptLimit = 1_500
    public static let answerLimit = 4_500
    public enum Boundary: String, Sendable { case beginning, older, removed, limited }

    public struct Exchange: Identifiable, Sendable {
        public let id: UUID
        public let agent: String
        public let prompt: String
        public let answer: String
        public let promptClipped: Bool
        public let answerClipped: Bool

        fileprivate init(_ run: AgentRun) {
            id = run.id
            agent = run.teamMemberName ?? run.agent
            let question = run.prompt.prefix(promptLimit)
            let response = run.output.prefix(answerLimit)
            promptClipped = question.endIndex != run.prompt.endIndex
            answerClipped = response.endIndex != run.output.endIndex
            prompt = String(question)
            answer = String(response)
        }

        var message: String {
            "Prior request: " + prompt + "\nPrior answer: " + answer +
                (promptClipped || answerClipped ? "\n[Excerpt]" : "")
        }
    }

    public let runs: [AgentRun]
    public let boundary: Boundary
    public var exchanges: [Exchange] { runs.map(Exchange.init) }

    /// Narrow an available preview without another database query. The
    /// default follows the cap selected for the most recent answer.
    public func selecting(_ count: Int?) -> Self {
        let choice = max(1, count ?? runs.last?.historyLimit ?? Self.limit)
        guard choice < runs.count else { return self }
        return Self(runs: Array(runs.suffix(choice)), boundary: .limited)
    }

    private init(runs: [AgentRun], boundary: Boundary) {
        self.runs = runs
        self.boundary = boundary
    }

    public init(endingAt id: UUID, historyLimit: Int? = nil, lookup: (UUID) throws -> AgentRun?) throws {
        var maximum = historyLimit ?? Self.limit
        guard (1...Self.limit).contains(maximum) else {
            throw DaymarkError("Choose between one and four previous exchanges.")
        }
        var current: UUID? = id
        var seen = Set<UUID>()
        var path = [AgentRun]()
        var removed = false
        while let next = current, path.count < maximum {
            guard seen.insert(next).inserted else {
                throw DaymarkError("This conversation contains a circular link. Remove its history to start independently.")
            }
            guard let previous = try lookup(next), previous.id == next else {
                if path.isEmpty { throw DaymarkError("The previous answer is unavailable. Remove it to start a new conversation.") }
                removed = true
                break
            }
            guard previous.status == .completed && !previous.output.isEmpty else {
                throw DaymarkError("Choose a completed run with an answer to follow up.")
            }
            // An earlier cut is a boundary for all descendants. Raising the cap
            // on a later reply may include newer turns but cannot cross it.
            if let cap = previous.historyLimit {
                guard (1...Self.limit).contains(cap) else {
                    throw DaymarkError("An earlier run has an invalid history limit. Remove the conversation to continue.")
                }
                if path.isEmpty && historyLimit == nil { maximum = cap }
                maximum = min(maximum, path.count + 1 + cap)
            }
            path.append(previous)
            current = previous.parentRunID
        }
        if !removed, let current, seen.contains(current) {
            throw DaymarkError("This conversation contains a circular link. Remove its history to start independently.")
        }
        if removed { boundary = .removed }
        else if current == nil { boundary = .beginning }
        else { boundary = maximum == Self.limit ? .older : .limited }
        runs = path.reversed()
    }
}

/// Temporary preview, never written to the workspace.
public struct AgentRequestReview: Sendable {
    public let message: String
    public let profile: AgentProfile?
    public let memory: MemoryBriefing?
    public var memoryDigest: String? { packet?.digest }
    let packet: AgentMemoryPacket?

    init(message: String, profile: AgentProfile?, memory: MemoryBriefing? = nil, packet: AgentMemoryPacket? = nil) {
        self.message = message
        self.profile = profile
        self.memory = memory
        self.packet = packet
    }
}
