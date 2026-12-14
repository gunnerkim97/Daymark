import SwiftUI
import DaymarkCore

struct BriefSourcePicker: View {
    @EnvironmentObject private var model: Workspace
    @Binding var manuscript: UUID?
    @Binding var source: BriefSource?

    var body: some View {
        let policy = model.briefPolicy
        if policy.canLink {
            let books = model.items(Manuscript.self)
            let key = BriefInputs.Key(records: nil, books: model.stamp(Manuscript.self), policy: policy)
            WidgetProjection(key: key, compute: {
                books.compactMap { book -> Choice? in
                    let sections = book.draft.sections.filter { policy.permits(book, section: $0) }
                    return sections.isEmpty ? nil : Choice(book: book, sections: sections)
                }
            }) { choices in
                chooser(choices)
            }
        } else {
            BriefNotice("Writing room is off. Use a local draft or turn it on in Settings.", color: .amber)
        }
    }

    private struct Choice: Identifiable, Sendable {
        let book: Manuscript
        let sections: [ManuscriptSection]
        var id: UUID { book.id }
    }

    @ViewBuilder private func chooser(_ choices: [Choice]) -> some View {
        if choices.isEmpty {
            BriefNotice("No saved sections are available. Use a local draft or save a section in Writing room.")
        } else {
            let selected = choices.first { $0.id == manuscript }
            let section = selected?.sections.first { $0.id == source?.section && selected?.book.revision == source?.revision }
            Picker("Manuscript", selection: Binding(get: { selected?.id }, set: { manuscript = $0; source = nil })) {
                Text("Choose manuscript").tag(UUID?.none)
                ForEach(choices) { choice in
                    Text(verbatim: choice.book.draft.title + "   " + choice.id.uuidString.prefix(6))
                        .tag(Optional(choice.id))
                }
            }
            if let selected {
                Picker("Section", selection: Binding(get: { section?.id }, set: { id in
                    source = id.map { BriefSource(selected.book, section: $0) }
                })) {
                    Text("Choose section").tag(UUID?.none)
                    ForEach(Array(selected.sections.enumerated()), id: \.element.id) { position, item in
                        Text(verbatim: "\(position + 1).  " + item.title).tag(Optional(item.id))
                    }
                }
                if let section { BriefSourcePreview(book: selected.book, section: section) }
                else if source != nil { BriefNotice("This version is unavailable. Choose a current section.", color: .amber) }
            }
            BriefNotice("The link follows this saved revision only. The brief stores positions and fingerprints. If the source changes or becomes unavailable, its wording disappears here.",
                        symbol: "link")
        }
    }
}

struct BriefSourcePreview: View {
    let book: Manuscript
    let section: ManuscriptSection

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            TagFlow {
                InfoTag(book.draft.title, symbol: "text.book.closed", color: .writingInk)
                InfoTag(section.title, color: .mutedInk)
                InfoTag("Revision " + book.revision.uuidString.prefix(8), color: .mutedInk)
            }
            if section.body.isEmpty {
                BriefNotice("The saved section is empty.")
            } else {
                Text(verbatim: section.body).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
    }
}
