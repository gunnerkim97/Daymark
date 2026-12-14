import Foundation

/// Small, offline grammar shared by quick capture and batch review. Only
/// complete words are shortcuts. Unconsumed spans retain their original text.
struct CaptureSyntax {
    enum Value {
        case plan(Date), deadline(Date), clock(Int), duration(Int)
        case repeating(Repetition, Date?), priority(Int), project(String), tag(String)
    }

    struct Token {
        let raw: String
        let gap: String
        let key: String
    }

    let tokens: [Token]
    let today: Date
    let calendar: Calendar

    init(_ text: String, now: Date, calendar: Calendar) {
        self.calendar = calendar
        today = calendar.startOfDay(for: now)

        // Quoted passages are literal, including interior whitespace. A
        // quoted project name is one token, even if it includes shortcuts.
        let words = text.split(whereSeparator: \.isWhitespace)
        var tokens: [Token] = []
        var previous = text.startIndex
        var index = 0
        while index < words.count {
            let start = words[index].startIndex
            let word = words[index]
            let project = word.first == "+"
            let first = project ? word.dropFirst() : word
            let endQuote: Character? = first.first == "\"" ? "\"" : (first.first == "“" ? "”" : nil)
            if let endQuote, first.count == 1 || first.last != endQuote {
                while index + 1 < words.count {
                    index += 1
                    if words[index].last == endQuote { break }
                }
            }
            let end = words[index].endIndex
            let raw = String(text[start..<end])
            let key = endQuote == nil || project ? raw.lowercased() : ""
            tokens.append(Token(raw: raw, gap: String(text[previous..<start]), key: key))
            previous = end
            index += 1
        }
        self.tokens = tokens
    }

    func key(_ index: Int) -> String {
        tokens.indices.contains(index) ? tokens[index].key : ""
    }

    // Deliberately reject signs, separators and localized digits. This also
    // keeps integer arithmetic bounded before constructing dates or times.
    static func number<S: StringProtocol>(_ text: S, lengths: ClosedRange<Int> = 1...2) -> Int? {
        guard lengths.contains(text.utf8.count), text.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int(text)
    }

    private func read(_ index: Int) -> (Value, Int)? {
        let word = key(index)
        guard !word.isEmpty else { return nil }
        let raw = tokens[index].raw
        if word.first == "#", raw.count > 1 { return (.tag(String(raw.dropFirst())), 1) }
        if word.first == "+" {
            let name = raw.dropFirst()
            if name.first?.isLetter == true { return (.project(String(name)), 1) }
            if name.count >= 3, (name.first == "\"" && name.last == "\"") || (name.first == "“" && name.last == "”") {
                let title = name.dropFirst().dropLast().trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty, !title.contains(where: \.isNewline) { return (.project(title), 1) }
            }
            return nil
        }
        if ["!", "!!", "!!!"].contains(word) { return (.priority(word.count), 1) }
        if let match = frequency(at: index) ?? date(at: index) { return match }
        if let (start, count) = clock(at: index) { return (.clock(start), count) }
        if let (duration, count) = estimate(at: index) { return (.duration(duration), count) }
        return nil
    }

    private func literal(_ index: Int) -> String {
        let original = tokens[index].raw
        guard original.hasPrefix("\\"), !original.hasPrefix("\\\\"), original.count > 1 else { return original }
        let escaped = String(original.dropFirst())
        // Preserve paths and arbitrary backslashes. Remove the escape only
        // when the following word would trigger a standalone shortcut.
        guard !escaped.contains("\\"), !escaped.contains("/") else { return original }
        let check = CaptureSyntax(escaped, now: today, calendar: calendar)
        return check.read(0) == nil ? original : escaped
    }

    private func unresolved(at index: Int) -> String? {
        let word = key(index)
        guard !word.isEmpty else { return nil }
        // Deadlines in Daymark are whole days. Reading an attempted timed
        // deadline as the task's start could schedule it on the wrong day.
        if ["due", "by", "due:", "마감", "마감:"].contains(word),
           clock(at: index + 1) != nil || ["noon", "midnight"].contains(key(index + 1)) {
            return "Deadlines use dates only. Choose a day or keep the original text."
        }
        if word.hasSuffix("까지") {
            let prefix = word.dropLast(2)
            if prefix.first?.isNumber == true || prefix.hasPrefix("오전") || prefix.hasPrefix("오후"),
               prefix.last == "시" || prefix.last == "분" || prefix.last == "반" || prefix.contains(":") {
                return "Deadlines use dates only. Choose a day or keep the original text."
            }
        }
        var candidate = word[...]
        if candidate.hasPrefix("due:") { candidate = candidate.dropFirst(4) }
        if candidate.hasPrefix("마감:") { candidate = candidate.dropFirst(3) }
        if candidate.hasSuffix("까지") { candidate = candidate.dropLast(2) }
        if candidate.utf8.count == 10, candidate.first?.isNumber == true {
            let parts = candidate.split(separator: "-")
            if parts.count == 3, Self.number(parts[0], lengths: 4...4) != nil,
               Self.number(parts[1], lengths: 2...2) != nil, Self.number(parts[2], lengths: 2...2) != nil,
               TaskCapture.date(String(candidate), calendar: calendar) == nil {
                return "This calendar date does not exist. Check the date or keep the original text."
            }
        }
        return nil
    }

    func apply(to capture: inout TaskCapture) {
        let original = capture.task.title
        var draft = capture.task
        var project: String?
        var remaining = ""
        var lastLiteral = -1
        var index = 0
        var seen = Set<String>()
        var problem: String?
        var afterDeadline = false

        func claim(_ name: String) {
            if !seen.insert(name).inserted && problem == nil {
                problem = "More than one \(name). Choose one or keep the original text."
            }
        }
        while index < tokens.count {
            guard let (value, count) = read(index) else {
                if problem == nil { problem = unresolved(at: index) }
                if !remaining.isEmpty { remaining += lastLiteral + 1 == index ? tokens[index].gap : " " }
                remaining += literal(index)
                lastLiteral = index
                index += 1
                afterDeadline = false
                continue
            }
            let besideDeadline = afterDeadline
            afterDeadline = false
            switch value {
            case .plan(let day):
                claim("planned day")
                draft.day = day
            case .deadline(let day):
                claim("deadline")
                draft.deadline = day
                afterDeadline = true
            case .clock(let minute):
                claim("start time")
                if besideDeadline || key(index + count) == "까지" { problem = "Deadlines use dates only. Put the start time before the deadline." }
                draft.minute = minute
            case .duration(let minutes):
                claim("estimate")
                draft.duration = minutes
            case .repeating(let rule, let day):
                claim("repeat rule")
                draft.repetition = rule
                if let day { claim("planned day"); draft.day = day }
            case .priority(let priority):
                claim("priority")
                draft.priority = priority
            case .project(let name):
                claim("project")
                project = name
            case .tag(let name):
                draft.tags.append(name)
            }
            index += count
        }
        guard !remaining.isEmpty else { return }
        if let problem { capture.issue = problem; return }
        guard remaining != original else { return }
        if draft.day == nil {
            if draft.repetition == .weekdays && calendar.isDateInWeekend(today) {
                draft.day = Repetition.weekdays.next(after: today, calendar: calendar).map(calendar.startOfDay(for:))
            } else if draft.minute != nil || draft.repetition != .never {
                draft.day = today
            }
        }
        draft.title = remaining
        capture.task = draft
        capture.projectName = project
        capture.parsed = true
    }
}
