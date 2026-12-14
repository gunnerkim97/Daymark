import Foundation
import Darwin

/// An interchange packet is deliberately different from the persisted type.
/// No links, identity mapping, permissions or prior grades can be imported.
public enum TrialExchange {
    public static let limit = 1_048_576

    public enum Export: String, CaseIterable, Sendable {
        case template, pairs, results
        public var title: String {
            switch self {
            case .template: "Blank harness"
            case .pairs: "Supplied pairs"
            case .results: "Case results"
            }
        }
    }

    private struct Reply: Codable {
        let input: String
        var text: String?
        var failed: Bool?
        var usage: AgentUsage?

        func answer(_ candidate: TrialCandidate, row: Int) throws -> TrialAnswer? {
            guard input.utf8.count <= 16_000, !input.agentTrimmed.isEmpty else {
                throw DaymarkError("Repeat the tested input for each answer in case \(row).")
            }
            if let text, failed != true {
                return .supplied(text, input: input, candidate: candidate, usage: usage)
            }
            guard text == nil, usage == nil else {
                throw DaymarkError("In case \(row), a failed or missing reply cannot have text or usage.")
            }
            return failed == true ? .failed(input: input, candidate: candidate) : nil
        }
    }

    private struct Row: Codable {
        let input: String
        let expectation: String?
        let baseline: Reply?
        let challenger: Reply?
    }

    private struct Packet: Codable {
        let format: String
        let title: String
        let baseline, challenger: TrialCandidate
        let checks: [TrialCheck]
        let cases: [Row]
    }

    private struct Finding: Encodable {
        let input, outcome: String
        let expectation: String?
        let baseline, challenger: TrialScore?
        let baselineUsage, challengerUsage: AgentUsage?
    }

    private struct Results: Encodable {
        let format = "daymark.trial.results.v1"
        let title: String
        let baseline, challenger: TrialCandidate
        let checks: [TrialCheck]
        let cases: [Finding]
    }

    private static let format = "daymark.trial.v1"
    private static var tooLarge: DaymarkError { DaymarkError("Use a UTF-8 JSON file of at most 1 MiB.") }

    public static func read(_ url: URL) throws -> TrialPlan {
        let badFile = DaymarkError("Choose one regular local JSON file. Links and folders are unsupported.")
        guard url.isFileURL else { throw badFile }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw badFile }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw badFile }
        guard info.st_size <= limit else { throw tooLarge }
        var data = Data()
        while data.count <= limit, let part = try file.read(upToCount: limit + 1 - data.count), !part.isEmpty {
            data.append(part)
        }
        return try decode(data)
    }

    /// JSONDecoder can keep one of two identically named fields. Require the
    /// same key count before and after decoding, ignoring punctuation in text.
    private static func keys(in data: Data) -> Int {
        var quoted = false, escape = false, count = 0
        for byte in data {
            if escape { escape = false }
            else if byte == 0x5c && quoted { escape = true }
            else if byte == 0x22 { quoted.toggle() }
            else if byte == 0x3a && !quoted { count += 1 }
        }
        return count
    }

    public static func decode(_ data: Data) throws -> TrialPlan {
        guard data.count <= limit, String(data: data, encoding: .utf8) != nil, !data.contains(0) else { throw tooLarge }
        guard let file = try? Database.decoder().decode(Packet.self, from: data), file.format == format else {
            throw DaymarkError("Use daymark.trial.v1 with a title, two candidate definitions, checks and cases.")
        }
        let canonical = try Database.encoder().encode(file)
        guard keys(in: data) == keys(in: canonical),
              let input = try? JSONSerialization.jsonObject(with: data) as? NSDictionary,
              let normalized = try? JSONSerialization.jsonObject(with: canonical) as? NSDictionary, input == normalized else {
            throw DaymarkError("Remove repeated or unexpected fields. Omit absent values instead of writing null.")
        }
        guard (1...TrialPlan.caseLimit).contains(file.cases.count) else {
            throw DaymarkError("Import 1 to \(TrialPlan.caseLimit) cases at a time.")
        }
        let cases = try file.cases.enumerated().map { i, row in
            try TrialCase(input: row.input, expectation: row.expectation, baseline: row.baseline?.answer(file.baseline, row: i + 1),
                          challenger: row.challenger?.answer(file.challenger, row: i + 1))
        }
        let result = TrialPlan(title: file.title, baseline: file.baseline, challenger: file.challenger,
                               checks: file.checks, cases: cases)
        try result.validate()
        guard !cases.contains(where: { row in
            TrialArm.allCases.contains { row[$0]?.matches(row.input, candidate: result[$0]) == false }
        }) else { throw DaymarkError("An answer was tested on a different input. Correct the case or omit that answer.") }
        return result
    }

    public static func write(_ data: Data, to url: URL) throws {
        guard url.isFileURL, data.count <= limit else { throw tooLarge }
        let fd = open(url.path, O_WRONLY | O_NOFOLLOW | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw DaymarkError("Choose a new filename in a writable folder.") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.close()
    }

    public static func review(_ plan: TrialPlan) throws -> Data {
        try encode(.pairs, report: TrialReport(trial: BlindTrial(plan), sources: [:]))
    }

    public static func encode(_ mode: Export, report: TrialReport) throws -> Data {
        let trial = report.trial
        let plan = trial.plan
        func encoded<T: Encodable>(_ packet: T) throws -> Data {
            let encoder = Database.encoder()
            encoder.outputFormatting.insert(.prettyPrinted)
            let readable = try encoder.encode(packet)
            if readable.count <= limit { return readable }
            encoder.outputFormatting.remove(.prettyPrinted)
            return try encoder.encode(packet)
        }
        let data: Data
        guard trial.phase != .grading else { throw DaymarkError("Complete blind review before exporting.") }
        switch mode {
        case .template, .pairs:
            let cases = try plan.cases.map { row in
                func reply(_ side: TrialArm) throws -> Reply? {
                    guard mode == .pairs else { return Reply(input: row.input) }
                    guard let answer = row[side] else { return nil }
                    guard answer.matches(row.input, candidate: plan[side]) else {
                        throw DaymarkError("Update mismatched answers before exporting supplied pairs.")
                    }
                    switch answer.source {
                    case .run: return nil
                    case .failed: return Reply(input: row.input, failed: true)
                    case .supplied(let text, let usage): return Reply(input: row.input, text: text, usage: usage)
                    }
                }
                return try Row(input: row.input, expectation: row.expectation, baseline: reply(.baseline), challenger: reply(.challenger))
            }
            data = try encoded(Packet(format: format, title: plan.title, baseline: plan.baseline,
                                             challenger: plan.challenger, checks: plan.checks, cases: cases))
        case .results:
            guard trial.phase == .revealed else { throw DaymarkError("Reveal the trial before exporting results.") }
            let cases = report.rows.map { row in
                Finding(input: plan.cases[row.index].input, outcome: row.outcome.rawValue,
                        expectation: plan.cases[row.index].expectation,
                        baseline: row.baselineScore, challenger: row.challengerScore,
                        baselineUsage: row.baselineUsage, challengerUsage: row.challengerUsage)
            }
            data = try encoded(Results(title: plan.title, baseline: plan.baseline,
                                              challenger: plan.challenger, checks: plan.checks, cases: cases))
        }
        guard data.count <= limit else { throw tooLarge }
        return data
    }
}
