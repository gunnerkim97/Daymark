import SwiftUI
import DaymarkCore

struct PackComposer: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var draft: PackDraft
    @State private var choosing = false
    @State private var issue: String?
    @State private var preview: PackReceipt?
    @State private var discarding = false
    var onSave: ((PackReceipt) -> Void)?

    init(initial: PackDraft, onSave: ((PackReceipt) -> Void)? = nil) {
        _draft = State(initialValue: initial)
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Label("New reading pack", systemImage: ModuleID.packs.symbol)
                    .font(.system(size: 18, weight: .semibold))
                Spacer()
                InfoTag("Local draft", symbol: "lock", color: .iris)
            }
            TextField("Private name for this edition", text: $draft.name)
                .textFieldStyle(.roundedBorder)
            Text("Only the selected text and its labels go into the reader. This name and the source links stay in Daymark.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("Excerpts").font(.headline)
                InfoTag("\(draft.clips.count) of \(ReadingPack.maxEntries)", dense: true)
                Spacer()
                Button("Choose text", systemImage: "plus") { choosing = true }
                    .disabled(draft.clips.count >= ReadingPack.maxEntries)
                    .keyboardShortcut("o")
            }
            if draft.clips.isEmpty {
                EmptyPanel("Start with a passage", symbol: "text.quote",
                           message: "Choose a few lines from a note, a reply, a task title or a saved figure.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity).panel()
            } else {
                ScrollView {
                    VStack(spacing: 9) {
                        ForEach(Array(draft.clips.enumerated()), id: \.element.id) { i, clip in
                            VStack(alignment: .leading, spacing: 7) {
                                HStack(spacing: 8) {
                                    InfoTag("E\(i + 1)", symbol: "text.quote", color: .iris, dense: true)
                                    Text(clip.localTitle).lineLimit(1).foregroundStyle(.mutedInk)
                                    Spacer()
                                    IconButton("Move up", "arrow.up") { move(clip.id, by: -1) }.disabled(i == 0)
                                    IconButton("Move down", "arrow.down") { move(clip.id, by: 1) }.disabled(i + 1 == draft.clips.count)
                                    IconButton("Remove excerpt", "xmark") {
                                        draft.clips.removeAll { $0.id == clip.id }
                                        issue = nil
                                    }
                                }
                                Text(verbatim: clip.text).lineLimit(4).lineSpacing(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }.panel(padding: 11)
                        }
                    }
                }
            }
            if let issue { Text(issue).foregroundStyle(.coral).font(.callout).lineLimit(2) }
            HStack {
                Button("Cancel") {
                    if draft.name.isEmpty && draft.clips.isEmpty { dismiss() }
                    else { discarding = true }
                }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Preview reader") { if let pack = validated() { preview = pack } }
                    .disabled(draft.clips.isEmpty)
                Button("Save pack") { save() }
                    .keyboardShortcut("s").buttonStyle(.borderedProminent)
                    .disabled(draft.clips.isEmpty)
            }
        }
        .padding(20).frame(width: 554, height: 498)
        .foregroundStyle(.ink).background(.canvas).tint(.brand)
        .interactiveDismissDisabled()
        .sheet(item: $preview) { PackReaderPreview(receipt: $0, canExport: false) }
        .sheet(isPresented: $choosing) {
            PackSourcePicker { clip in
                if draft.clips.contains(where: { $0.text == clip.text }) {
                    issue = "This excerpt already has a label."
                } else {
                    draft.clips.append(clip)
                    issue = nil
                }
            }
        }
        .confirmationDialog("Discard this reading pack draft?", isPresented: $discarding, titleVisibility: .visible) {
            Button("Discard draft", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        }
    }

    private func move(_ id: UUID, by amount: Int) {
        if let i = draft.clips.firstIndex(where: { $0.id == id }), draft.clips.indices.contains(i + amount) {
            draft.clips.swapAt(i, i + amount)
        }
    }

    private func validated() -> PackReceipt? {
        do {
            let result = try PackReceipt(title: draft.name, clips: draft.clips)
            issue = nil
            return result
        } catch { issue = error.localizedDescription; return nil }
    }

    private func save() {
        guard model.enabled(.packs), let value = validated() else { return }
        guard model.save(value) else { return }
        dismiss()
        if let onSave { onSave(value) }
        else { model.go(.packs, id: value.id) }
    }
}

