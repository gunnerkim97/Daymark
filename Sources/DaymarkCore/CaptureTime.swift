import Foundation

extension CaptureSyntax {
    /// Return a civil minute together with the number of consumed words.
    /// A number alone is never a time. A meridiem makes 12 the zero hour.
    func clock(at index: Int) -> (Int, Int)? {
        let prefix = key(index) == "at"
        var position = prefix ? index + 1 : index
        var word = key(position)
        guard !word.isEmpty else { return nil }
        var afternoon: Bool?
        if word.hasPrefix("오전") || word.hasPrefix("오후") {
            afternoon = word.hasPrefix("오후")
            word.removeFirst(2)
            if word.isEmpty {
                position += 1
                word = key(position)
            }
        } else if ["오전", "오후"].contains(key(position - 1)) {
            return nil
        }
        if prefix, word == "noon" || word == "midnight" {
            return (word == "noon" ? 720 : 0, position + 1 - index)
        }
        guard let first = word.utf8.first, (48...57).contains(first) else { return nil }
        if word.hasSuffix("에") { word.removeLast() }
        if word.hasSuffix("am") || word.hasSuffix("pm") {
            guard afternoon == nil else { return nil }
            afternoon = word.hasSuffix("pm")
            word.removeLast(2)
        } else if ["am", "pm"].contains(key(position + 1)) {
            guard afternoon == nil else { return nil }
            position += 1
            afternoon = key(position) == "pm"
        }

        var hour: Int
        var minute = 0
        if let colon = word.firstIndex(of: ":") {
            guard let value = Self.number(word[..<colon]),
                  let mins = Self.number(word[word.index(after: colon)...], lengths: 2...2), mins < 60 else { return nil }
            hour = value
            minute = mins
        } else if let marker = word.firstIndex(of: "시") {
            guard let value = Self.number(word[..<marker]) else { return nil }
            hour = value
            var minutes = String(word[word.index(after: marker)...])
            if minutes.isEmpty {
                let next = key(position + 1)
                if next == "반" || next == "반에" ||
                   (next.first?.isNumber == true && (next.hasSuffix("분") || next.hasSuffix("분에"))) {
                    position += 1
                    minutes = next
                    if minutes.hasSuffix("에") { minutes.removeLast() }
                }
            }
            if minutes == "반" {
                minute = 30
            } else if !minutes.isEmpty {
                guard minutes.last == "분", let value = Self.number(minutes.dropLast()), value < 60 else { return nil }
                minute = value
            }
        } else {
            guard afternoon != nil || prefix, let value = Self.number(word) else { return nil }
            hour = value
        }
        if let afternoon {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (afternoon ? 12 : 0)
        }
        guard hour < 24 else { return nil }
        return (hour * 60 + minute, position + 1 - index)
    }

    func estimate(at index: Int) -> (Int, Int)? {
        let prefix = key(index) == "for"
        let position = prefix ? index + 1 : index
        let word = key(position), next = key(position + 1)
        guard let first = word.utf8.first, (48...57).contains(first) else { return nil }
        var count = position + 1 - index
        let digits = word.prefix { $0.isNumber }
        guard let value = Self.number(digits, lengths: 1...4), value > 0 else { return nil }
        var unit = String(word.dropFirst(digits.count))
        if unit.isEmpty, prefix {
            unit = next
            count += 1
        }
        let duration: Int
        if ["m", "분", "min", "mins"].contains(unit) || (prefix && ["minute", "minutes"].contains(unit)) {
            // A preceding malformed clock such as 25시 must not turn its
            // minutes into a duration. Normal words like 표시 are fine.
            let previous = key(position - 1)
            if unit == "분", previous.hasSuffix("시"), previous.contains(where: \.isNumber) { return nil }
            duration = value
        } else if ["h", "시간", "hr", "hrs"].contains(unit) || (prefix && ["hour", "hours"].contains(unit)) {
            let tail = key(index + count)
            if let extra = extraMinutes(tail, korean: unit == "시간") {
                duration = value * 60 + extra
                count += 1
            } else if unit == "시간", tail == "반" {
                duration = value * 60 + 30
                count += 1
            } else if prefix, let minutes = Self.number(tail), minutes < 60,
                      ["minutes", "minute", "mins", "min"].contains(key(index + count + 1)) {
                duration = value * 60 + minutes
                count += 2
            } else { duration = value * 60 }
        } else if unit.hasPrefix("h"), let mins = extraMinutes(String(unit.dropFirst()), korean: false) {
            duration = value * 60 + mins
        } else if unit.hasPrefix("시간"), let mins = extraMinutes(String(unit.dropFirst(2)), korean: true) {
            duration = value * 60 + mins
        } else { return nil }
        guard duration <= 1440 else { return nil }
        return (duration, count)
    }

    private func extraMinutes(_ word: String, korean: Bool) -> Int? {
        guard word.last == (korean ? "분" : "m"),
              let minutes = Self.number(word.dropLast()), (1...59).contains(minutes) else { return nil }
        return minutes
    }
}
