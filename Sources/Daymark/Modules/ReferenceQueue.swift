import SwiftUI
import DaymarkCore

struct ReferenceQueue: View {
    let audit: ReferenceAudit
    let source: UUID?
    @Binding var section: ReferenceDesk.ReviewSection
    @Binding var query: String
    let open: (UUID) -> Void
    let select: (ReferenceAudit.Entry) -> Void

    var body: some View {
        let all = audit.filtered(source: source, query: query)
        let rows = all.filter { section.includes($0.state) }
        VStack(alignment: .leading, spacing: 11) {
            if let source, let note = audit.note(source) {
                Button { open(source) } label: {
                    Label(note.title, systemImage: "doc.text").fontWeight(.medium).lineLimit(1).foregroundStyle(.brand)
                }.buttonStyle(.link).help("Open \(note.title)")
            }
            Picker("Link status", selection: $section) {
                ForEach(ReferenceDesk.ReviewSection.allCases, id: \.self) { group in
                    let count = all.lazy.filter { group.includes($0.state) }.count
                    Text("\(group.rawValue)  \(count)").tag(group)
                }
            }.pickerStyle(.segmented).labelsHidden().frame(width: 526)
            ReferenceSearch(text: $query, label: source == nil ? "Find a written link or source note" : "Find a written link")
            if rows.isEmpty {
                empty.frame(maxHeight: .infinity).panel(padding: 12)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(rows) { entry in
                            if let item = audit.note(entry.id.noteID) { row(entry, in: item) }
                        }
                    }
                }.id(section)
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if !query.isEmpty {
            EmptyPanel("No matching links", symbol: "magnifyingglass",
                       message: "Try another spelling, clear the search or switch sections.")
        } else if section == .pending {
            EmptyPanel("No links need review", symbol: "checkmark.circle",
                       message: "Write [[Title]] in a note to connect it to another note with that title.")
        } else if section == .chosen {
            EmptyPanel("No saved choices", symbol: "pin",
                       message: "Choose a destination to keep the link when its title changes.")
        } else {
            EmptyPanel("No automatic links", symbol: "text.magnifyingglass",
                       message: "A written link connects by title when exactly one other note matches and the source has a different title.")
        }
    }

    private func row(_ entry: ReferenceAudit.Entry, in item: Note) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Text("[[\(entry.text)]]").font(.system(size: 14, weight: .semibold))
                        .lineLimit(1).truncationMode(.middle).help(entry.text)
                    ReferenceStatus(state: entry.state)
                    if entry.occurrences > 1 {
                        InfoTag("\(entry.occurrences) uses", color: .mutedInk, dense: true)
                    }
                }
                HStack(spacing: 7) {
                    Button { open(item.id) } label: {
                        Label(item.title, systemImage: "doc.text").lineLimit(1).foregroundStyle(.brand)
                    }.buttonStyle(.link).help("Open source note \(item.title)")
                    if audit.sharesTitle(item) {
                        Text(String(item.id.uuidString.prefix(8))).monospaced().foregroundStyle(.mutedInk)
                            .fixedSize().help(item.id.uuidString)
                    }
                    Text("Line \(entry.line)").foregroundStyle(.mutedInk).monospacedDigit().fixedSize()
                }.font(.system(size: 12))
                if let destination = entry.destination.flatMap(audit.note) {
                    Label(destination.title, systemImage: "arrow.turn.down.right")
                        .foregroundStyle(.mutedInk).lineLimit(1).help(destination.title)
                } else if entry.choice != nil {
                    Text("The chosen note is unavailable.").font(.callout).foregroundStyle(.coral)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button(entry.state.needsReview ? "Choose…" : "Change…") { select(entry) }
                .accessibilityLabel("Choose a destination for \(entry.text) in \(item.title)")
        }.panel(padding: 12)
    }
}

struct ReferenceStatus: View {
    let state: ReferenceAudit.State
    var body: some View {
        switch state {
        case .ambiguous: InfoTag(state.label, symbol: "square.stack", color: .amber, dense: true)
        case .missing: InfoTag(state.label, symbol: "questionmark.circle", color: .coral, dense: true)
        case .chosen: InfoTag(state.label, symbol: "pin", color: .good, dense: true)
        case .automatic: InfoTag(state.label, symbol: "textformat", color: .tide, dense: true)
        }
    }
}

struct ReferenceSearch: View {
    @Binding var text: String
    let label: String
    @FocusState private var searching: Bool
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.mutedInk)
            TextField(label, text: $text).textFieldStyle(.plain).focused($searching)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.mutedInk)
                }.buttonStyle(.plain).accessibilityLabel("Clear search").help("Clear search")
            }
        }.padding(.horizontal, 10).frame(height: 30)
            .background(.paper, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(searching ? Color.brand : .line, lineWidth: searching ? 2 : 1).allowsHitTesting(false))
    }
}
