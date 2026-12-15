import Foundation

extension MemoryAnswer {
    /// Independent of the reviewer's coverage vote. Only flag a disagreement
    /// when two selected accounts make parallel statements about the same
    /// thing. Comparing bare numbers across unrelated passages is unsafe.
    struct CoverageCheck {
        let comparison: Bool
        let multiple: Bool
        let placeAndTime: Bool
        let conflicting: Bool

        init(question: String, sources: [Source]) {
            let q = MemoryKey.normalize(question)
            let certainty = q.has(#"\b(confirm(?:ed)?|definit(?:e|ely)|certain(?:ty)?|authoritative|single (?:value|number)|for sure)\b|확정|분명|확실|단정"#)
            // Distinguish "we agree to meet" from "the notices agree that...".
            comparison = q.has(#"\bagree\b(?!\s+(?:to|that)\b)|\b(disagree|consistent|inconsistent|contradict|conflict|both be true)\b|\b(sources|reports|accounts|notices|statements|records)\b.{0,48}\b(?:agree|the same)\b|\b(both|two)\b.{0,48}\bthe same\b|\bboth\b.*\b(right|true|correct)\b|일치|불일치|모순|상충|서로 다|같은 (?:말|내용|수치|의견)|둘 다 맞"#)
            placeAndTime = q.has(#"\b(where|location|venue)\b|어디|장소|위치"#)
                && q.has(#"\b(when|date|time)\b|언제|몇\s*시|시간|날짜"#)
                && q.has(#"\b(and|also|plus)\b|(?:고|과|와|랑)\s|언제\s*어디|어디\S*\s*언제|,|[?].+"#)
            let parallelFields = q.has(#"\b(fee|cost|rate|price|owner|leader|deadline|date|time|venue|location|name|size|weight|count)\b.{0,20}\band\b.{0,36}\b(fee|cost|rate|price|owner|leader|deadline|date|time|venue|location|name|size|weight|count)\b"#)
                || q.has(#"(?:비용|료|금액|기한|마감일|담당자|장소|인원|시간|수량|가격)(?:와|과|랑)\s.{0,18}(?:비용|료|금액|기한|마감일|담당자|장소|인원|시간|수량|가격)"#)
            multiple = placeAndTime || parallelFields || q.has(#"\b(who|whose|what|which|how|when|where|why)\b.+\b(and|also|plus)\b.{0,24}\b(who|whose|what|which|how|when|where|why)\b"#)
                || q.has(#"[?].+[?]|(?:언제|어디|누가|누구|몇|얼마|무슨|이름|인원|번호|장소|시간|날짜|기한|가격|수량).+(?:그리고|(?:과|와|랑|하고|고)\s).*(?:언제|어디|어느|누가|누구|몇|얼마|이름|인원|번호|장소|시간|날짜|기한|가격|수량)"#)
                || q.has(#"(?:인원|번호|이름|위치|일시|비용|가격|수량|날짜|장소|시간|기한)(?:과|와|랑)\s.+(?:얼마|이름|무엇|언제|어디|몇|알려)"#)
            let explicit = comparison || certainty
            let clock = q.has(#"\b(?:what time|which time|when|start time|end time|different times)\b|몇\s*시|시각|언제"#)
            let count = q.has(#"\b(?:how many|number of|count|total)\b|몇(?!\s*시)|수량|부수|인원|개수"#)
            conflicting = (explicit || clock || count) && Self.disagreement(
                sources, question: q, explicit: explicit, clock: clock, count: count)
        }

        private static func disagreement(_ sources: [Source], question: String,
                                         explicit: Bool, clock: Bool, count: Bool) -> Bool {
            var observations = [(Set<String>, String)]()
            let queryTerms = Set(question.split { !$0.isLetter }.map(String.init))
            func anchors(_ text: String) -> Set<String> {
                let skip = Set(["the", "was", "were", "will", "have", "that", "this", "can", "and", "does", "both",
                                "number", "reported", "report", "count", "same", "two", "single", "final", "confirmed"])
                let words = text.split { !$0.isLetter }.map(String.init)
                return Set(words.filter { word in
                    guard !skip.contains(word), word.count > 1 else { return false }
                    if word.range(of: "[가-힣]", options: .regularExpression) != nil {
                        return question.contains(String(word.prefix(2)))
                    }
                    return word.count >= 3 && queryTerms.contains(word)
                }.map { $0.has(#"[가-힣]"#) ? String($0.prefix(2)) : $0 })
            }
            // Beyond exact parallels, only compare values when two named
            // anchors from a request for agreement coincide. Require the
            // same count unit or opposing access rules in both accounts.
            func contrasts(_ text: String, _ value: String) -> Bool {
                var shared = anchors(text)
                guard shared.count >= 2 else { return false }
                if !value.hasPrefix("access:") { shared.formUnion(text.matches(Field.qualifiers)) }
                defer { observations.append((shared, value)) }
                return observations.contains { prior in
                    prior.0 == shared && prior.1 != value &&
                        prior.1.split(separator: ":").first == value.split(separator: ":").first
                }
            }
            var seen = [String: String]()
            var fields = [Field: Int]()
            for source in sources {
                if explicit && source.conflicting { return true }
                let text = MemoryKey.normalize(source.excerpt)
                    .substituting(#"^(?:the )?(?:one|other|first|second|another|a|an|1st|2nd) (?=report|notice|record|account|document|source|memo|note|statement|list|email|letter)"#, "")
                    .substituting(#"^(?:첫(?:째|번째| 번째)?|두 번째|둘째|다른|한|나머지)\s*(?=자료|기록|공지|문서|안내|기사|메모|출처|발표|주장|증언|보고)"#, "")
                    .trimmingCharacters(in: .punctuationCharacters)
                guard text.count >= 8, !text.has(#"\b(replace[ds]?|revised|formerly|instead|previous(?:ly)?|correct(?:ed|ion)|superseded|rescheduled|used to|original(?:ly)?|old|draft|earlier|outdated)\b|대신|수정|정정|변경|이전|대체|초안|원래|기존|취소"#) else { continue }
                if clock || count, let (field, value) = Field.read(text, question: question,
                                                                   anchors: anchors(text), clock: clock, count: count) {
                    if let other = fields[field], other != value { return true }
                    fields[field] = value
                }
                guard explicit else { continue }
                // Require an identical sentence apart from the contested
                // value or polarity. One number only avoids mixing dates,
                // reference codes and quantities within the same statement.
                let numbers = text.split(whereSeparator: { !$0.isNumber })
                if numbers.count == 1, let digits = numbers.first, digits.count < 10 {
                    let key = text.substituting(#"\p{N}+"#, "#")
                    if let previous = seen[key], previous != String(digits) { return true }
                    seen[key] = String(digits)
                    if let number = text.range(of: String(digits)),
                       let unit = text[number.upperBound...].split(whereSeparator: { !$0.isLetter }).first,
                       !text.has(#"[\d][.,:/-][\d]"#), !["of", "on", "at", "in", "by"].contains(unit),
                       contrasts(text, "\(unit):\(digits)") { return true }
                }
                let open = text.has(#"\b(open|opens|accessible|permitted|allowed)\b|개방|운영합니다|출입 가능|허용"#)
                let closed = text.has(#"\b(closed|closes|inaccessible|forbidden|prohibited)\b|폐쇄|휴관|휴무|출입 불가|금지"#)
                if open != closed && !text.has(#"\b(not|never|until|unless|except)\b|않|제외|까지"#),
                   contrasts(text, open ? "access:yes" : "access:no") { return true }
                let yes = #"\b(?:allowed|permitted|approved|accepted|authorized|open)\b|허용|승인|가능"#
                let no = #"\b(?:not (?:allowed|permitted|approved|accepted|authorized|open)|prohibited|forbidden|banned|denied|rejected|closed)\b|금지|불허|거절|불가능"#
                let negative = text.has(no)
                if negative || text.has(yes) {
                    let key = text.substituting(negative ? no : yes, "?")
                    guard !key.has(yes), !key.has(no) else { continue }
                    let value = negative ? "negative" : "positive"
                    if let previous = seen[key], previous != value { return true }
                    seen[key] = value
                }
            }
            return false
        }

        /// Ordinary questions need stronger evidence of a dispute. Match the
        /// requested field locally and keep dates and identifiers in the key.
        /// Leave ambiguous or multiple measurements to the reviewer.
        private struct Field: Hashable {
            let anchors: Set<String>
            let scope: Set<String>
            let label: [String]
            let unit: String

            private static let references = #"\b[\p{L}\d_-]*\d[\p{L}\d_-]*\b"#
            private static let reporting: Set<String> = [
                "at", "is", "the", "was", "are", "of", "has", "had", "holds", "held", "lists", "reports",
                "shows", "says", "contains", "contained", "recorded"
            ]
            static let qualifiers = #"\b(?:[a-z]+day|mon|tue|wed|thu|fri|sat|sun|jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:tember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?|last|next|first|second|morning|evening|afternoon|night|tomorrow|east|west|north|south|sold|left|remaining|included|excluded|(?:room|gate|lot|hall|team|group|batch|round|section) [a-z])\b|[월화수목금토일]요일|어제|오늘|내일|지난|이번|다음|오전|오후|동쪽|서쪽|남쪽|북쪽|포함|제외|잔여|판매|예정|계획"#

            static func read(_ text: String, question: String, anchors: Set<String>,
                             clock: Bool, count: Bool) -> (Field, Int)? {
                let subjects = anchors.subtracting(["what", "how", "many", "time", "for", "are", "the", "from",
                                                    "when", "total", "notes", "times", "different", "about"])
                guard !subjects.isEmpty,
                      !text.has(#"\b(?:not|about|approximately|around|estimated|proposed|planned|expected|at least|at most|before|after|until)\b|미정|가량|예상|예정|계획|이상|이하|미만|이후|이전"#) else { return nil }
                let requested = Set(question.matches(references) + question.matches(qualifiers))
                var observation: (Field, Int)?
                let times = clock ? text.matches(#"(?<![\w:])(?:[01]?\d|2[0-3]):[0-5]\d(?:\s*[ap]\.?m\.?)?(?![\w:])"#) : []
                let amounts = count ? text.matches(#"(?<![\w.,:/#-])\d{1,9}\s*(?:[a-z]{2,}|[가-힣]+)\b"#) : []
                for span in times + amounts {
                    guard let range = text.range(of: span) else { continue }
                    let value: Int, unit: String
                    if span.contains(":") {
                        let parts = span.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
                        guard parts.count == 2 else { continue }
                        let period = span.filter(\.isLetter)
                        guard period.isEmpty || (1...12).contains(parts[0]) else { continue }
                        let hour = period.isEmpty ? parts[0] : parts[0] % 12 + (period == "pm" ? 12 : 0)
                        value = 60 * hour + parts[1]
                        unit = period.isEmpty ? "clock" : "clock with period"
                    } else {
                        let digits = span.prefix(while: \.isNumber)
                        let word = String(span.dropFirst(digits.count).drop(while: \.isWhitespace))
                        unit = word.substituting(#"(?<=[가-힣])(?:입니다|이다|이었다|이었어요|을|를|이|가|은|는|에|으로)$"#, "")
                        let asked = unit.has(#"[가-힣]"#) ? question.contains(unit) :
                            question.split(whereSeparator: { !$0.isLetter }).contains(Substring(unit))
                        guard let amount = Int(digits), !requested.contains(span), asked,
                              !["of", "in", "at", "to", "on", "and", "for", "by", "년", "월", "일", "시", "번"].contains(unit)
                        else { continue }
                        value = amount
                    }
                    let remaining = text.replacingCharacters(in: range, with: " ")
                    let scope = Set(remaining.matches(references) + remaining.matches(qualifiers))
                    guard requested.isSubset(of: scope) else { continue }
                    let words = text[..<range.lowerBound].split { !$0.isLetter }.map(String.init)
                    let label = Array(words.filter { !reporting.contains($0) }.suffix(2))
                    if span.contains(":"), !label.contains(where: subjects.contains) { continue }
                    // With two plausible values in one account, defer to review.
                    guard observation == nil else { return nil }
                    // A lone match such as "guests" needs identical surrounding words.
                    let context = subjects.count >= 2 && label.count == 2 ? label : [remaining]
                    observation = (Field(anchors: subjects, scope: scope, label: context, unit: unit), value)
                }
                return observation
            }
        }

        func partial(_ points: [Point]) -> Bool {
            guard !points.isEmpty else { return false }
            let ids = Set(points.flatMap { $0.citations.map(\.id) })
            if comparison && ids.count < 2 { return true }
            // The draft asks for one fact per point. A single short claim
            // with no second value cannot settle a multi-part request.
            guard multiple, points.count == 1, let text = points.first?.text else { return false }
            let answer = text.lowercased()
            if placeAndTime {
                let time = answer.has(#"\b(noon|midnight|morning|evening|tonight|today|tomorrow|[a-z]+day)\b|\d\s*(:\d|[ap]m|시|월|일)|저녁|정오|요일|내일|오늘|오전|오후"#)
                let place = text.has(#"\b(?:at|in|near|from|outside|inside)\s+(?:the\s+)?[A-Z]|\b(?:Hall|Station|Terminal|Room|Building)\b|[가-힣](?:에서|관|역|동|층|실)"#)
                if time && place { return false }
            }
            let values = answer
                .substituting(#"\d{1,2}:\d{2}|\d+\s*시\s*\d+\s*분|\d+(?:[,.]\d+)+"#, "0")
            return !values.has(#"\b(and|also|plus)\b|그리고|[가-힣](?:고|과|와|며)\s|\d\D+\d|[,;]\s"#)
        }
    }
}

private extension String {
    func matches(_ pattern: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        return expression.matches(in: self, range: NSRange(startIndex..., in: self)).compactMap {
            Range($0.range, in: self).map { String(self[$0]) }
        }
    }
    func has(_ pattern: String) -> Bool { range(of: pattern, options: .regularExpression) != nil }
    func substituting(_ pattern: String, _ replacement: String) -> String {
        replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
    }
}
