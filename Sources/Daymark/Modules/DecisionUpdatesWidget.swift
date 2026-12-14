import DaymarkCore
import SwiftUI

struct DecisionUpdatesWidget: View {
    @EnvironmentObject private var model: Workspace
    var glance = false
    var replies = false
    private var section: PageSection { replies ? .updatesWaiting : .updatesNeeded }
    private var accent: Color { replies ? .tide : .noticeInk }
    private var caption: String { replies ? "Awaiting reply" : "To tell" }
    private var symbol: String { replies ? "bubble.left" : "megaphone" }

    var body: some View {
        if !model.enabled(.library) {
            GlanceRecord("Library is off", detail: "Open Settings", symbol: "books.vertical", color: .mutedInk) {
                model.go(.settings)
            }
        } else {
            UpdateBoards { boards in
                let visible = boards.compactMap { topic($0) }
                let count = visible.reduce(0) { $0 + $1.count }
                if count == 0 {
                    GlanceRecord(boards.isEmpty ? "Record a decision" : replies ? "No replies pending" : "No updates due",
                                 detail: boards.isEmpty ? "Choose who needs to know" : "Review decisions",
                                 symbol: boards.isEmpty ? "plus" : "checkmark.circle", color: accent) {
                        model.go(.updates)
                    }
                } else if glance {
                    GlanceLabel(caption, value: count.formatted(), symbol: symbol, color: accent) {
                        model.go(.updates, section: section)
                    }
                } else {
                    GeometryReader { area in
                        VStack(alignment: .leading, spacing: 8) {
                            Button { model.go(.updates, section: section) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: symbol).foregroundStyle(accent)
                                    Text(caption).font(.headline)
                                    Spacer(minLength: 4)
                                    Text(count.formatted()).font(.system(size: 23, weight: .semibold, design: .rounded))
                                        .foregroundStyle(accent).monospacedDigit()
                                }.frame(height: 30).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Divider()
                            ForEach(visible.prefix(max(1, Int(area.size.height - 47) / 49))) { row in
                                Button { model.go(.updates, id: row.id, section: section) } label: {
                                    HStack(spacing: 8) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(verbatim: row.topic).fontWeight(.medium).lineLimit(1).help(row.topic)
                                            Text(row.detail).font(.callout).foregroundStyle(.mutedInk).lineLimit(1)
                                        }.frame(maxWidth: .infinity, alignment: .leading)
                                        if area.size.width >= 440 {
                                            InfoTag("Version \(row.version)", color: accent, dense: true)
                                                .frame(width: 96, alignment: .trailing)
                                        }
                                        Text(row.count.formatted()).monospacedDigit().fontWeight(.semibold)
                                            .foregroundStyle(accent).frame(width: 38, alignment: .trailing)
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                                    }.frame(height: 41).contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityLabel("\(row.topic), version \(row.version)")
                                    .accessibilityValue("\(row.count) \(caption), \(row.detail)")
                            }
                        }
                    }.frame(minHeight: 183, idealHeight: 201, maxHeight: .infinity)
                }
            }
        }
    }

    private struct Topic: Identifiable {
        let id: UUID
        let topic: String
        let count: Int
        let detail: String
        let version: Int
    }

    private func topic(_ board: DecisionUpdateBoard) -> Topic? {
        guard let version = board.current else { return nil }
        let rows = replies ? board.waiting : board.pending
        guard !rows.isEmpty else { return nil }
        let detail: String
        if replies {
            detail = "Told about v\(version.number)"
        } else {
            let older = rows.lazy.filter { $0.need == .correction }.count
            if older == 0 { detail = "First conversation" }
            else if older == rows.count { detail = "Heard an earlier version" }
            else { detail = older == 1 ? "1 needs a correction" : "\(older) need a correction" }
        }
        return Topic(id: board.id, topic: board.topic, count: rows.count, detail: detail, version: version.number)
    }
}
