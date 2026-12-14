import Foundation

/// The author specifies each acceptable set of inputs. A delivery with no
/// prerequisites can start immediately unless it is an outside report.
public struct WaitRequirement: Equatable, Codable, Sendable {
    public var title: String
    public var owner: String
    public var outside: Bool
    public var alternatives: [[UUID]]
    public var run: UUID?

    public init(_ title: String, owner: String = "", outside: Bool = false,
                alternatives: [[UUID]] = [], run: UUID? = nil) {
        self.title = title
        self.owner = owner
        self.outside = outside
        self.alternatives = alternatives
        self.run = run
    }
}

public struct WaitBinding: Codable, Equatable, Sendable {
    public let id: UUID
    public let version: UUID
}

public struct WaitReceipt: Codable, Equatable, Sendable {
    public let version: UUID
    public let date: Date
    public let inputs: [WaitBinding]
}

public enum WaitSignal: String, Codable, Sendable {
    case waiting, delivered
}

public struct WaitReport: Codable, Equatable, Sendable {
    public let signal: WaitSignal
    public let date: Date
    public let inputs: [WaitBinding]
}

public struct WaitItem: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public internal(set) var requirement: WaitRequirement
    public internal(set) var receipt: WaitReceipt?
    public internal(set) var report: WaitReport?
    var ticketDigest: String?
    public var acceptingReports: Bool { ticketDigest != nil }
    public var title: String { requirement.title }
    public var owner: String { requirement.owner }

    public init(_ requirement: WaitRequirement, id: UUID = UUID()) {
        self.id = id
        self.requirement = requirement
    }
}

public enum WaitChange: Sendable {
    case rename(String)
    case add(WaitRequirement)
    case edit(UUID, WaitRequirement)
    case remove(UUID)
    case record(UUID, using: [UUID]?)
    case withdraw(UUID)
    case alternative(UUID, sample: String)
    case revoke(UUID)
    case dismiss(UUID)
    case accept(UUID)
}

public struct WaitBoard: Record, Equatable {
    public static let kind = "waitBoard"
    public static let limit = 48
    public static let routeLimit = 6
    public static let inputLimit = 12
    public let id: UUID
    public internal(set) var title: String
    public internal(set) var revision: UUID
    public internal(set) var items: [WaitItem]
    public internal(set) var updated: Date

    public init(_ title: String, items: [WaitItem] = [], now: Date = Date()) throws {
        self.id = UUID()
        self.revision = UUID()
        self.title = title
        self.items = items
        self.updated = MemoryKey.second(now)
        try normalize()
    }

    public static func example(_ name: String = "Print team") throws -> Self {
        let proof = UUID(), cover = UUID(), title = UUID()
        return try Self(name, items: [
            WaitItem(.init("Proof", owner: "Editor", alternatives: [[cover]]), id: proof),
            WaitItem(.init("Cover", owner: "Designer", alternatives: [[title]]), id: cover),
            WaitItem(.init("Title", owner: "Author", alternatives: [[proof]]), id: title)
        ])
    }

    public func item(_ id: UUID) -> WaitItem? { items.first { $0.id == id } }
    public func analysis() throws -> WaitAnalysis { try WaitAnalysis(self) }

    func validated() throws {
        var clean = self
        try clean.normalize()
        guard clean == self else { throw DaymarkError("Reopen this board and check its labels.") }
    }

