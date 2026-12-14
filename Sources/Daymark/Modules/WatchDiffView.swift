import DaymarkCore
import SwiftUI

struct WatchDiffView: View {
    @Environment(\.narrowPage) private var narrow
    let session: WatchSession
    let change: WatchChange
    let context: Bool
    let whitespace: Bool
    let show: (WatchForm) -> Void

    var body: some View {
        let layout = narrow ? AnyLayout(VStackLayout(spacing: 9)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            pane(earlier: true)
            pane(earlier: false)
        }.fixedSize(horizontal: false, vertical: true)
        if let endings = change.endings, endings.count > 1 {
            DisclosureGroup("All \(endings.count) line ending changes") {
                LazyVStack(spacing: 8) {
                    ForEach(endings, id: \.left) { pair in
                        let left = session.oldLines[pair.left]
                        let right = session.newLines[pair.right]
                        HStack(spacing: 8) {
                            Text("Line \(left.number)").frame(width: 90, alignment: .trailing)
                            Text(left.endingLabel).frame(width: 72, alignment: .trailing)
                            Image(systemName: "arrow.right").foregroundStyle(.mutedInk)
                            Text("Line \(right.number)").frame(width: 90, alignment: .trailing)
                            Text(right.endingLabel).frame(width: 72, alignment: .trailing)
                        }.monospacedDigit()
                    }
                }.padding(.top, 9)
            }.font(.callout)
        }
        if change.kind == .address {
            Text("Only the URL fingerprints were saved. Open the Library note to see its current address.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
        if !whitespace && hiddenDifference {
            Label("Only spaces or hidden characters changed. Use ¶ to show them.", systemImage: "textformat")
                .font(.callout).foregroundStyle(.amber)
        }
        if change.kind == .edited, let left = change.left, let right = change.right,
           session.oldLines[left].text == session.newLines[right].text {
            Label("These lines look alike but use different Unicode bytes.", systemImage: "character.cursor.ibeam")
                .font(.callout).foregroundStyle(.amber)
        }
    }

    private func pane(earlier: Bool) -> some View {
        let lines = earlier ? session.oldLines : session.newLines
        let index = earlier ? change.left : change.right
        let line = index.map { lines[$0] }
        let version = earlier ? session.position : session.position + 1
        let revision = session.entry.versions[version - 1]
        let tint = earlier ? Color.coral : .watchInk
        let title = earlier ? "Before" : "After"
        let value = session.text(change, earlier: earlier)
        let other = session.text(change, earlier: !earlier)
        return VStack(alignment: .leading, spacing: narrow ? 7 : 11) {
            HStack(spacing: 7) {
                Image(systemName: earlier ? "minus.circle" : "plus.circle").foregroundStyle(tint)
                Text(verbatim: title).fontWeight(.semibold)
                Text("v\(version)").font(.callout).foregroundStyle(.mutedInk)
                Spacer(minLength: 2)
                if let line {
                    Text("Line \(line.number)").foregroundStyle(.mutedInk).font(.callout)
                }
                IconButton("Read version \(version)", "arrow.up.left.and.arrow.down.right") { show(.inspect(session, earlier)) }
            }.monospacedDigit()
            if context, let index, index > 0 { neighbor(lines[index - 1]) }
            if change.kind == .address {
                Text(earlier ? "Earlier address" : "Different address").font(.body.weight(.medium))
            } else if let value {
                if value.isEmpty {
                    Text(change.kind == .title ? "Empty title" : "Blank line").italic().foregroundStyle(.mutedInk)
                } else {
                    Text(emphasis(value, beside: other, tint: tint))
                        .font(.system(size: 15)).lineSpacing(4).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(earlier ? "No earlier line" : "No replacement line").italic().foregroundStyle(.mutedInk)
            }
            if let line, whitespace || change.kind == .endings || differentEnding {
                InfoTag(line.endingLabel, symbol: "return", color: .mutedInk, dense: true)
            }
            if context, let index, index + 1 < lines.count { neighbor(lines[index + 1]) }
            Spacer(minLength: 1)
            Text(revision.date.formatted(date: .abbreviated, time: .shortened))
                .font(.caption).foregroundStyle(.mutedInk).monospacedDigit()
        }.padding(narrow ? 11 : 14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(tint.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(tint.opacity(0.18)))
    }

    private var hiddenDifference: Bool {
        guard change.kind == .edited, let left = change.left, let right = change.right else { return false }
        let strip = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        let before = session.oldLines[left].text.unicodeScalars.filter { !strip.contains($0) }
        let after = session.newLines[right].text.unicodeScalars.filter { !strip.contains($0) }
        return before.elementsEqual(after)
    }

    private var differentEnding: Bool {
        guard let l = change.left, let r = change.right else { return false }
        return session.oldLines[l].ending != session.newLines[r].ending
    }

    private func neighbor(_ line: WatchLine) -> some View {
        Text(verbatim: line.text.isEmpty ? "Blank line" : line.text)
            .font(.callout).foregroundStyle(.mutedInk).lineLimit(3).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func emphasis(_ text: String, beside other: String?, tint: Color) -> AttributedString {
        func visible(_ text: String) -> String {
            guard whitespace else { return text }
            let special = CharacterSet.whitespaces.union(.controlCharacters)
            var result = ""
            for scalar in text.unicodeScalars {
                switch scalar {
                case " ": result += "·"
                case "\t": result += "⇥"
                case "\u{00a0}": result += "⍽"
                case "\u{feff}": result += "⟨BOM⟩"
                default:
                    if special.contains(scalar) { result += String(format: "⟨U+%04X⟩", scalar.value) }
                    else { result.unicodeScalars.append(scalar) }
                }
            }
            return result
        }
        let parts = WatchEmphasis(text, beside: other ?? "")
        var mark = AttributedString(visible(parts.changed))
        mark.backgroundColor = tint.opacity(0.18)
        mark.inlinePresentationIntent = .stronglyEmphasized
        return AttributedString(visible(parts.prefix)) + mark + AttributedString(visible(parts.suffix))
    }
}

extension WatchSession {
    func text(_ change: WatchChange, earlier: Bool) -> String? {
        switch change.kind {
        case .title: return earlier ? before?.title : after.title
        case .address: return nil
        default:
            if earlier { return change.left.map { oldLines[$0].text } }
            return change.right.map { newLines[$0].text }
        }
    }
}
