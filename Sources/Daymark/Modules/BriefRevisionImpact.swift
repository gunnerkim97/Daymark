import DaymarkCore
import SwiftUI

struct BriefRevisionImpact: View {
    let current: BriefReading
    let proposal: BriefReview
    @State private var open = false

    private struct Impact: Identifiable {
        let id: UUID
        let text: String
        let name: String
        let newPosition: String?
        let checked: Bool
    }

    private var changes: [Impact] {
        let byID = Dictionary(proposal.requirements.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return current.rows.compactMap { row in
            guard row.requirement.passage != nil else { return nil }
            let next = byID[row.id]?.passage
            guard next == nil || row.requirement.check != nil || next?.line != row.passage?.line else { return nil }
            return Impact(id: row.id, text: row.requirement.text, name: row.requirement.deliverable,
                          newPosition: next?.location, checked: row.requirement.check != nil)
        }
    }

    var body: some View {
        let rows = changes
        if !rows.isEmpty {
            DisclosureGroup(isExpanded: $open) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(rows) { row in
                        Divider()
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(verbatim: row.text).fixedSize(horizontal: false, vertical: true)
                                if !row.name.isEmpty { InfoTag(row.name, color: .writingInk, dense: true) }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .trailing, spacing: 4) {
                                InfoTag(row.newPosition == nil ? "Relink" : row.checked ? "Recheck" : "Moved",
                                        color: row.newPosition == nil ? .amber : .brand)
                                if let position = row.newPosition {
                                    Text(position).font(.caption).monospacedDigit().foregroundStyle(.mutedInk)
                                }
                            }.frame(width: 112, alignment: .trailing)
                        }
                    }
                }.padding(.top, 6)
            } label: {
                HStack {
                    Text("Affected requirements").fontWeight(.medium)
                    Spacer()
                    Text(rows.count.formatted()).monospacedDigit()
                }
            }
        }
    }
}
