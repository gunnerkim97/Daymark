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
    @State private var rehearsal: RehearsalDraft?
    @State private var reviewingLinks = false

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
                    if let decision = note.decision {
                        Button { model.openDecisions(note.id) } label: {
                            HStack(spacing: 10) {
                                DecisionStatus(note: note, index: model.decisions)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(decision.topic).font(.headline).lineLimit(2)
                                    Text("Review history and sources").font(.callout).foregroundStyle(.brand)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right").foregroundStyle(.mutedInk)
                            }.padding(12).background(.canvas, in: RoundedRectangle(cornerRadius: 10))
                        }.buttonStyle(.plain)
                    } else if !note.tags.isEmpty { tags }
                    ListeningSourceLink(note: note)
                    if let meeting = note.displayMeeting {
                        MeetingReader(note: note, meeting: meeting, index: index, select: select)
                    } else if let digest = note.displayDigest {
                        LibraryDigest(digest: digest)
                    } else if !note.body.isEmpty {
                        ReadingView(text: note.body, resolve: { title in
                            index.resolve(title: title, from: note.id)
                        }, select: select)
                    }
                    if let url = LibraryDocuments.website(note.sourceURL) {
                        Link(destination: url) {
                            HStack(spacing: 8) {
                                Image(systemName: "globe")
                                Text(url.host ?? url.absoluteString).lineLimit(1).truncationMode(.middle)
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
        .sheet(item: $rehearsal) { RehearsalEditor($0) }
        .sheet(isPresented: $reviewingLinks) { ReferenceDesk(source: note.id, open: select) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                InfoTag(note.origin, symbol: note.sourceURL == nil ? "doc.text" : "globe", color: .tide)
                Text(note.updatedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 12)).foregroundStyle(.mutedInk).lineLimit(1)
                Spacer(minLength: 0)
                if note.decision == nil {
                    IconButton("Edit note", "square.and.pencil") { editNote() }
                } else {
                    IconButton("Decision history", "clock.arrow.circlepath") { model.openDecisions(note.id) }
                }
                Menu {
                    CopyRecordLink(.note, note.id)
                    OpenWorkspaceMap(.note, note.id)
                    PinToBoard(item: BoardItem(.library, note.id))
                    if note.decision == nil {
                        Button("Edit note…", systemImage: "square.and.pencil") { editNote() }
                    } else {
                        Button("Decision history", systemImage: "clock.arrow.circlepath") { model.openDecisions(note.id) }
                    }
                    Button("Use as decision evidence…", systemImage: "checkmark.seal") {
                        model.modal = .decision(DecisionDraft(evidence: [note]))
                    }
                    Button("New linked note…", systemImage: "link.badge.plus") { draft = LibraryDraft(linking: note.id) }
                    Button("Review written links…", systemImage: "link") { reviewingLinks = true }
                    if model.enabled(.rehearsal), !note.body.isEmpty {
                        Button("Make study card…", systemImage: ModuleID.rehearsal.symbol) {
                            rehearsal = RehearsalDraft(initialNote: note)
                        }
                    }
                    Button("Find passages in this note…", systemImage: "text.quote") {
                        model.modal = .recall("", note: note.id)
                    }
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
        TagFlow {
            ForEach(Array(note.tags.enumerated()), id: \.offset) { _, tag in
                Button { searchTag(tag) } label: {
                    InfoTag(tag, symbol: "tag", color: .iris)
                }
                .buttonStyle(.plain).help("Show notes tagged #\(tag)")
            }
        }
    }

    private func editNote() {
        if note.displayMeeting != nil { model.modal = .meeting(MeetingDraft(note: note)) }
        else { draft = LibraryDraft(note) }
    }

    @ViewBuilder private var actions: some View {
        if model.enabled(.agents) || model.enabled(.tasks) {
            HStack(spacing: 14) {
                if model.enabled(.tasks) {
                    if let id = note.taskID, let item = model.item(WorkItem.self, id: id) {
                        Button { model.editTask(item) } label: {
                            Label(item.title, systemImage: item.isDone ? "checkmark.circle.fill" : "checkmark.circle")
                                .lineLimit(1).foregroundStyle(item.isDone ? Color.good : .brand)
                        }.help("Open task “\(item.title)”")
                    } else if note.displayMeeting == nil {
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
            let unresolved = index.unresolvedCount(for: note.id)
            if unresolved > 0 {
                Button { reviewingLinks = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "link").foregroundStyle(.amber)
                        Text(unresolved == 1 ? "1 unresolved title" : "\(unresolved) unresolved titles")
                            .fontWeight(.medium).lineLimit(1)
                        Spacer(minLength: 2)
                        Text("Review").foregroundStyle(.brand)
                        Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.brand)
                    }.padding(10).background(.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help("Review the destinations of written links in this note")
            } else if connections.isEmpty {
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
                                HStack(spacing: 6) {
                                    if connection.isSuggestion {
                                        InfoTag("Suggested", color: .iris, dense: true).fixedSize()
                                    }
                                    Text(connection.reason).font(.system(size: 12)).foregroundStyle(.mutedInk).lineLimit(1)
                                }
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
