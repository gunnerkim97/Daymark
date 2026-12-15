import Foundation

extension MemoryAnswer {
    private struct Span: Decodable {
        let source: Int
        let quote: String
    }

    static func jsonObject(_ raw: String) -> [String: Any]? {
        guard raw.utf8.count <= 65_536 else { return nil }
        var text = raw.agentTrimmed
        let fence = String(repeating: "\u{60}", count: 3)
        if text.hasPrefix(fence), text.hasSuffix(fence), let end = text.firstIndex(of: "\n"),
           [fence, fence + "json"].contains(text[..<end].lowercased()) {
            text = String(text[end...].dropLast(3)).agentTrimmed
        }
        guard text.first == "{", text.last == "}" else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
    }

    /// A model may type a straight apostrophe inside a word such as
    /// “today’s”. Locate only a unique, otherwise byte-identical span.
    /// Never accept accent, quote delimiter, digit or whitespace edits.
    static func recoverApostrophe(_ quote: String, in excerpt: String) -> String? {
        func folded(_ value: String) -> String {
            value.replacingOccurrences(of: "’", with: "'", options: .literal)
        }
        func latin(_ value: Character) -> Bool {
            value.isLetter && String(value).range(of: #"^\p{Latin}\p{M}*$"#, options: .regularExpression) != nil
        }
        guard !quote.isEmpty, quote.count <= excerpt.count,
              quote.contains("'") || quote.contains("’") else { return nil }
        let haystack = folded(excerpt), needle = folded(quote)
        guard let first = MemoryExtraction.range(of: needle, in: haystack),
              let last = haystack.range(of: needle, options: [.literal, .backwards]),
              first == last else { return nil }
        let start = haystack.distance(from: haystack.startIndex, to: first.lowerBound)
        let original = String(excerpt.dropFirst(start).prefix(quote.count))
        guard folded(original).utf8.elementsEqual(needle.utf8),
              !original.utf8.elementsEqual(quote.utf8) else { return nil }
        let source = Array(excerpt), length = quote.count
        for (offset, pair) in zip(original, quote).enumerated() where pair.0 != pair.1 {
            let i = start + offset
            guard (pair.0 == "’" && pair.1 == "'") || (pair.0 == "'" && pair.1 == "’"),
                  offset > 0, offset + 1 < length, i + 1 < source.count,
                  latin(source[i - 1]), latin(source[i + 1]) else { return nil }
            // A closing quote before a suffix can look like an apostrophe.
            // Inspect even opening delimiters clipped out of the proposed quote.
            let prefix = String(source[..<i])
            if prefix.contains("‘") || prefix.range(of: #"(^|[^\p{L}\p{M}])'\p{L}"#, options: .regularExpression) != nil {
                return nil
            }
        }
        return original
    }

    /// Some clients flatten paired quotation marks and render an em dash
    /// as two hyphens. Match only a single continuous original. Neither
    /// numbers, operators, spacing nor lexical characters are normalized.
    static func recoverTypography(_ quote: String, in excerpt: String) -> String? {
        guard !quote.isEmpty, quote.utf8.count <= excerpt.utf8.count,
              quote.contains(" -- ") || quote.contains("'") || quote.contains("\"") else { return nil }
        // Track the original indices. An em dash expands by one character.
        func flatten(_ text: String, apostrophes: Bool) -> String {
            var value = text.replacingOccurrences(of: " — ", with: " -- ", options: .literal)
            for (open, close, plain) in [("‘", "’", "'"), ("“", "”", "\"")] {
                // Both delimiters must be in the proposed citation. No nesting,
                // code or numeric units. Require at least one letter per title.
                let pattern = open + #"([\p{L}\p{M}][\p{L}\p{M} ]{0,79})"# + close
                value = value.replacingOccurrences(of: pattern, with: plain + "$1" + plain, options: .regularExpression)
            }
            if apostrophes { value = value.replacingOccurrences(of: "’", with: "'", options: .literal) }
            return value
        }
        let haystack = flatten(excerpt, apostrophes: true)
        let needle = quote.replacingOccurrences(of: "’", with: "'", options: .literal)
        guard let hit = MemoryExtraction.range(of: needle, in: haystack),
              let last = haystack.range(of: needle, options: [.literal, .backwards]), last == hit else { return nil }
        var positions = [String.Index]()
        for i in excerpt.indices {
            positions.append(i)
            let next = excerpt.index(after: i)
            if excerpt[i] == "—", i != excerpt.startIndex, next != excerpt.endIndex,
               excerpt[excerpt.index(before: i)] == " ", excerpt[next] == " " { positions.append(i) }
        }
        positions.append(excerpt.endIndex)
        guard positions.count == haystack.count + 1 else { return nil }
        let lo = haystack.distance(from: haystack.startIndex, to: hit.lowerBound)
        let hi = haystack.distance(from: haystack.startIndex, to: hit.upperBound)
        let original = String(excerpt[positions[lo]..<positions[hi]])
        let plain = flatten(original, apostrophes: false)
        guard !plain.utf8.elementsEqual(original.utf8),
              plain.utf8.elementsEqual(quote.utf8) || recoverApostrophe(quote, in: plain) != nil else { return nil }
        return original
    }

    static func decode(_ raw: String, request: Request, recoverTypography: Bool = false) throws -> (points: [Point], discarded: Int) {
        let invalid = DaymarkError("The model didn’t return a readable list of cited points. Try another connection.")
        guard let envelope = jsonObject(raw),
              envelope.count == 1, let rows = envelope["points"] as? [Any], rows.count <= 6 else { throw invalid }
        var points = [Point]()
        var seen = Set<String>()
        for (index, raw) in rows.enumerated() {
            guard let row = raw as? [String: Any], row.count == 2,
                  let words = (row["text"] as? String)?.agentTrimmed, !words.isEmpty, words.count <= 600,
                  MemoryExtraction.safeText(words), MemoryScreen.allowed(words),
                  let references = row["citations"] as? [[String: Any]], (1...3).contains(references.count) else { continue }
            var citations = [Citation]()
            for reference in references {
                guard reference.count == 2, let data = try? JSONSerialization.data(withJSONObject: reference),
                      let span = try? JSONDecoder().decode(Span.self, from: data),
                      let source = request.sources.first(where: { $0.id == span.source }),
                      !citations.contains(where: { $0.id == source.id }),
                      span.quote.contains(where: { $0.isLetter || $0.isNumber }) else { break }
                if let range = MemoryExtraction.range(of: span.quote, in: source.excerpt) {
                    citations.append(Citation(source: source, quote: String(source.excerpt[range])))
                } else if recoverTypography, let original = recoverApostrophe(span.quote, in: source.excerpt) {
                    citations.append(Citation(source: source, quote: original, restoredApostrophe: true))
                } else if recoverTypography, let original = Self.recoverTypography(span.quote, in: source.excerpt) {
                    citations.append(Citation(source: source, quote: original, restoredTypography: true))
                } else { break }
            }
            // Never keep a partial chain when one of its citations failed.
            guard citations.count == references.count, seen.insert(MemoryKey.normalize(words)).inserted else { continue }
            points.append(Point(id: index + 1, text: words, citations: citations))
        }
        return (points, rows.count - points.count)
    }
}

extension AgentService {
    /// This exchange records usage and status only. The normal task prompt,
    /// autobrief, retries, follow-ups and stored transcripts are bypassed.
    public func answerFromMemory(_ request: MemoryAnswer.Request,
                                 approved: Bool = false) async throws -> MemoryAnswer.Reply {
        guard approved else { throw DaymarkError("Review and approve this question and its destination first.") }
        try Task.checkCancellation()
        try request.claim.take()
        let memory = MemoryService(database: database)
        let scan = try request.validate(in: memory)
        let profile = request.profile
        let id = try database.transaction {
            try request.authorize(database, scan: scan)
            var run = AgentRun(title: request.isReview ? "Check Memory answer" : "Ask Memory", agent: profile.name, provider: profile.provider,
                               model: profile.model, request: .init(prompt: "", profileID: profile.id, role: .researcher))
            run.memoryAnswer = true
            run.status = .running
            run.summary = "Reviewing selected evidence"
            run.destination = profile.destination
            run.startedAt = Date()
            run.ownerProcessID = ProcessInfo.processInfo.processIdentifier
            try database.save(run)
            return run.id
        }
        let response: AgentResponse
        do {
            response = try await sendReviewedMemory(request, id: id)
            try Task.checkCancellation()
            try response.usage.validate()
        } catch is CancellationError {
            _ = try? cancel(id)
            throw CancellationError()
        } catch {
            _ = try? finishReviewedMemory(id, kind: .answer, usage: nil, success: false)
            throw DaymarkError("Couldn’t review the evidence. Check the connection and run a fresh search.")
        }
        let decoded = Result { try MemoryAnswer.assess(response.text, request: request, draft: request.review?.draft.assessment) }
        let allowed = (try? request.validate(in: memory)) != nil
        let (run, sequence) = try finishReviewedMemory(id, kind: .answer, usage: response.usage.priced(using: profile),
                                                success: allowed && (try? decoded.get()) != nil)
        guard run.status != .cancelled else { throw CancellationError() }
        try Task.checkCancellation()
        guard allowed else { throw MemoryAnswer.changed }
        let result = try decoded.get()
        guard run.status == .completed else { throw MemoryAnswer.changed }
        try memory.checkAnswerPreview(request)
        return MemoryAnswer.Reply(assessment: result, request: request, runSequence: sequence, run: run)
    }
}
