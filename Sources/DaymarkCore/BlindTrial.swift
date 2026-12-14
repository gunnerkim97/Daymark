import CryptoKit
import Foundation

public enum TrialArm: String, CaseIterable, Codable, Sendable {
    case baseline, challenger
    public var label: String { self == .baseline ? "Baseline" : "Challenger" }
    public var other: Self { self == .baseline ? .challenger : .baseline }
}

/// A playbook is explicitly copied as private, editable instructions at setup.
/// No connection or permission to run a model is stored with a candidate.
public struct TrialCandidate: Codable, Equatable, Sendable {
    public var name: String
    public var instructions: String
    public init(_ name: String = "", instructions: String = "") {
        self.name = name
        self.instructions = instructions
    }

    public init(copying value: Playbook) {
        self.init(value.title, instructions: value.role.label + "\n" + value.body)
    }
}

public struct TrialCheck: Codable, Equatable, Sendable {
    public var question: String
    public var required: Bool
    public init(_ question: String = "", required: Bool = false) {
        self.question = question
        self.required = required
    }
}

/// Reference only. The source record must still be accessible and byte-for-byte current.
public struct TrialRun: Codable, Equatable, Sendable {
    public let id: UUID
    let sequence: Int64
    let fingerprint: String
}

public struct TrialAnswer: Codable, Equatable, Sendable {
    public enum Source: Codable, Equatable, Sendable {
        case supplied(String, AgentUsage?)
        case run(TrialRun)
        case failed
    }
    public let source: Source
    public let inputDigest: String
    let candidateDigest: String

    init(_ source: Source, input: String, candidate: TrialCandidate) {
        self.source = source
        inputDigest = Self.digest(input)
        candidateDigest = Self.digest(candidate.name, candidate.instructions)
    }

    public static func supplied(_ text: String, input: String, candidate: TrialCandidate, usage: AgentUsage? = nil) -> Self {
        Self(.supplied(text, usage), input: input, candidate: candidate)
    }

    public static func failed(input: String, candidate: TrialCandidate) -> Self {
        Self(.failed, input: input, candidate: candidate)
    }

    public var reference: TrialRun? {
        if case .run(let ref) = source { return ref }
        return nil
    }

    public func matches(_ input: String, candidate: TrialCandidate) -> Bool {
        inputDigest == Self.digest(input) && candidateDigest == Self.digest(candidate.name, candidate.instructions)
    }

    private static func digest(_ fields: String...) -> String {
        var h = SHA256()
        for field in fields {
            withUnsafeBytes(of: UInt64(field.utf8.count).bigEndian) { h.update(bufferPointer: $0) }
            h.update(data: Data(field.utf8))
        }
        return Data(h.finalize()).base64EncodedString()
    }
}

public struct TrialCase: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var input: String
    public var expectation: String?
    public var baseline: TrialAnswer?
    public var challenger: TrialAnswer?

    public init(input: String = "", expectation: String? = nil, baseline: TrialAnswer? = nil, challenger: TrialAnswer? = nil) {
        id = UUID()
        self.input = input
        self.expectation = expectation
        self.baseline = baseline
        self.challenger = challenger
    }

    public subscript(arm: TrialArm) -> TrialAnswer? {
        get { arm == .baseline ? baseline : challenger }
        set {
            if arm == .baseline { baseline = newValue }
            else { challenger = newValue }
        }
    }
}

public struct TrialPlan: Codable, Equatable, Sendable {
    public static let caseLimit = 48
    public static let checkLimit = 8
    public static let textLimit = 64_000
    public static let byteLimit = 1_048_576

    public var title: String
    public var baseline, challenger: TrialCandidate
    public var checks: [TrialCheck]
    public var cases: [TrialCase]

    public init(title: String = "", baseline: TrialCandidate = .init(), challenger: TrialCandidate = .init(),
                checks: [TrialCheck] = [.init()], cases: [TrialCase] = [.init()]) {
        self.title = title
        self.baseline = baseline
        self.challenger = challenger
        self.checks = checks
        self.cases = cases
    }

    public subscript(arm: TrialArm) -> TrialCandidate {
        get { arm == .baseline ? baseline : challenger }
        set {
            if arm == .baseline { baseline = newValue }
            else { challenger = newValue }
        }
    }