struct PackSourcePicker: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var origin: PackSource.Origin?
    @State private var group = ModuleID.library
    @State private var filter = ""
    @State private var limit = 40
    @State private var range = NSRange(location: 0, length: 0)
    @State private var issue: String?
    @State private var selectedSource: PackSource?
    let add: (PackClip) -> Void

    private var sources: [PackSource] {
        guard model.enabled(group) else { return [] }
        switch group {
        case .library: return model.items(Note.self).map { PackSource(note: $0) }
        case .tasks: return model.tasks.map(PackSource.init(task:))
        case .agents: return model.items(AgentRun.self).filter { !$0.output.isEmpty }.map(PackSource.init(reply:))
        case .tables: return model.items(TableWorkbook.self).flatMap { book in
            book.findings.compactMap { PackSource(table: book, findingID: $0.id) }
        }
        default: return []
        }
    }
    private var groups: [ModuleID] { [.library, .tasks, .tables, .agents].filter(model.enabled) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                if selectedSource != nil {
                    IconButton("All sources", "chevron.left") { selectedSource = nil; issue = nil }
                }
                Text(selectedSource?.title ?? "Choose a source")
                    .font(.title3.weight(.semibold)).lineLimit(1)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let source = selectedSource {
                excerpt(source)
            } else if groups.isEmpty {
                EmptyPanel("Enable a source", symbol: "books.vertical",
                           message: "Enable Library, Tasks, Table Lab or Agents in Settings.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Picker("Source", selection: $group) {
                    ForEach(groups) { m in Text(m.title).tag(m) }
                }.pickerStyle(.segmented).labelsHidden()
                TextField("Search titles", text: $filter).textFieldStyle(.roundedBorder)
                list
            }
            if let issue { Text(issue).foregroundStyle(.coral).font(.callout) }
        }.padding(20).frame(width: 523, height: 458)
            .foregroundStyle(.ink).background(.canvas).tint(.brand)
            .onAppear { if !groups.contains(group), let first = groups.first { group = first } }
            .onChange(of: group) { filter = ""; limit = 40 }
            .onChange(of: filter) { limit = 40 }
    }

    @ViewBuilder private var list: some View {
        let choices = sources.filter {
            filter.isEmpty || $0.title.localizedStandardContains(filter)
                || (group == .tables && $0.body.localizedStandardContains(filter))
        }
        if choices.isEmpty {
            EmptyPanel("No sources found", symbol: group.symbol,
                       message: filter.isEmpty ? "Try another source or add material in \(group.title)." : "Try a different search.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 7) {
                    ForEach(choices.prefix(limit)) { source in
                        Button {
                            range = NSRange(location: 0, length: 0)
                            selectedSource = source
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(source.title).fontWeight(.semibold).lineLimit(1)
                                    if source.body != source.title {
                                        Text(verbatim: String(source.body.prefix(135))).font(.callout)
                                            .foregroundStyle(.mutedInk).lineLimit(1)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.mutedInk)
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                .panel(padding: 12)
                        }.buttonStyle(.plain).disabled(source.body.isEmpty)
                    }
                    if choices.count > limit { Button("Load more") { limit += 40 } }
                }
            }
        }
    }

    private func excerpt(_ source: PackSource) -> some View {
        let passage = Range(range, in: source.body).map { String(source.body[$0]) } ?? ""
        return VStack(alignment: .leading, spacing: 12) {
            Text("Highlight the exact wording to include. Check names, links and sensitive details.")
                .font(.callout).foregroundStyle(.mutedInk)
            ResearchText(text: source.body, highlights: [], selected: $range)
                .id(source.id).panel(padding: 8)
            HStack {
                if source.body.utf8.count <= ReadingPack.maxPassageBytes {
                    Button("Select all") { range = NSRange(location: 0, length: source.body.utf16.count) }
                }
                Spacer()
                Text("\(passage.utf8.count) / 12,000 bytes").monospacedDigit().foregroundStyle(.mutedInk)
                Button("Add selection") {
                    do {
                        guard model.packSource(source.id) == source else {
                            throw DaymarkError("The source changed. Reopen it to check the selection.")
                        }
                        add(try source.pick(passage))
                        dismiss()
                    } catch { issue = error.localizedDescription }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                    .disabled(passage.isEmpty || passage.utf8.count > ReadingPack.maxPassageBytes)
            }
        }
    }
}
