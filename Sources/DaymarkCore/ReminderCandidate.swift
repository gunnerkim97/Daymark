import Foundation
import CryptoKit

/// A single value projection from the selected list. No EventKit objects,
/// source identifiers, reminder notes or account names enter Daymark storage.
public struct ReminderCandidate: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let day: Date?
    public let minute: Int?
    public let dateIssue: Bool
    public let priority: Int
    public let repeats: Bool
    public let titleIssue: Bool

    public init(identifier: String, title: String?, due: DateComponents? = nil, priority: Int = 0,
                repeats: Bool = false, timeZone: TimeZone = .current) throws {
        guard !identifier.isEmpty else {
            throw DaymarkError("A reminder is missing its identifier. Refresh the list in Reminders and try again.")
        }
        // One task identity per local reminder, even after a rename or a
        // change of project. This namespace is distinct from Calendar blocks.
        let bytes = Array(SHA256.hash(data: Data(("app.daymark.reminder.v1:" + identifier).utf8)))
        id = UUID(uuid: (0x44, 0x4d, 0x52, bytes[3], bytes[4], bytes[5], (bytes[6] & 15) | 128, bytes[7],
                         (bytes[8] & 63) | 128, bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
        let value = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        titleIssue = value.isEmpty || value.utf8.count > 32_768 || value.count > 8_192
        self.title = titleIssue ? String(decoding: value.utf8.prefix(360), as: UTF8.self) : value
        self.repeats = repeats
        switch priority {
        case 1...4: self.priority = 3
        case 5: self.priority = 2
        case 6...9: self.priority = 1
        default: self.priority = 0
        }
        let date = due.flatMap { Self.project($0, to: timeZone) }
        day = date?.day
        minute = date?.minute
        dateIssue = due != nil && date == nil
    }

    /// Date-only and floating reminders keep their written day. A reminder with
    /// a time zone and clock time first resolves to an instant in that zone.
    /// Never roll an invalid date or a missing spring hour into another date.
    private static func project(_ due: DateComponents, to zone: TimeZone) -> (day: Date, minute: Int?)? {
        guard let year = due.year, let month = due.month, let day = due.day,
              (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        let timed = due.hour != nil || due.minute != nil || due.second != nil
        let hour = due.hour ?? (timed ? 0 : 12)
        let minute = due.minute ?? 0
        let second = due.second ?? 0
        guard (0...23).contains(hour), (0...59).contains(minute), (0...59).contains(second) else { return nil }
        var source = Calendar(identifier: .gregorian)
        source.timeZone = timed ? due.timeZone ?? zone : zone
        let parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        guard let instant = source.date(from: parts), source.date(instant, matchesComponents: parts) else { return nil }
        var local = Calendar(identifier: .gregorian)
        local.timeZone = zone
        let clock = local.component(.hour, from: instant) * 60 + local.component(.minute, from: instant)
        return (local.startOfDay(for: instant), timed ? clock : nil)
    }
}
