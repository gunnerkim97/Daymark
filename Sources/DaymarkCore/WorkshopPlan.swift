import Foundation

public struct WorkshopSource: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let title: String
    public let tags: [String]
    public let meeting: Bool
    public let projectID: UUID?

    public func matches(_ recipe: WorkshopRecipe) -> Bool {
        let filter = WorkshopText.tag(recipe.tag)
        guard filter.isEmpty || tags.contains(where: { WorkshopText.tag($0) == filter }),
              recipe.sourceProjectID == nil || recipe.sourceProjectID == projectID else { return false }
        switch recipe.extraction {
        case .meeting: return meeting
        case .actions: return true
        case .checkboxes, .marked, .list: return !meeting
        }
    }
}

public struct WorkshopCatalog: Sendable {
    public static let limit = 160
    public let sources: [WorkshopSource]
    public let projects: [Project]
    public let allowsProjects: Bool
    public let hasMore: Bool

    public func selected(by recipe: WorkshopRecipe) -> [WorkshopSource] {
        let picked = Set(recipe.noteIDs)
        let matching = sources.lazy.filter { (recipe.automatic || picked.contains($0.id)) && $0.matches(recipe) }
        return Array(matching.prefix(WorkshopRecipe.batchLimit))
    }
}

public struct WorkshopProposal: Sendable, Equatable, Identifiable {
    public let id: String
    public let source: WorkshopSource
    public let number: Int
    public let actionID: UUID?
    public let owner: String
    public let tags: [String]
    public let branchID: UUID?
    public let original: Output
    let fingerprint: String
    let lineFingerprint: String?
    let prior: Bool
    let routed: Bool

    public struct Output: Equatable, Sendable {
        public var title: String
        public var destination: WorkshopRecipe.Destination
        public var deadline: Date?
    }
}

struct WorkshopStamp: Sendable, Equatable {
    let database: URL
    let generations: [String: [Int64]]
    let zone: String
}

public struct WorkshopPlan: Sendable {
    public static let rowLimit = 400
    public static let approvalLimit = 100
    public let recipe: WorkshopRecipe
    public let catalog: WorkshopCatalog
    public let inputs: [WorkshopSource]
    public let proposals: [WorkshopProposal]
    /// Keep the review read-only until the person explicitly chooses what to create.
    let stamp: WorkshopStamp
    let revisions: [UUID: Data]
    let openTitles: Set<String>

    public func review(_ changes: WorkshopChanges = .init()) -> WorkshopReview {
        var titles = openTitles
        var used = Set<String>()
        let rows = proposals.map { proposal -> WorkshopReview.Row in
            let output = changes.edits[proposal.id] ?? proposal.original
            let key = WorkshopText.key(output.title)
            let state: WorkshopReview.State
            if proposal.prior { state = .previous }
            else if !proposal.routed { state = .unmatched }
            else if used.contains(proposal.fingerprint) { state = .repeated }
            else if !WorkshopText.valid(output.title, bytes: 8192) || (try? output.destination.validate()) == nil {
                state = .invalid
            }
            else if openTitles.contains(key) { state = .existing }
            else if titles.contains(key) { state = .duplicate }
            else if changes.excluded.contains(proposal.id) { state = .excluded }
            else {
                state = .selected
                titles.insert(key)
                used.insert(proposal.fingerprint)
            }
            return WorkshopReview.Row(proposal: proposal, output: output, state: state)
        }
        return WorkshopReview(rows: rows)
    }
}

public struct WorkshopChanges: Sendable, Equatable {
    public var edits: [String: WorkshopProposal.Output] = [:]
    public var excluded = Set<String>()
    public init() {}
}

public struct WorkshopReview: Sendable {
    public enum State: Equatable, Sendable {
        case selected, excluded, previous, unmatched, repeated, invalid, existing, duplicate
    }

    public struct Row: Identifiable, Sendable {
        public var id: String { proposal.id }
        public let proposal: WorkshopProposal
        public let output: WorkshopProposal.Output
        public let state: State
        public var editable: Bool { ![.previous, .unmatched, .repeated].contains(state) }
        public var selectable: Bool { state == .selected || state == .excluded }
    }

    public let rows: [Row]
    public var selected: [Row] { rows.filter { $0.state == .selected } }
    public var minutes: Int { selected.reduce(0) { $0 + $1.output.destination.minutes } }
}
