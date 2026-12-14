import SwiftUI
import DaymarkCore

struct ReferencePicker: View {
    let audit: ReferenceAudit
    let entry: ReferenceAudit.Entry
    let source: Note
    let open: (UUID) -> Void
    let choose: (UUID?) -> Void
    @State private var query = ""
    @State private var limit = 40

    var body: some View {
        let choices = audit.candidates(for: entry, query: query, limit: limit + 1)
        VStack(alignment: .leading, spacing: 10) {
            ReferenceSource(entry: entry, source: source)
            if let id = entry.choice {
                HStack {
                    Text(audit.note(id).map { "Chosen note  \($0.title)" } ?? "The chosen note is unavailable.")
                        .lineLimit(1).foregroundStyle(.mutedInk)
                    Spacer(minLength: 5)
                    Button("Use title matching…") { choose(nil) }
                        .help("Review what happens if you remove this choice")
                }
            }
            ReferenceSearch(text: $query, label: "Search destinations by title, tag or note ID")
            if choices.isEmpty {
                EmptyPanel("No other notes found", symbol: "doc.text.magnifyingglass",
                           message: query.isEmpty ? "Save the destination as a separate note in Library, then come back here." : "Try a shorter title or clear your search.")
                    .panel(padding: 12)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(choices.prefix(limit)) { item in
                            row(item)
                        }
                        if choices.count > limit {
                            Button("Show more notes") { limit += 40 }
                                .frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                    }
                }.id(query)
                    .onChange(of: query) { _, _ in limit = 40 }
            }
        }
    }

    private func row(_ item: Note) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(item.title).fontWeight(.semibold).lineLimit(1).help(item.title)
                    if entry.matchesTitle(of: item) {
                        InfoTag("Same title", color: .tide, dense: true)
                    }
                }
                let sample = LibraryIndex.snippet(item.body, length: 100)
                if !sample.isEmpty {
                    Text(sample).font(.callout).lineLimit(1).foregroundStyle(.mutedInk).help(sample)
                }
                ReferenceOrigin(note: item)
            }.frame(maxWidth: .infinity, alignment: .leading)
            IconButton("Open \(item.title) in Library", "arrow.up.forward.square") { open(item.id) }
            Button("Review…") { choose(item.id) }
                .accessibilityLabel("Review link to \(item.title), \(item.id.uuidString.prefix(8))")
        }.panel(padding: 11)
    }
}

struct ReferenceOrigin: View {
    let note: Note
    var body: some View {
        HStack(spacing: 8) {
            InfoTag(note.origin, symbol: "tray", color: .iris, dense: true)
            if let site = LibraryDocuments.website(note.sourceURL), let host = site.host {
                InfoTag(host, symbol: "globe", color: .tide, dense: true).help(site.absoluteString)
            } else if let tag = note.tags.first {
                InfoTag(tag, symbol: "tag", color: .tide, dense: true)
            }
            Text(note.updatedAt.formatted(date: .abbreviated, time: .omitted))
                .font(.caption).foregroundStyle(.mutedInk).fixedSize()
            Text(String(note.id.uuidString.prefix(8))).font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.mutedInk).help(note.id.uuidString).fixedSize()
        }
    }
}

struct ReferenceSource: View {
    let entry: ReferenceAudit.Entry
    let source: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Label(source.title, systemImage: "doc.text").lineLimit(1).fontWeight(.semibold).help(source.title)
                Spacer(minLength: 0)
                InfoTag("Line \(entry.line)", color: .mutedInk, dense: true)
                if entry.occurrences > 1 { InfoTag("\(entry.occurrences) uses", color: .iris, dense: true) }
            }
            let context = ReferenceAudit.context(for: entry, in: source)
            (Text(context.before).foregroundStyle(.mutedInk)
             + Text("[[\(entry.text)]]").foregroundStyle(.brand).bold()
             + Text(context.after).foregroundStyle(.mutedInk))
                .lineLimit(2).truncationMode(.middle).help(context.before + "[[" + entry.text + "]]" + context.after)
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
    }
}
