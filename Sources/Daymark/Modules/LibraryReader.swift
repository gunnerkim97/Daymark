import SwiftUI
import DaymarkCore

struct LibraryReader: View {
    @EnvironmentObject private var model: Workspace
    let note: Note
    let index: LibraryIndex
    @Binding var map: Bool
    @Binding var draft: LibraryDraft?
    @Binding var pendingTask: Note?
    @Binding var deleting: Note?
    let select: (UUID) -> Void
    let searchTag: (String) -> Void
    let export: () -> Void
    @State private var expanded = false

    var body: some View {
        let related = index.related(to: note.id)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if map {
                    if !related.isEmpty {
                        LibraryMap(root: note, connections: related, open: select, read: { map = false })
                    }
                } else {
                    if !note.tags.isEmpty { tags }
                    if !note.body.isEmpty {
                        LibraryText(note: note, index: index, select: select)
                    }
                    if let url = LibraryDocuments.website(note.sourceURL) {
                        Link(destination: url) {
                            HStack(spacing: 8) {
                                Image(systemName: "globe")
                                Text(url.absoluteString).lineLimit(1).truncationMode(.middle)
                                Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .medium))
                            }.frame(minHeight: 24).foregroundStyle(.brand)
                        }.help(url.absoluteString)
                    } else if let source = note.sourceURL, !source.isEmpty {
                        Text(source).lineLimit(2).textSelection(.enabled).foregroundStyle(.mutedInk)
                    }
                    actions
                }
                Divider()
                links(related)
            }
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).panel(padding: 0)
        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        .id(map)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: note.sourceURL == nil ? "doc.text" : "globe")
                    .foregroundStyle(.tide)
                Text(note.origin).lineLimit(1)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.tide)
                Text("·").foregroundStyle(.mutedInk)
                Text(note.updatedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 12)).foregroundStyle(.mutedInk).lineLimit(1)
                Spacer(minLength: 0)
                IconButton("Edit note", "square.and.pencil") { draft = LibraryDraft(note) }
                Menu {
                    Button("Edit note…", systemImage: "square.and.pencil") { draft = LibraryDraft(note) }
                    Button("New linked note…", systemImage: "link.badge.plus") { draft = LibraryDraft(linking: note.id) }
                    Button("Export Markdown…", systemImage: "square.and.arrow.up", action: export)
                    Divider()
                    Button("Delete note…", systemImage: "trash", role: .destructive) { deleting = note }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 15))
                        .foregroundStyle(.mutedInk).frame(width: 28, height: 28)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Note actions").help("Note actions")
            }
            Text(note.title).font(.system(size: 22, weight: .semibold)).tracking(-0.35)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var tags: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(Array(note.tags.enumerated()), id: \.offset) { _, tag in
                    Button("#" + tag) { searchTag(tag) }
                        .font(.system(size: 12, weight: .medium)).buttonStyle(.plain)
                        .foregroundStyle(.tide).help("Show #\(tag)")
                }
            }.padding(.vertical, 2)
        }
    }

    @ViewBuilder private var actions: some View {
        if model.enabled(.agents) || model.enabled(.tasks) {
            HStack(spacing: 14) {
                if model.enabled(.tasks) {
                    if let id = note.taskID, let item = model.item(WorkItem.self, id: id) {
                        Button { model.editTask(item) } label: {
                            Label(item.title, systemImage: item.isDone ? "checkmark.circle.fill" : "checkmark.circle")
                                .lineLimit(1).foregroundStyle(item.isDone ? Color.good : .brand)
                        }.help("Open task · \(item.title)")
                    } else {
                        Button("Make a task", systemImage: "plus.circle") { pendingTask = note }
                    }
                }
                if model.enabled(.agents) {
                    Button("Ask an agent", systemImage: "bubble.left.and.bubble.right") {
                        model.go(.agents, id: note.id)
                    }.fixedSize().help("Start a run with this note as context")
                }
            }
            .font(.system(size: 13, weight: .medium))
            .buttonStyle(.plain).foregroundStyle(.brand).frame(minHeight: 28)
        }
    }

    private func links(_ connections: [LibraryConnection]) -> some View {
        let visible = expanded ? connections : Array(connections.prefix(6))
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("Connections").font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("New linked note", systemImage: "plus") { draft = LibraryDraft(linking: note.id) }
                    .font(.system(size: 12, weight: .medium)).buttonStyle(.plain).foregroundStyle(.brand)
                    .frame(minHeight: 28)
            }
            if connections.isEmpty {
                Text("Link to another note in the editor, or type [[its title]] in your text.")
                    .font(.system(size: 13)).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(visible) { connection in
                HStack(spacing: 6) {
                    Button { select(connection.id) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: connection.symbol).foregroundStyle(connection.tint)
                                .frame(width: 22, height: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(connection.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                Text(connection.isSuggestion ? "Suggested · \(connection.reason)" : connection.reason)
                                    .font(.system(size: 12)).foregroundStyle(.mutedInk).lineLimit(1)
                            }
                            Spacer()
                        }.frame(minHeight: 39).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Open \(connection.title)")
                    if connection.isSuggestion {
                        IconButton("Link \(connection.title)", "link.badge.plus") { addLink(connection.id) }
                    }
                }
            }
            if connections.count > 6 {
                Button(expanded ? "Show fewer" : "Show all \(connections.count) connections") { expanded.toggle() }
                    .buttonStyle(.plain).foregroundStyle(.brand).frame(height: 28)
            }
        }
    }

    private func addLink(_ id: UUID) {
        var changed = note
        changed.links.append(id)
        if model.write({ try LibraryDocuments.save(changed, replacing: note, in: $0) }) {
            model.toast("Note linked") { [weak model] in
                model?.write { db in
                    guard var current = try db.get(Note.self, id: changed.id) else { return }
                    current.links.removeAll { $0 == id }
                    try db.save(current)
                }
            }
        }
    }
}

private struct LibraryText: View {
    let note: Note
    let index: LibraryIndex
    let select: (UUID) -> Void
    private static let references = try! NSRegularExpression(pattern: #"\[\[([^\[\]\r\n]{1,512})\]\]"#)

    var body: some View {
        Text(rendered)
            .textSelection(.enabled).font(.system(size: 14)).lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.openURL, OpenURLAction { url in
                if url.scheme == "daymark-note", let host = url.host, let id = UUID(uuidString: host),
                   id != note.id, index.note(id) != nil {
                    select(id)
                    return .handled
                }
                return LibraryDocuments.website(url.absoluteString) == nil ? .discarded : .systemAction
            })
    }

    private var rendered: AttributedString {
        let source = note.body
        // Keep long imports readable without parsing a full document on each resize.
        guard source.utf8.count < 64_000 else { return AttributedString(source) }
        var text = source
        let matches = Self.references.matches(in: source, range: NSRange(source.startIndex..., in: source))
        for match in matches.reversed() {
            guard let range = Range(match.range, in: text), let inner = Range(match.range(at: 1), in: text),
                  let id = index.resolve(title: String(text[inner])), id != note.id else { continue }
            let replacement = "[\(text[inner])](daymark-note://\(id.uuidString))"
            text.replaceSubrange(range, with: replacement)
        }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(source)
    }
}