    private mutating func normalize() throws {
        func label(_ value: String, optional: Bool = false) throws -> String {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (optional || !trimmed.isEmpty), trimmed.count <= 100, trimmed.utf8.count <= 480,
                  trimmed.rangeOfCharacter(from: .controlCharacters) == nil else {
                throw DaymarkError("Give each item a single line of up to 100 characters.")
            }
            return trimmed
        }
        title = try label(title)
        let ids = Set(items.map(\.id))
        guard items.count <= Self.limit, ids.count == items.count else {
            throw DaymarkError("Keep up to \(Self.limit) distinct deliveries on this board.")
        }
        var names = Set<String>(), tickets = Set<String>(), receipts = Set<UUID>()
        for i in items.indices {
            let row = items[i]
            var rule = row.requirement
            rule.title = try label(rule.title)
            rule.owner = try label(rule.owner, optional: true)
            guard names.insert(rule.title.folding(options: [.caseInsensitive, .widthInsensitive],
                                                 locale: Locale(identifier: "en_US_POSIX"))).inserted else {
                throw DaymarkError("Choose a different name for each delivery.")
            }
            guard rule.alternatives.count <= Self.routeLimit, !rule.outside || rule.alternatives.isEmpty else {
                throw DaymarkError("An outside report has no inputs. Other deliveries can have up to six alternatives.")
            }
            var routes = Set<Set<UUID>>()
            for group in rule.alternatives {
                let unique = Set(group)
                guard !group.isEmpty, group.count <= Self.inputLimit, unique.count == group.count,
                      !unique.contains(row.id), unique.isSubset(of: ids), routes.insert(unique).inserted else {
                    throw DaymarkError("Each option needs a different set of 1 to 12 other deliveries on this board.")
                }
            }
            if let digest = row.ticketDigest {
                guard digest.utf8.count == 64, tickets.insert(digest).inserted, row.report == nil else {
                    throw DaymarkError("Review the report permission for this delivery.")
                }
            }
            if let version = row.receipt?.version, !receipts.insert(version).inserted {
                throw DaymarkError("Two deliveries have the same receipt.")
            }
            for inputs in [row.receipt?.inputs, row.report?.signal == .delivered ? row.report?.inputs : nil].compactMap({ $0 }) {
                let keys = inputs.map(\.id)
                guard (keys.isEmpty && rule.alternatives.isEmpty) || rule.alternatives.contains(keys) else {
                    throw DaymarkError("The receipt does not match an option on this board.")
                }
            }
            if let report = row.report, report.signal == .waiting, !report.inputs.isEmpty {
                throw DaymarkError("A waiting report cannot confirm any inputs.")
            }
            items[i].requirement = rule
        }
    }

    /// Pure previews use the very same checks as recording a receipt. Changing
    /// an input creates a new version. Downstream receipts remain visible with
    /// stale badges until the operator verifies a replacement.
    public func applying(_ change: WaitChange, now: Date = Date()) throws -> Self {
        let now = MemoryKey.second(now)
        let status = try analysis()
        var copy = self
        func index(_ id: UUID) throws -> Int {
            guard let i = items.firstIndex(where: { $0.id == id }) else { throw DaymarkError("This delivery is missing.") }
            return i
        }
        func receive(_ i: Int, inputs: [WaitBinding]) {
            copy.items[i].receipt = WaitReceipt(version: UUID(), date: now, inputs: inputs)
            copy.items[i].report = nil
            copy.items[i].ticketDigest = nil
        }
        switch change {
        case .rename(let text):
            copy.title = text
        case .add(let rule):
            copy.items.append(WaitItem(rule))
        case .edit(let id, let rule):
            let i = try index(id)
            if items[i].requirement != rule { copy.items[i] = WaitItem(rule, id: id) }
        case .remove(let id):
            let i = try index(id)
            guard !items.contains(where: { $0.requirement.alternatives.contains { $0.contains(id) } }) else {
                throw DaymarkError("Remove this input from the other deliveries first.")
            }
            copy.items.remove(at: i)
        case .record(let id, let group):
            let i = try index(id)
            let inputs = try status.bindings(for: id, using: group)
            receive(i, inputs: inputs)
        case .withdraw(let id):
            let i = try index(id)
            copy.items[i].receipt = nil
            copy.items[i].ticketDigest = nil
            copy.items[i].report = nil
        case .alternative(let id, let sample):
            let i = try index(id)
            guard !items[i].requirement.outside, !items[i].requirement.alternatives.isEmpty,
                  !status.current.contains(id) else { throw DaymarkError("Choose a pending delivery that requires inputs.") }
            var input = WaitItem(.init(sample, outside: true))
            input.receipt = WaitReceipt(version: UUID(), date: now, inputs: [])
            copy.items.append(input)
            copy.items[i].requirement.alternatives.append([input.id])
            copy.items[i].report = nil
            copy.items[i].ticketDigest = nil
        case .revoke(let id):
            copy.items[try index(id)].ticketDigest = nil
        case .dismiss(let id):
            copy.items[try index(id)].report = nil
        case .accept(let id):
            let i = try index(id)
            guard let report = items[i].report, report.signal == .delivered,
                  status.receivable(report, for: id) else {
                throw DaymarkError("The reported inputs changed. Request a new report.")
            }
            receive(i, inputs: report.inputs)
        }
        try copy.normalize()
        guard copy.items != items || copy.title != title else { throw DaymarkError("No changes to save.") }
        copy.revision = UUID()
        copy.updated = now
        return copy
    }
}
