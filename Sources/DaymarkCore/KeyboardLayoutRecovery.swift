/// Offline conversion between US QWERTY and the Korean two-set layout.
/// This is a physical key mapping, not translation. It cannot recover the
/// original case of keys for which Shift produces the same Korean letter.
public enum KeyboardLayoutRecovery {
    public enum Direction: Equatable, Sendable { case korean, english }

    public struct Suggestion: Identifiable, Equatable, Sendable {
        public let id: Int
        public let direction: Direction
        public let source: String
        public let replacement: String
        public let original: String
        public let result: String

        /// Canonical equivalence is insufficient for restoring an editor's
        /// exact input. Refuse stale choices even on a normalization change.
        public func applying(to current: String) -> String? {
            current.utf8.elementsEqual(original.utf8) ? result : nil
        }

        public func restoring(_ current: String) -> String? {
            current.utf8.elementsEqual(result.utf8) ? original : nil
        }
    }

    /// For text deliberately selected by a person. Letters in the other
    /// script and any punctuation or spacing pass through unchanged.
    public static func convert(_ text: String, to direction: Direction) -> String {
        var output = ""
        switch direction {
        case .english:
            for character in text {
                if let keys = englishKeys(character) { output += keys }
                else { output.append(character) }
            }
        case .korean:
            var keys: [String] = []
            for character in text {
                if character.isASCII && character.isLetter {
                    keys.append(shifted.contains(character) ? String(character) : character.lowercased())
                } else {
                    compose(keys, into: &output)
                    keys.removeAll(keepingCapacity: true)
                    output.append(character)
                }
            }
            compose(keys, into: &output)
        }
        return output
    }

    /// Produce a bounded list of explicit, single-word alternatives. Avoid
    /// guessing inside addresses, file paths, code, Daymark tags and project
    /// shortcuts. No input observation, dictionary lookup or saved history.
    public static func suggestions(for text: String, limit: Int = 6) -> [Suggestion] {
        guard limit > 0, !text.isEmpty, text.utf8.count <= 32_768 else { return [] }
        var results: [Suggestion] = []
        var inCode = false
        var inProject: Character?
        for token in text.split(whereSeparator: \.isWhitespace) {
            if token.contains("\u{60}") {
                for character in token where character == "\u{60}" { inCode.toggle() }
                continue
            }
            if inCode { continue }
            let openedHere = inProject == nil
            if openedHere {
                if token.hasPrefix("+\"") { inProject = "\"" }
                if token.hasPrefix("+“") { inProject = "”" }
            }
            if let quote = inProject {
                if token.last == quote && (!openedHere || token.count > 2) { inProject = nil }
                continue
            }
            if protected(token) { continue }

            var cursor = token.startIndex
            while cursor < token.endIndex {
                let start = cursor
                let direction = target(for: token[cursor])
                token.formIndex(after: &cursor)
                guard let direction else { continue }
                while cursor < token.endIndex && target(for: token[cursor]) == direction {
                    token.formIndex(after: &cursor)
                }
                let source = String(text[start..<cursor])
                guard source.utf8.count <= 192 else { continue }
                if direction == .korean {
                    // Do not offer conversions of ordinary abbreviations and
                    // product names that would discard case information.
                    guard source.count > 1, !source.allSatisfy(\.isUppercase),
                          source.allSatisfy({ $0.isLowercase || shifted.contains($0) }) else { continue }
                }
                let replacement = convert(source, to: direction)
                if direction == .korean && !replacement.unicodeScalars.allSatisfy({ syllables.contains($0.value) }) {
                    continue
                }
                var result = text
                result.replaceSubrange(start..<cursor, with: replacement)
                let offset = text.utf8.distance(from: text.startIndex, to: start)
                results.append(.init(id: offset, direction: direction, source: source,
                                     replacement: replacement, original: text, result: result))
                if results.count == min(limit, 24) { return results }
            }
        }
        return results
    }

