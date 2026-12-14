import SwiftUI
import DaymarkCore

struct CitationCard: View {
    let mark: ResearchCitations.Mark
    let scan: ResearchCitations
    let draft: ResearchDraft
    let read: (Note) -> Void
    let replace: (Int?) -> Void

    var body: some View {
        let note = draft.source(for: mark)
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                InfoTag(mark.label, color: note == nil ? .amber : .tide, dense: true)
                if let note {
                    Button { read(note) } label: {
                        Text(note.title).fontWeight(.semibold).foregroundStyle(.brand).lineLimit(1)
                    }.buttonStyle(.plain).help("Read " + note.title)
                    if draft.changed.contains(note.id) {
                        InfoTag("Source edited", color: .amber, dense: true)
                    }
                } else {
                    Text(mark.unresolved ? "Choose a source" : "Source unavailable")
                        .fontWeight(.semibold).foregroundStyle(.amber)
                }
                Spacer(minLength: 0)
                Text("Line \(mark.line)").foregroundStyle(.mutedInk).font(.caption)
            }
            let context = scan.surrounding(mark, radius: 59)
            let tint: Color = note == nil ? .amber : .brand
            (Text(context.before) + Text(mark.label).bold().foregroundColor(tint) + Text(context.after))
                .font(.system(size: 13)).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            HStack(spacing: 7) {
                if let note {
                    Button("Read source", systemImage: "book") { read(note) }.buttonStyle(.plain).foregroundStyle(.brand)
                }
                Spacer()
                Menu(note == nil ? "Assign source" : "Change source") {
                    ForEach(Array(draft.question.sourceIDs.enumerated()), id: \.element) { index, id in
                        if let candidate = draft.notes[id] {
                            Button("[\(index + 1)] " + candidate.title) { replace(index + 1) }
                                .disabled(note?.id == candidate.id)
                        }
                    }
                }.fixedSize().help("Replaces this number only. A previous page number will be cleared.")
                Button("Remove") { replace(nil) }.help("Remove this marker and keep the surrounding text")
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 13)
    }
}

struct ResearchEvidence: View {
    @Environment(\.dismiss) private var dismiss
    let note: Note
    let highlights: [ResearchHighlight]
    @State private var query = ""
    @State private var passages = false

    private var matching: [String] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        return note.body.components(separatedBy: .newlines).filter { $0.localizedStandardContains(term) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                InfoTag(note.origin, symbol: "books.vertical", color: .tide)
                if let host = LibraryDocuments.website(note.sourceURL)?.host {
                    InfoTag(host, symbol: "globe", color: .mutedInk)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(note.title).font(.system(size: 18, weight: .semibold)).lineLimit(2).help(note.title)
            HStack {
                TextField("Find in this source", text: $query).disabled(passages)
                if !highlights.isEmpty {
                    Toggle("Highlights", isOn: $passages).toggleStyle(.button)
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 11) {
                    if passages {
                        ForEach(highlights) { mark in
                            VStack(alignment: .leading, spacing: 6) {
                                if let page = mark.page { InfoTag("Page \(page)", color: .tide, dense: true) }
                                if !note.body.contains(mark.quote) {
                                    InfoTag("Earlier version", symbol: "clock", color: .amber)
                                }
                                Text(mark.quote).textSelection(.enabled)
                            }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
                        }
                    } else if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(note.body).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    } else {
                        let matches = matching
                        Text(matches.count == 1 ? "1 matching line" : "\(matches.count) matching lines")
                            .foregroundStyle(.mutedInk)
                        ForEach(Array(matches.prefix(100).enumerated()), id: \.offset) { _, line in
                            Text(line).lineSpacing(3).textSelection(.enabled)
                            Divider()
                        }
                        if matches.count > 100 { Text("Showing the first 100. Narrow your search to see more.").font(.callout) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 4)
            }.id(passages ? "highlights" : "lines:" + query)
        }.padding(19).frame(width: 517, height: 454).foregroundStyle(.ink).tint(.brand)
    }
}