    public var references: [TrialRun] { cases.flatMap { [$0.baseline?.reference, $0.challenger?.reference].compactMap { $0 } } }

    public func validate() throws {
        func line(_ text: String, _ name: String, upTo count: Int) throws {
            guard !text.agentTrimmed.isEmpty, text.utf8.count <= count * 8, text.count <= count,
                  text.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else {
                throw DaymarkError("Give \(name) one line of up to \(count) characters.")
            }
        }
        try line(title, "the trial", upTo: 100)
        for side in TrialArm.allCases {
            try line(self[side].name, "each candidate", upTo: 100)
            guard self[side].instructions.utf8.count <= Self.textLimit else {
                throw DaymarkError("Keep each candidate’s instructions within 64,000 UTF-8 bytes.")
            }
        }
        guard baseline.name.agentTrimmed.lowercased() != challenger.name.agentTrimmed.lowercased() else {
            throw DaymarkError("Use distinct names for the baseline and challenger.")
        }
        guard (1...Self.checkLimit).contains(checks.count) else { throw DaymarkError("Include one to eight checks.") }
        for check in checks { try line(check.question, "each check", upTo: 240) }
        guard Set(checks.map { $0.question.agentTrimmed.lowercased() }).count == checks.count else {
            throw DaymarkError("Remove repeated checks so each counts once.")
        }
        guard (1...Self.caseLimit).contains(cases.count), Set(cases.map(\.id)).count == cases.count else {
            throw DaymarkError("Include 1 to \(Self.caseLimit) distinct cases.")
        }
        var inputs = Set<String>(), used = Set<UUID>()
        for (i, row) in cases.enumerated() {
            guard row.input.utf8.count <= 16_000, !row.input.agentTrimmed.isEmpty else {
                throw DaymarkError("Case \(i + 1) needs an input within 16,000 UTF-8 bytes.")
            }
            guard (row.expectation?.utf8.count ?? 0) <= 16_000 else {
                throw DaymarkError("Keep the expected behavior in case \(i + 1) within 16,000 UTF-8 bytes.")
            }
            guard inputs.insert(row.input.agentTrimmed).inserted else {
                throw DaymarkError("Case \(i + 1) repeats an earlier input. Keep one case per input.")
            }
            for arm in TrialArm.allCases {
                guard let answer = row[arm] else { continue }
                switch answer.source {
                case let .supplied(text, usage):
                    guard text.utf8.count <= Self.textLimit, !text.agentTrimmed.isEmpty else {
                        throw DaymarkError("Supply a nonempty answer within 64,000 UTF-8 bytes or mark it missing in case \(i + 1).")
                    }
                    try usage?.validate()
                case .run(let reference):
                    guard used.insert(reference.id).inserted else {
                        throw DaymarkError("A run in case \(i + 1) is already in use. Each run can appear once.")
                    }
                case .failed: break
                }
            }
        }
        guard try Database.encoder().encode(self).count <= Self.byteLimit else {
            throw DaymarkError("The trial exceeds 1 MiB. Divide the cases into smaller trials.")
        }
    }
}

public enum TrialPhase: String, Codable, Sendable {
    case draft, grading, revealed
    public var label: String {
        switch self {
        case .draft: "Draft"
        case .grading: "Blind review"
        case .revealed: "Results"
        }
    }
}

public struct BlindTrial: Record {
    public static let kind = "blindTrial"
    public let id: UUID
    public internal(set) var revision = UUID()
    public internal(set) var plan: TrialPlan
    public internal(set) var phase = TrialPhase.draft
    public internal(set) var updatedAt: Date?
    public internal(set) var revealedAt: Date?
    var first = [TrialArm]()
    var unavailableAtReveal = [UUID]()
    public internal(set) var events = [TrialGradeEvent]()
    public internal(set) var approved: TrialSummary?

    init(_ plan: TrialPlan) {
        id = UUID()
        self.plan = plan
    }

    public func grade(for row: UUID) -> TrialGrade? { events.last { $0.caseID == row }?.grade }

    public func firstArm(afterReveal index: Int) -> TrialArm? {
        phase == .revealed && first.indices.contains(index) ? first[index] : nil
    }
}
