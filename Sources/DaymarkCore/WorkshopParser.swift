import CryptoKit
import Foundation

struct WorkshopParser {
    let recipe: WorkshopRecipe

    struct Action {
        let title: String
        let number: Int
        var meetingID: UUID?
        var fullLine: String?
        var owner = ""
        var deadline: Date?

        /// A recipe can change, a line can move, and an approved task can be renamed.
        /// The key follows the source action across all three changes.
        func fingerprint(noteID: UUID, text: String? = nil) -> String {
            let value = meetingID.map { "meeting:" + $0.uuidString } ?? "line:" + WorkshopText.key(text ?? title)
            let bytes = SHA256.hash(data: Data((noteID.uuidString + "/" + value).utf8))
            return Data(bytes).base64EncodedString()
        }
    }

    func actions(in note: Note, limit: Int) -> [Action] {
        let mode = recipe.extraction
        if let meeting = note.displayMeeting {
            guard mode == .meeting || mode == .actions else { return [] }
            return Array(meeting.actions.enumerated().lazy.compactMap { offset, action -> Action? in
                guard action.taskID == nil else { return nil }
                return Action(title: action.title.trimmingCharacters(in: .whitespaces), number: offset + 1,
                              meetingID: action.id, owner: action.owner, deadline: action.deadline)
            }.prefix(limit))
        }
        guard mode != .meeting else { return [] }
        var result = [Action]()
        var fence: (mark: Character, width: Int)?
        var comment = false
        let marker = recipe.marker.trimmingCharacters(in: .whitespaces)
        for (offset, raw) in note.body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            var text = raw.trimmingCharacters(in: .whitespaces)
            guard let first = text.first else { continue }
            if let active = fence {
                let count = text.prefix { $0 == active.mark }.count
                if count >= active.width, count == text.count { fence = nil }
                continue
            }
            if comment || text.contains("<!--") {
                comment = text.range(of: "-->", options: .backwards) == nil
                continue
            }
            if first == "\u{60}" || first == "~" {
                let width = text.prefix { $0 == first }.count
                if width >= 3 { fence = (first, width); continue }
            }
            guard first != ">" else { continue }
            let item = Self.stripBullet(&text)
            guard !text.isEmpty else { continue }
            let fullLine = text
            let checkbox = text.hasPrefix("[ ]") || text.hasPrefix("☐")
            if checkbox {
                guard mode != .marked else { continue }
                text = text.dropFirst(text.hasPrefix("☐") ? 1 : 3).trimmingCharacters(in: .whitespaces)
            } else {
                guard mode != .checkboxes,
                      !["[x]", "[X]", "[-]", "☑", "☒", "✅"].contains(where: text.hasPrefix) else { continue }
                if mode == .list {
                    guard item else { continue }
                } else {
                    guard let match = text.range(of: marker, options: [.anchored, .caseInsensitive, .widthInsensitive],
                                                 locale: Locale(identifier: "en_US_POSIX")) else { continue }
                    text = text[match.upperBound...].trimmingCharacters(in: .whitespaces)
                }
            }
            guard !text.isEmpty else { continue }
            result.append(Action(title: text, number: offset + 1, fullLine: fullLine == text ? nil : fullLine))
            if result.count == limit { break }
        }
        return result
    }

    private static func stripBullet(_ text: inout String) -> Bool {
        guard let first = text.first else { return false }
        let marker: Int
        if "-*+•".contains(first) { marker = 1 }
        else {
            let number = text.prefix(10).prefix { $0.isASCII && $0.isNumber }.count
            guard (1...9).contains(number), let next = text.dropFirst(number).first, ".)".contains(next) else { return false }
            marker = number + 1
        }
        guard text.dropFirst(marker).first?.isWhitespace == true else { return false }
        text = text.dropFirst(marker).trimmingCharacters(in: .whitespaces)
        return true
    }
}
