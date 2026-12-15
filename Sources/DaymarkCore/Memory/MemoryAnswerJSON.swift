import Foundation

extension MemoryAnswer {
    /// Small models sometimes double one closing brace after a citation.
    /// Permit exactly that redundant token, never complete a truncated answer,
    /// extract a JSON substring from prose or edit quoted content. The same
    /// strict schema, citation binding and evidence checks still apply.
    static func draftJSON(_ raw: String) -> String {
        guard raw.utf8.count <= 65_536, jsonObject(raw) == nil else { return raw }
        let bytes = Array(raw.utf8)
        var stack: [UInt8] = []
        var string = false, escape = false
        var duplicate: Int?
        for (i, byte) in bytes.enumerated() {
            if string {
                if escape { escape = false }
                else if byte == 92 { escape = true }
                else if byte == 34 { string = false }
                continue
            }
            switch byte {
            case 34: string = true
            case 123: stack.append(125)
            case 91: stack.append(93)
            case 125, 93:
                if stack.last == byte { stack.removeLast() }
                else if duplicate == nil, i > 0, bytes[i - 1] == byte, !stack.isEmpty {
                    duplicate = i
                } else { return raw }
            default: break
            }
            if stack.count > 8 { return raw }
        }
        guard let duplicate, !string, stack.isEmpty else { return raw }
        return String(decoding: bytes[..<duplicate] + bytes[(duplicate + 1)...], as: UTF8.self)
    }

    /// Foundation's dictionary decoder collapses duplicate keys. Compare
    /// structural key counts before interpreting an answer or review.
    static func unambiguous(_ raw: String, object: [String: Any]) -> Bool {
        func count(_ item: Any) -> Int {
            if let dict = item as? [String: Any] { return dict.values.reduce(dict.count) { $0 + count($1) } }
            if let rows = item as? [Any] { return rows.reduce(0) { $0 + count($1) } }
            return 0
        }
        var keys = 0, depth = 0
        var string = false, escape = false
        for byte in raw.utf8 {
            if string {
                if escape { escape = false }
                else if byte == 92 { escape = true }
                else if byte == 34 { string = false }
            } else if byte == 34 { string = true }
            else if byte == 58 { keys += 1 }
            else if byte == 123 || byte == 91 {
                depth += 1
                if depth > 8 { return false }
            } else if byte == 125 || byte == 93 { depth -= 1 }
        }
        return keys == count(object)
    }
}
