import Foundation

/// Scheduled days and deadlines are floating dates. Preserve the user's
/// day and wall-clock time across travel. Actual completions remain instants.
@propertyWrapper
public struct CivilDay: Codable, Equatable, Sendable {
    public var wrappedValue: Date?
    public init(wrappedValue: Date? = nil) { self.wrappedValue = wrappedValue }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { wrappedValue = nil; return }
        let calendar = Calendar(identifier: .gregorian)
        if let raw = try? container.decode(String.self), raw.count == 10,
           let day = TaskCapture.date(raw, calendar: calendar) {
            wrappedValue = day
        } else {
            // The first development builds used an ISO instant for local midnight.
            let instant = try container.decode(Date.self)
            wrappedValue = calendar.startOfDay(for: instant)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        if let wrappedValue {
            try value.encode(CivilDay.key(wrappedValue, calendar: Calendar(identifier: .gregorian)))
        } else {
            try value.encodeNil()
        }
    }
}

extension KeyedDecodingContainer {
    public func decode(_ type: CivilDay.Type, forKey key: Key) throws -> CivilDay {
        try decodeIfPresent(type, forKey: key) ?? CivilDay()
    }
}

extension KeyedEncodingContainer {
    public mutating func encode(_ value: CivilDay, forKey key: Key) throws {
        if value.wrappedValue != nil { try encodeIfPresent(Optional(value), forKey: key) }
    }
}

@propertyWrapper
public struct RequiredCivilDay: Codable, Equatable, Sendable {
    public var wrappedValue: Date
    public init(wrappedValue: Date) { self.wrappedValue = wrappedValue }
    public init(from decoder: Decoder) throws {
        guard let date = try CivilDay(from: decoder).wrappedValue else {
            throw DaymarkError("Missing calendar day.")
        }
        wrappedValue = date
    }
    public func encode(to encoder: Encoder) throws {
        try CivilDay(wrappedValue: wrappedValue).encode(to: encoder)
    }
}

extension CivilDay {
    public static func key(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
