import Foundation

/// Foundation handles full Unicode comparison. A common subset has neither
/// compatibility forms nor combining marks, and can be scanned without
/// setting up a new collation search for every short title, tag and field.
struct WorkspaceSearchToken: Sendable {
    static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
    let text: String
    let tag: Bool
    private let key: [UInt8]

    init(_ text: String) {
        tag = text.first == "#"
        self.text = tag ? String(text.dropFirst()) : text
        let bytes = self.text.utf8.map(Self.lower)
        // Cap the simple scan's worst-case work on long repeated patterns.
        let bounded = bytes.count <= 64 && !bytes.contains(10) && !bytes.contains(13)
        key = bounded && bytes.withUnsafeBufferPointer(Self.simple) ? bytes : []
    }

    @inline(__always) private static func lower(_ byte: UInt8) -> UInt8 {
        (65...90).contains(byte) ? byte &+ 32 : byte
    }

    /// ASCII, common typographic punctuation, precomposed Hangul syllables
    /// (AC00...D7A3) and CJK Unified Ideographs (4E00...9FFF). Input comes
    /// from a valid Swift String.
    /// Even one character outside those ranges sends the complete field
    /// through Foundation, preserving its first match and snippet bounds.
    private static func simple(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        var i = 0
        while i < bytes.count {
            let lead = bytes[i]
            if lead < 0x80 { i += 1; continue }
            guard i + 2 < bytes.count else { return false }
            let second = bytes[i + 1]
            if lead == 0xe2 && second == 0x80 {
                // Dashes, curved quotes, a bullet and the single ellipsis.
                switch bytes[i + 2] {
                case 0x90...0x95, 0x98...0x9f, 0xa2, 0xa6: i += 3; continue
                default: return false
                }
            }
            guard (0xe4...0xed).contains(lead) else { return false }
            if lead == 0xe4 && second < 0xb8 { return false }
            if lead == 0xea && second < 0xb0 { return false }
            if lead == 0xed && (second > 0x9e || (second == 0x9e && bytes[i + 2] > 0xa3)) { return false }
            i += 3
        }
        return true
    }

    private enum Scan { case unsupported, absent, found(Int) }

    private func locate(_ source: UnsafeBufferPointer<UInt8>) -> Scan {
        guard Self.simple(source) else { return .unsupported }
        guard source.count >= key.count else { return .absent }
        let end = tag ? 0 : source.count - key.count
        let first = key[0]
        var offset = 0
        while offset <= end {
            if Self.lower(source[offset]) == first {
                var index = 1
                while index < key.count && Self.lower(source[offset + index]) == key[index] {
                    index += 1
                }
                if index == key.count { return .found(offset) }
            }
            offset += 1
        }
        return .absent
    }

    func match(_ value: String) -> Range<String.Index>? {
        if !key.isEmpty, let result = value.utf8.withContiguousStorageIfAvailable(locate) {
            switch result {
            case .found(let location):
                let start = value.utf8.index(value.startIndex, offsetBy: location)
                return start..<value.utf8.index(start, offsetBy: key.count)
            case .absent: return nil
            case .unsupported: break
            }
        }
        return value.range(of: text, options: tag ? Self.options.union(.anchored) : Self.options)
    }
}
