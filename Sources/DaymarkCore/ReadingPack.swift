import CryptoKit
import Foundation

/// The entire exchange format. A pack reader receives no author-side type,
/// workspace handle, source labels, paths, UUIDs or backlink resolver.
public struct ReadingPack: Codable, Sendable, Equatable {
    public static let maxEntries = 48
    public static let maxPassageBytes = 12_000
    public static let maxTextBytes = 120_000
    public static let maxFileBytes = 800_000
    public let format: String
    public let entries: [Entry]

    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        public let text: String
    }

    public init(_ excerpts: [String]) throws {
        guard (1...Self.maxEntries).contains(excerpts.count) else {
            throw DaymarkError("Choose between 1 and 48 excerpts.")
        }
        var bytes = 0
        for text in excerpts {
            guard text.utf8.count <= Self.maxPassageBytes, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw DaymarkError("Each excerpt needs text and must fit in 12,000 UTF-8 bytes.")
            }
            bytes += text.utf8.count
        }
        guard bytes <= Self.maxTextBytes else {
            throw DaymarkError("This pack exceeds 120,000 UTF-8 bytes. Shorten the selection or split it into two packs.")
        }
        format = "daymark-reading-pack-1"
        entries = excerpts.enumerated().map { Entry(id: "E\($0.offset + 1)", text: $0.element) }
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted]
        return try encoder.encode(self)
    }

    public static func fingerprint(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func open(_ data: Data, expected: String) throws -> ReadingPack {
        guard data.count <= maxFileBytes, fingerprint(data) == expected else {
            throw DaymarkError("The file does not match the reviewed pack. Check the file and its SHA-256 value.")
        }
        guard let raw = try? JSONDecoder().decode(Self.self, from: data),
              let value = try? Self(raw.entries.map(\.text)), try value.encoded() == data else {
            throw DaymarkError("Choose the original JSON saved from Reading packs.")
        }
        return value
    }

    public func find(_ query: String) -> [Entry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if term.isEmpty { return entries }
        return entries.filter { $0.text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}
