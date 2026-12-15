import Foundation

extension MemoryAnswer {
    public enum Status: String, Sendable, CaseIterable {
        case verified, inferred, incomplete, disputed, unknown
    }

    struct Assessment: Sendable {
        var points: [Point] = []
        var discarded = 0
        var status: Status = .unknown
        var reasons: [String] = []
        var checks: [Int: EvidenceCheck] = [:]

        mutating func note(_ reason: String) {
            if !reasons.contains(reason) { reasons.append(reason) }
        }
    }

    private static func reason(_ issue: String) -> String {
        switch issue {
        case "identifier": return "Identifier mismatch"
        case "subject": return "Different subject"
        case "number": return "Number mismatch"
        case "date": return "Date mismatch"
        case "unit": return "Unit mismatch"
        case "polarity": return "Negation mismatch"
        case "detail": return "Missing detail"
        default: return "Citation mismatch"
        }
    }

    // A quote can be genuine even when the response is a question, a
    // restatement of the request or a declaration that no answer was found.
    // Preserve explicit source statements about an unknown or pending status.
    private static func nonAnswer(_ point: Point, question: String) -> Bool {
        let words = MemoryKey.normalize(point.text)
        let trim = CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines)
        if words.trimmingCharacters(in: trim) == MemoryKey.normalize(question).trimmingCharacters(in: trim) {
            return true
        }
        let refusal = #"\b(?:unknown (?:person|date|amount|location)|(?:not (?:specified|provided|given|mentioned|stated|known|available|clear)|unclear|unknown)(?: in (?:the )?(?:source|passage|text)s?)?[.!]?$|(?:does not|do not|doesn't|don't) (?:specify|mention|provide|say|indicate)|(?:cannot|can't|unable to) (?:determine|answer|tell)|insufficient (?:evidence|information))|(?:알 수 없|확인할 수 없|(?:정보|근거)가 (?:없|부족)|(?:명시|제공|언급)되[지진] 않|불명확|미상입니다)"#
        func declines(_ text: String) -> Bool { text.range(of: refusal, options: .regularExpression) != nil }
        if words.hasSuffix("?") && !point.citations.contains(where: { MemoryKey.normalize($0.quote).contains(words) }) {
            return true
        }
        return declines(words) && !point.citations.contains { declines(MemoryKey.normalize($0.source.excerpt)) }
    }

    /// Run the same pipeline for live responses and offline evaluation. A
    /// rejected proposal never enters the independent reviewer's context.
    static func assess(_ raw: String, request: Request, draft: Assessment?) throws -> Assessment {
        let coverage = CoverageCheck(question: request.question, sources: request.sources)
        if let draft { return try review(raw, draft: draft, coverage: coverage) }
        let json = draftJSON(raw)
        guard let object = jsonObject(json), unambiguous(json, object: object) else {
            throw DaymarkError("The model didn’t return an unambiguous list of cited points. Try another connection.")
        }
        let decoded = try decode(json, request: request, recoverTypography: true)
        var result = Assessment(discarded: decoded.discarded)
        if json != raw { result.note("Duplicate bracket removed") }
        if decoded.discarded > 0 { result.note("Invalid or duplicate citation") }
        for point in decoded.points {
            guard !nonAnswer(point, question: request.question) else {
                result.discarded += 1
                result.note("No conclusion")
                continue
            }
            let check = try EvidenceBridge.check(question: request.question, claim: point.text,
                                                 quotes: point.citations.map(\.quote),
                                                 passages: point.citations.map(\.source.excerpt))
            guard !check.isBlocked else {
                result.discarded += 1
                for code in check.issues { result.note(reason(code)) }
                continue
            }
            if point.citations.contains(where: \.restoredApostrophe) {
                result.note("Original apostrophe restored")
            }
            if point.citations.contains(where: \.restoredTypography) {
                result.note("Original punctuation restored")
            }
            let id = result.points.count + 1
            result.checks[id] = check
            result.points.append(Point(id: id, text: point.text, citations: point.citations))
        }
        if !result.points.isEmpty { result.status = .incomplete }
        else if coverage.conflicting {
            result.status = .disputed
            result.note("Conflicting accounts")
        } else if result.discarded == 0 { result.note("No answer in the draft") }
        return result
    }

    private enum Coverage: String, Decodable { case complete, partial, disputed, none }
    private enum Verdict: String, Decodable { case direct, inferred, partial, disputed, unsupported }
    private struct Check: Decodable {
        let point: Int
        let verdict: Verdict
        let sources: [Int]
    }
    private struct Decision: Decodable {
        let coverage: Coverage
        let checks: [Check]
    }

    /// The second response is a vote over fixed point IDs, never replacement
    /// prose or new evidence. Refuse duplicate, missing or substituted bindings.
    private static func review(_ raw: String, draft: Assessment, coverage: CoverageCheck) throws -> Assessment {
        let invalid = DaymarkError("The reviewer didn’t check each point and its sources. Try another reviewer.")
        guard !draft.points.isEmpty, let json = jsonObject(raw), unambiguous(raw, object: json),
              json.count == 2, let rows = json["checks"] as? [[String: Any]],
              rows.count == draft.points.count, rows.allSatisfy({ $0.count == 3 }),
              let bytes = try? JSONSerialization.data(withJSONObject: json),
              let decision = try? JSONDecoder().decode(Decision.self, from: bytes),
              Set(decision.checks.map(\.point)) == Set(draft.points.map(\.id)) else { throw invalid }
        var result = Assessment(discarded: draft.discarded, reasons: draft.reasons)
        for var point in draft.points {
            guard let vote = decision.checks.first(where: { $0.point == point.id }),
                  vote.sources.sorted() == point.citations.map(\.id).sorted(),
                  let check = draft.checks[point.id], !check.isBlocked else { throw invalid }
            let conflicting = point.citations.contains { $0.source.conflicting }
            let indirect = point.citations.contains {
                $0.source.fact.trust == .inference || $0.source.proof.trust == .inference
            }
            if decision.coverage == .none || vote.verdict == .unsupported || vote.verdict == .partial {
                // A partly supported compound sentence cannot be split safely.
                result.discarded += 1
                result.note(vote.verdict == .partial ? "Partly supported claim" : "Unsupported claim")
                continue
            }
            if conflicting || coverage.conflicting || vote.verdict == .disputed || decision.coverage == .disputed {
                point.status = .disputed
                result.note("Conflicting accounts")
            } else if indirect || vote.verdict == .inferred || !check.isDirect {
                point.status = .inferred
                result.note(indirect ? "Inferred source" : vote.verdict == .inferred ? "Deduction" : "Indirect support")
            } else {
                point.status = .verified
            }
            result.points.append(point)
        }
        let missing = decision.coverage == .partial || coverage.partial(result.points)
        if coverage.conflicting || decision.coverage == .disputed || result.points.contains(where: { $0.status == .disputed }) {
            result.status = .disputed
            result.note("Conflicting accounts")
        } else if result.points.isEmpty {
            result.status = .unknown
        } else if missing || result.discarded > 0 {
            result.status = .incomplete
            if missing { result.note("Part of the question remains open") }
        } else {
            result.status = result.points.contains(where: { $0.status == .inferred }) ? .inferred : .verified
        }
        return result
    }
}