    private static func protected(_ token: Substring) -> Bool {
        if token.contains(where: { "@:/\\_#+=$%{}[]<>|&".contains($0) || $0.isNumber }) { return true }
        // Keep terminal periods as punctuation. Internal dots and call
        // syntax are common in host names, filenames and identifiers.
        if token.dropLast().contains(".") { return true }
        if let open = token.firstIndex(of: "("), open != token.startIndex {
            return token[token.index(before: open)].isLetter
        }
        return false
    }

    private static func target(for character: Character) -> Direction? {
        if character.isASCII { return character.isLetter ? .korean : nil }
        return englishKeys(character) == nil ? nil : .english
    }

    // Unicode modern Hangul L, V and T order. Compound vowels and finals
    // take two keys. Index 0 in T means no final consonant.
    private static let leads = ["r","R","s","e","E","f","a","q","Q","t","T","d","w","W","c","z","x","v","g"]
    private static let vowels = ["k","o","i","O","j","p","u","P","h","hk","ho","hl","y","n","nj","np","nl","b","m","ml","l"]
    private static let tails = ["","r","R","rt","s","sw","sg","e","f","fr","fa","fq","ft","fx","fv","fg",
                                "a","q","qt","t","T","d","w","c","z","x","v","g"]
    private static let shifted = Set("QWERTOP")
    private static let syllables: ClosedRange<UInt32> = 0xAC00...0xD7A3
    private static let consonants = ["r","R","rt","s","sw","sg","e","E","f","fr","fa","fq","ft","fx","fv","fg",
                                    "a","q","Q","qt","t","T","d","w","W","c","z","x","v","g"]

    private static func englishKeys(_ character: Character) -> String? {
        var result = ""
        for scalar in character.unicodeScalars {
            let code = Int(scalar.value)
            switch code {
            case 0xAC00...0xD7A3:
                let n = code - 0xAC00
                result += leads[n / 588] + vowels[n / 28 % 21] + tails[n % 28]
            case 0x3131...0x314E: result += consonants[code - 0x3131]
            case 0x314F...0x3163: result += vowels[code - 0x314F]
            case 0x1100...0x1112: result += leads[code - 0x1100]
            case 0x1161...0x1175: result += vowels[code - 0x1161]
            case 0x11A8...0x11C2: result += tails[code - 0x11A7]
            default: return nil
            }
        }
        return result
    }

    /// Look ahead before assigning a final. When a vowel follows the last
    /// consonant in a cluster, that consonant starts the next syllable.
    private static func compose(_ keys: [String], into output: inout String) {
        func isVowel(_ i: Int) -> Bool { i < keys.count && vowels.contains(keys[i]) }
        func final(_ i: Int) -> Int {
            guard i < keys.count, !isVowel(i + 1), let first = tails.firstIndex(of: keys[i]) else { return 0 }
            if i + 1 < keys.count, !isVowel(i + 2),
               let pair = tails.firstIndex(of: keys[i] + keys[i + 1]) { return pair }
            return first
        }
        var cursor = 0
        while cursor < keys.count {
            let lead = leads.firstIndex(of: keys[cursor])
            if lead != nil && !isVowel(cursor + 1) {
                let tail = final(cursor)
                let cluster = tail == 0 ? keys[cursor] : tails[tail]
                if let index = consonants.firstIndex(of: cluster) {
                    output.unicodeScalars.append(Unicode.Scalar(0x3131 + index)!)
                }
                cursor += cluster.count
                continue
            }
            if lead != nil { cursor += 1 }
            var vowel = vowels.firstIndex(of: keys[cursor])!
            if cursor + 1 < keys.count, let pair = vowels.firstIndex(of: keys[cursor] + keys[cursor + 1]) {
                vowel = pair
            }
            cursor += vowels[vowel].count
            if let lead {
                let tail = final(cursor)
                let code = 0xAC00 + (lead * 21 + vowel) * 28 + tail
                output.unicodeScalars.append(Unicode.Scalar(code)!)
                cursor += tails[tail].count
            } else {
                output.unicodeScalars.append(Unicode.Scalar(0x314F + vowel)!)
            }
        }
    }
}
