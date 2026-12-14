import Foundation

extension CaptureSyntax {
    private static let weekdays = [
        "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7,
        "일요일": 1, "월요일": 2, "화요일": 3, "수요일": 4, "목요일": 5, "금요일": 6, "토요일": 7
    ]
    private static let intervals: [String: Repetition] = [
        "day": .daily, "weekday": .weekdays, "week": .weekly, "month": .monthly, "year": .yearly
    ]
    private static let koreanIntervals: [String: Repetition] = [
        "매일": .daily, "평일마다": .weekdays, "매주": .weekly, "매달": .monthly, "매월": .monthly, "매년": .yearly
    ]

    private func offset(_ days: Int) -> Date? {
        calendar.date(byAdding: .day, value: days, to: today).map(calendar.startOfDay(for:))
    }

    /// A named day is the next occurrence including today. Explicit week
    /// phrases use Monday through Sunday in both languages.
    private func weekday(_ name: String, week: Int? = nil) -> Date? {
        guard let number = Self.weekdays[name] else { return nil }
        let current = calendar.component(.weekday, from: today)
        if let week {
            return offset(week * 7 + (number + 5) % 7 - (current + 5) % 7)
        }
        return offset((number - current + 7) % 7)
    }

    func frequency(at index: Int) -> (Value, Int)? {
        let word = key(index), next = key(index + 1)
        if word == "every" || word == "매주", let day = weekday(next) {
            return (.repeating(.weekly, day), 2)
        }
        if word == "every", let rule = Self.intervals[next] { return (.repeating(rule, nil), 2) }
        if word == "on", next == "weekdays" { return (.repeating(.weekdays, nil), 2) }
        if word == "매주", next.hasSuffix("에"), let day = weekday(String(next.dropLast())) {
            return (.repeating(.weekly, day), 2)
        }
        if word.hasSuffix("마다"), let day = weekday(String(word.dropLast(2))) {
            return (.repeating(.weekly, day), 1)
        }
        if let rule = Self.koreanIntervals[word] { return (.repeating(rule, nil), 1) }
        if word.hasPrefix("repeat:"), let rule = Repetition(rawValue: String(word.dropFirst(7))), rule != .never {
            return (.repeating(rule, nil), 1)
        }
        return nil
    }

    private func calendarDay(_ name: String, week: Int?) -> Date? {
        if let date = weekday(name, week: week) { return date }
        guard week == nil else { return nil }
        switch name {
        case "today", "오늘": return today
        case "tomorrow", "내일": return offset(1)
        case "모레": return offset(2)
        default: return name.utf8.count == 10 ? TaskCapture.date(name, calendar: calendar) : nil
        }
    }

    func date(at index: Int) -> (Value, Int)? {
        var position = index
        var isDue = false
        let initial = key(index)
        if initial == "on" || ["by", "due", "due:", "마감", "마감:"].contains(initial) {
            position += 1
            isDue = initial != "on"
            if initial == "due", ["by", "on"].contains(key(position)) { position += 1 }
        }
        var name = key(position)
        if name.hasPrefix("due:") || name.hasPrefix("마감:") {
            name = String(name.dropFirst(name.hasPrefix("due:") ? 4 : 3))
            isDue = true
        }

        let next = key(position + 1)
        let article = name == "the" ? 1 : 0
        if key(position + article) == "day", key(position + article + 1) == "after",
           key(position + article + 2) == "tomorrow", let day = offset(2) {
            return (isDue ? .deadline(day) : .plan(day), position + article + 3 - index)
        }
        if name == "in", let days = Self.number(next, lengths: 1...3), days > 0,
           ["day", "days"].contains(key(position + 2)), let day = offset(days) {
            return (isDue ? .deadline(day) : .plan(day), position + 3 - index)
        }
        if name.hasSuffix("일후") || (name.hasSuffix("일") && next == "후") {
            let count = name.hasSuffix("일후") ? 2 : 1
            if let days = Self.number(name.dropLast(count), lengths: 1...3), days > 0, let day = offset(days) {
                return (isDue ? .deadline(day) : .plan(day), position + 3 - count - index)
            }
        }

        var week: Int?
        if ["next", "this", "다음주", "이번주"].contains(name) {
            week = name == "next" || name == "다음주" ? 1 : 0
            position += 1
            name = key(position)
        } else if ["다음", "이번"].contains(name), next == "주" {
            week = name == "다음" ? 1 : 0
            position += 2
            name = key(position)
        }

        let suffix = key(position + 1)
        if name.hasSuffix("까지") { name.removeLast(2); isDue = true }
        else if name.hasSuffix("에") { name.removeLast() }
        if position == index, ["after", "before"].contains(key(index - 1)) { return nil }
        guard let day = calendarDay(name, week: week) else { return nil }
        // In “내일 마감 금요일” the marker introduces the following
        // deadline. In “금요일 마감” it belongs to the preceding date.
        let following = key(position + 2)
        if !isDue, suffix == "까지" || (suffix == "마감" && calendarDay(following, week: nil) == nil
            && !["이번", "다음", "이번주", "다음주", "next", "this"].contains(following)) {
            position += 1
            isDue = true
        }

        // Keep proper names and unsupported patterns like “Friday Night
        // Lights” or “every other Monday” in the title. English weekdays
        // inside prose need a date word, time or adjacent metadata.
        if position == index, !isDue, Self.weekdays[initial] != nil, initial.first?.isASCII == true {
            if key(index - 1) == "other" || key(index - 1) == "last" { return nil }
            if index + 1 < tokens.count, !["at", "for", "due", "by", "every"].contains(suffix),
               !["#", "+", "!", "due:", "repeat:"].contains(where: { suffix.hasPrefix($0) }),
               clock(at: index + 1) == nil, estimate(at: index + 1) == nil { return nil }
        }
        return (isDue ? .deadline(day) : .plan(day), position + 1 - index)
    }
}
