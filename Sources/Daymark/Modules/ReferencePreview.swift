import SwiftUI
import DaymarkCore

struct ReferencePreview: View {
    let review: ReferenceChange
    let back: () -> Void
    let save: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ReferenceSource(entry: review.entry, source: review.source)
            destination("Before", note: review.previous, state: review.entry.state, missing: review.entry.choice)
            destination("After", note: review.next, state: review.state, missing: nil)
            Text(effect)
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button("Back to choices") { back() }
                Button("Save change") { save() }
                    .buttonStyle(.borderedProminent).keyboardShortcut("s", modifiers: .command)
            }
        }
    }

    private var effect: String {
        let scope = switch review.entry.occurrences {
        case 1: "This link"
        case 2: "Both uses in this note"
        default: "All \(review.entry.occurrences) uses in this note"
        }
        let behavior = review.choice == nil ? "use title matching again" : "follow the chosen note even if you rename it"
        return "\(scope) will \(behavior). The text and manually added links stay the same."
    }

    private func destination(_ title: String, note: Note?, state: ReferenceAudit.State, missing: UUID?) -> some View {
        HStack(alignment: .top, spacing: 13) {
            Text(title).fontWeight(.medium).foregroundStyle(.mutedInk).frame(width: 49, alignment: .leading)
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    if let note {
                        Text(note.title).lineLimit(1).truncationMode(.middle).fontWeight(.semibold).help(note.title)
                    } else {
                        Text("No destination").fontWeight(.semibold)
                    }
                    ReferenceStatus(state: state)
                }
                if let note {
                    let excerpt = LibraryIndex.snippet(note.body, length: 120)
                    if !excerpt.isEmpty {
                        Text(excerpt).font(.callout).foregroundStyle(.mutedInk).lineLimit(1).help(excerpt)
                    }
                    ReferenceOrigin(note: note)
                } else if let missing {
                    Text("Chosen note \(missing.uuidString.prefix(8)) is unavailable.").help(missing.uuidString)
                } else {
                    Text(state == .ambiguous ? "More than one note has this title." : "No other note has this title.")
                        .font(.callout).foregroundStyle(.mutedInk)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.panel(padding: 12)
    }
}
