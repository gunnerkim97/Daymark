import Foundation

/// These are ranges a person can inspect, never generated answers. Text and
/// positions exist only while an authorized draft is open.
public struct BriefExcerpt: Sendable, Identifiable, Equatable {
    public enum Hint: String, Sendable {
        case name, url, credit, korean, words, copy, promise
    }
    public let range: NSRange
    public let text: String
    public let line: Int
    public let hints: [Hint]
    public var id: NSRange { range }
}

enum BriefScan {
    static let url = try! NSRegularExpression(pattern: #"(?i)https?://[^\s<>()\[\]]+"#)
    static let credit = try! NSRegularExpression(pattern: #"(?i)\b(?:photo(?:graphy)?\s*(?:by|:)|credit(?:s)?\s*:|courtesy\s+of)|©|(?:촬영|제공|사진|크레딧)\s*[:：]"#)
    static let hangul = try! NSRegularExpression(pattern: #"[가-힣ㄱ-ㅎㅏ-ㅣᄀ-ᇿ]{2,}"#)
    static let promise = try! NSRegularExpression(pattern: #"(?i)\b(?:will(?=\s+\p{L})|shall|promise[sd]?|guarantee[sd]?|(?:plan(?:s|ned)?|intend(?:s|ed)?|commit(?:s|ted)?) to|no later than|by (?:monday|tuesday|wednesday|thursday|friday|saturday|sunday))\b|(?:i|we)['’]ll\b|예정|약속|보장|(?:하|드리|보내|놓|받)겠|(?:할|드릴|보낼|놓을|줄|갈)게요|까지\s*(?:제출|보내|전달)"#)

    static func matches(_ pattern: NSRegularExpression, _ text: String) -> Bool {
        pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    static let stopWords: Set<String> = ["an", "and", "for", "the", "or", "by", "at", "in", "with", "from", "to",
                                           "of", "all", "one", "each", "give", "add", "every", "include", "needs"]

    static func words(_ text: String) -> Set<String> {
        Set(text.split { !$0.isLetter && !$0.isNumber }.lazy.map(String.init).filter {
            $0.count >= 2 && !stopWords.contains($0)
        })
    }

    static func split(_ range: NSRange, in text: String, visit: (NSRange, String) -> Void) {
        guard range.length > 0, let bounds = Range(range, in: text) else { return }
        var start = bounds.lowerBound, cursor = start
        func finish(_ next: String.Index) {
            let span = text[start..<next]
            if let lo = span.firstIndex(where: { !$0.isWhitespace }),
               let end = span.lastIndex(where: { !$0.isWhitespace }), !span.allSatisfy({ $0.isPunctuation || $0.isWhitespace }) {
                let selected = lo..<text.index(after: end)
                visit(NSRange(selected, in: text), String(text[selected]))
            }
            start = next
        }
        while cursor < bounds.upperBound {
            let char = text[cursor]
            let next = text.index(after: cursor)
            if char.isNewline ||
                (".?!。！？".contains(char) && (next == bounds.upperBound || text[next].isWhitespace)) {
                finish(next)
            }
            cursor = next
        }
        finish(bounds.upperBound)
    }

    static func candidate(_ sentence: String, base: Int, range: NSRange, url: Bool) -> (NSRange, String) {
        let whole = NSRange(sentence.startIndex..., in: sentence)
        if url, let found = Self.url.firstMatch(in: sentence, range: whole)?.range, let indices = Range(found, in: sentence) {
            var result = String(sentence[indices])
            while let last = result.last, ".,!?;:。！？".contains(last) { result.removeLast() }
            return (NSRange(location: base + found.location, length: result.utf16.count), result)
        }
        return (range, sentence)
    }
}

extension BriefReading {
    /// Reverse coverage includes material outside every current passage,
    /// including the rest of a partly covered sentence.
    public func uncovered() -> [BriefExcerpt] {
        guard let text, !text.isEmpty else { return [] }
        let index = BriefIndex(text)
        let covered = rows.compactMap(\.passage?.range).sorted { $0.location < $1.location }
        var result = [BriefExcerpt]()
        var offset = 0
        func append(until position: Int) {
            guard position > offset else { return }
            BriefScan.split(NSRange(location: offset, length: position - offset), in: text) { range, line in
                let promise = BriefScan.matches(BriefScan.promise, line)
                result.append(BriefExcerpt(range: range, text: line, line: index.line(at: range.location),
                                           hints: promise ? [.promise] : []))
            }
        }
        for range in covered {
            append(until: range.location)
            offset = max(offset, NSMaxRange(range))
        }
        append(until: index.raw.length)
        return result
    }

    /// Match delivery names, shared words and a small set of visible cues
    /// for captions, credits and URLs. Every result preserves the exact
    /// source occurrence. A copy of the instruction is labeled explicitly.
    public func suggestions(for requirement: UUID, limit: Int = 4) -> [BriefExcerpt] {
        guard let text, let item = review.row(requirement), limit > 0 else { return [] }
        let request = BriefText.fold(item.text)
        let deliverable = BriefText.fold(item.deliverable)
        let words = BriefScan.words(request)
        let wantsURL = ["url", "link", "링크", "주소"].contains(where: request.contains)
        let wantsCredit = ["credit", "photographer", "author", "크레딧", "사진가", "작가", "촬영"].contains(where: request.contains)
        let wantsKorean = ["korean", "한글", "한국어", "국문"].contains(where: request.contains)
        let index = BriefIndex(text)
        var picks = [(Int, BriefExcerpt)]()
        let size = min(12, limit)
        BriefScan.split(NSRange(location: 0, length: index.raw.length), in: text) { range, line in
            if Task.isCancelled { return }
            let (target, quote) = BriefScan.candidate(line, base: range.location, range: range, url: wantsURL)
            guard target.length <= BriefText.passageLimit, (try? overlaps(for: item, range: target)) != nil else { return }
            let folded = BriefText.fold(line)
            var score = 0, hints = [BriefExcerpt.Hint]()
            if !deliverable.isEmpty, folded.contains(deliverable) { score += 6; hints.append(.name) }
            if wantsURL, BriefScan.matches(BriefScan.url, quote) { score += 10; hints.append(.url) }
            if wantsCredit, BriefScan.matches(BriefScan.credit, line) { score += 9; hints.append(.credit) }
            if wantsKorean, BriefScan.matches(BriefScan.hangul, folded) { score += 8; hints.append(.korean) }
            let common = words.intersection(BriefScan.words(folded)).count
            if common > 0 { hints.append(.words); score += min(5, common * 2) }
            guard score > 0 else { return }
            if BriefText.mirrors(quote, requirement: item.text) {
                hints = [.copy]
                score = 1
            }
            let excerpt = BriefExcerpt(range: target, text: quote, line: index.line(at: target.location), hints: hints)
            picks.append((score, excerpt))
            picks.sort { $0.0 == $1.0 ? $0.1.range.location < $1.1.range.location : $0.0 > $1.0 }
            if picks.count > size { picks.removeLast() }
        }
        return picks.map(\.1)
    }
}
