import Foundation
import CryptoKit

/// A transient availability interval. Keep this type out of the record store.
/// Only the desktop app obtains these values from EventKit.
public struct CalendarBusySpan: Equatable, Sendable {
    public let key: String
    public let title: String?
    public let start: Date
    public let end: Date
    public let allDay: Bool

    public init(key: String, title: String? = nil, start: Date, end: Date, allDay: Bool = false) {
        self.key = key
        self.title = title
        self.start = start
        self.end = end
        self.allDay = allDay
    }

    /// The planner works in civil minutes. Split at each local midnight, round
    /// partial minutes outwards and never expose the raw event identifier.
    public func blocks(in window: DateInterval, calendar: Calendar = .current,
                       includeAllDay: Bool = false, showTitles: Bool = false) -> [WorkItem] {
        guard end > start, !allDay || includeAllDay else { return [] }
        var here = max(start, window.start)
        let stop = min(end, window.end)
        let planner = Planner(calendar: calendar)
        var result: [WorkItem] = []
        while here < stop {
            let day = calendar.startOfDay(for: here)
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: day), tomorrow > here else { break }
            let until = min(stop, tomorrow)
            var first = planner.minute(of: here)
            var last = until == tomorrow ? 1440 : planner.minute(of: until)
            if until != tomorrow, let origin = calendar.dateInterval(of: .minute, for: until)?.start, origin < until {
                last += 1
            }
            // In autumn, the timeline only has one lane for a repeated hour.
            // Reserve the full civil span touched on either side of the fold.
            let zone = calendar.timeZone
            if let fold = zone.nextDaylightSavingTimeTransition(after: here), fold <= until,
               zone.secondsFromGMT(for: fold) < zone.secondsFromGMT(for: fold.addingTimeInterval(-1)) {
                let before = planner.minute(of: fold.addingTimeInterval(-1)) + 1
                if fold < until { first = min(first, planner.minute(of: fold)) }
                last = max(last, before)
            }
            let name = showTitles ? title?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            var item = WorkItem(title: name.flatMap { $0.isEmpty ? nil : String($0.prefix(180)) } ?? "Busy")
            item.id = blockID(day: day)
            item.createdAt = start
            item.day = day
            item.minute = first
            item.duration = max(1, min(1440,last) - first)
            result.append(item)
            here = until
        }
        return result
    }

    /// Distinguish read-only overlays even in an already-open menu after a
    /// refresh. The namespace has a custom UUID version distinct from task IDs.
    public static func isBlock(_ id: UUID) -> Bool {
        let b = id.uuid
        return b.0 == 0x44 && b.1 == 0x4d && b.2 == 0x43 && b.6 >> 4 == 8
    }

    private func blockID(day: Date) -> UUID {
        let value = "\(key)|\(start.timeIntervalSince1970.bitPattern)|\(day.timeIntervalSince1970.bitPattern)"
        let bytes = Array(SHA256.hash(data: Data(value.utf8)))
        return UUID(uuid: (0x44, 0x4d, 0x43, bytes[3], bytes[4], bytes[5], (bytes[6] & 15) | 128, bytes[7],
                           (bytes[8] & 63) | 128, bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

/// Portable snapshot of actual Daymark tasks, independent of system permissions.
public enum CalendarTaskExport {
    public static func document(tasks: [WorkItem], includeNotes: Bool = false,
                                now: Date = Date(), calendar: Calendar = .current) throws -> Data {
        let planner = Planner(calendar: calendar)
        let utc = formatter(zone: TimeZone(secondsFromGMT: 0)!, dateTime: true)
        let local = formatter(zone: calendar.timeZone, dateTime: false)
        let stamp = utc.string(from: now)
        var seen: Set<UUID> = []
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Daymark//Planner//EN", "CALSCALE:GREGORIAN"]
        for item in tasks.sorted(by: WorkItem.plannedOrder) {
            guard let day = item.day, !CalendarBusySpan.isBlock(item.id), seen.insert(item.id).inserted else { continue }
            lines.append("BEGIN:VEVENT")
            lines.append("UID:\(item.id.uuidString.lowercased())@app.daymark.workspace")
            lines.append("DTSTAMP:" + stamp)
            if let minute = item.minute {
                guard let start = planner.date(on: day, minute: minute), (1...1440).contains(item.duration) else {
                    throw DaymarkError("Check the time and duration of “\(item.title)” before exporting.")
                }
                let last = minute + item.duration
                let civilEnd = planner.date(on: planner.addingDays(last / 1440, to: day), minute: last % 1440)
                let fallback = start.addingTimeInterval(TimeInterval(item.duration * 60))
                let end = civilEnd.flatMap { $0 > start ? $0 : nil } ?? fallback
                lines.append("DTSTART:" + utc.string(from: start))
                lines.append("DTEND:" + utc.string(from: end))
                lines.append("TRANSP:OPAQUE")
            } else {
                lines.append("DTSTART;VALUE=DATE:" + local.string(from: day))
                lines.append("DTEND;VALUE=DATE:" + local.string(from: planner.addingDays(1, to: day)))
                lines.append("TRANSP:TRANSPARENT")
            }
            lines.append("SUMMARY:" + escaped(item.title))
            if includeNotes && !item.notes.isEmpty { lines.append("DESCRIPTION:" + escaped(item.notes)) }
            lines.append("END:VEVENT")
        }
        guard !seen.isEmpty else { throw DaymarkError("Choose at least one task with a planned date.") }
        lines.append("END:VCALENDAR")
        return Data((lines.map(folded).joined(separator: "\r\n") + "\r\n").utf8)
    }

    private static func formatter(zone: TimeZone, dateTime: Bool) -> DateFormatter {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.timeZone = zone
        format.dateFormat = dateTime ? "yyyyMMdd'T'HHmmss'Z'" : "yyyyMMdd"
        return format
    }

    private static func escaped(_ text: String) -> String {
        var output = ""
        for scalar in text.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars {
            switch scalar.value {
            case 10, 13, 0x2028, 0x2029: output += "\\n"
            case 44, 59, 92: output += "\\"; output.unicodeScalars.append(scalar)
            case 9, 32...126, 160...: output.unicodeScalars.append(scalar)
            default: break
            }
        }
        return output
    }

    /// Count bytes, including continuation whitespace. Keep emoji and other
    /// graphemes together unless a single cluster exceeds a whole line.
    private static func folded(_ line: String) -> String {
        var count = 0
        var output = ""
        for character in line {
            let length = character.utf8.count
            if length <= 74 {
                if count + length > 75 { output += "\r\n "; count = 1 }
                output.append(character)
                count += length
            } else {
                for scalar in character.unicodeScalars {
                    let bytes = scalar.utf8.count
                    if count + bytes > 75 { output += "\r\n "; count = 1 }
                    output.unicodeScalars.append(scalar)
                    count += bytes
                }
            }
        }
        return output
    }
}
