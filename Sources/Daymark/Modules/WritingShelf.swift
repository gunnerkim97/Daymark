import SwiftUI
import DaymarkCore

struct WritingShelf: View {
    @EnvironmentObject var model: Workspace
    @ObservedObject var room: WritingSession
    let draft: ManuscriptDraft
    let narrow: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                Text("Sources").font(.headline)
                Spacer()
                Button("Pin", systemImage: "plus") { room.present(.pin(nil)) }.controlSize(.small)
                    .help("Choose a Library passage or Research highlight")
                if narrow { IconButton("Return to editor", "xmark") { room.side = nil } }
            }.frame(minHeight: 28)
            if draft.sources.isEmpty {
                VStack(spacing: 11) {
                    Image(systemName: "text.quote").font(.system(size: 23)).foregroundStyle(.writingInk)
                    Text("Keep a passage close").font(.headline)
                    Text("Choose text in Library, then insert its citation or exact quote.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    Button("Choose passage…") { room.present(.pin(nil)) }
                }.multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let states = room.sourceStates(draft.sources)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(draft.sources) { source in
                                passage(source, state: states[source.id] ?? .missing).id(source.id)
                            }
                        }
                    }.onChange(of: room.sourceFocus, initial: true) {
                        if let source = room.sourceFocus { proxy.scrollTo(source, anchor: .top) }
                    }
                }
                Divider()
                Text(narrow ? "Insert at the last cursor position." : "Drag text to quote it. ⌘-click a marker to inspect its source.")
                    .font(.caption).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel(padding: 13)
    }

    private func passage(_ source: ManuscriptSource, state: WritingProof.State) -> some View {
        let valid = state == .verified
        let active = room.sourceFocus == source.id
        let pinned = source.passage
        let used = draft.sections.contains { $0.body.contains(source.key) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 3) {
                Text(verbatim: pinned.title).font(.system(size: 13, weight: .semibold)).lineLimit(2).help(pinned.title)
                Spacer(minLength: 0)
                Menu {
                    if used {
                        Button("Go to first use", systemImage: "text.magnifyingglass") { room.firstUse(of: source) }
                    }
                    if state != .missing {
                        Button("Open in Library", systemImage: "books.vertical") {
                            guard room.flush() else { return }
                            model.go(.library, id: pinned.noteID)
                        }
                    }
                    Button("Inspect or replace…", systemImage: "arrow.triangle.2.circlepath") { room.present(.pin(source)) }
                    Divider()
                    Button(used ? "Remove citations to unpin" : "Unpin passage…", systemImage: "pin.slash", role: .destructive) {
                        room.confirmation = WritingConfirmation(title: "Unpin this passage?",
                            message: "The original Library note stays intact.", button: "Unpin") { [weak room] in
                            room?.change(before: "Before unpinning") { draft in
                                guard !draft.sections.contains(where: { $0.body.contains(source.key) }) else {
                                    throw DaymarkError("Remove the citations before unpinning.")
                                }
                                draft.sources.removeAll { $0.id == source.id }
                            }
                        }
                    }.disabled(used)
                } label: {
                    Image(systemName: "ellipsis").frame(width: 22, height: 22)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("Passage actions").accessibilityLabel("Actions for " + pinned.title)
            }
            TagFlow(gap: 5) {
                InfoTag(pinned.position, symbol: "pin", color: .tide, dense: true)
                Text(verbatim: source.key).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.mutedInk)
                    .accessibilityLabel("Marker \(source.key)")
            }
            if valid {
                quote(pinned).draggable(source.quotation) {
                    Label("Linked quote", systemImage: "text.quote").padding(8).background(.paper, in: RoundedRectangle(cornerRadius: 8))
                }
                HStack(spacing: 9) {
                    Button("Cite") { room.insert(source, quotation: false) }
                        .help("Insert a reference after the selection without copying the passage")
                    Button("Quote", systemImage: "text.quote") { room.insert(source, quotation: true) }
                        .help("Insert a linked quotation and reference after the selection")
                }.controlSize(.small)
            } else {
                quote(pinned)
                InfoTag(state.rawValue, symbol: "exclamationmark.triangle", color: .coral, dense: true)
                Button("Repair…") { room.present(.pin(source)) }.controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
        .background(Color.wash.opacity(0.72), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(active ? Color.writingInk.opacity(0.55) : .clear))
    }

    private func quote(_ passage: RehearsalPassage) -> some View {
        Text(verbatim: passage.quote).font(.system(size: 13, design: .serif)).lineSpacing(2)
            .lineLimit(5).multilineTextAlignment(.leading).help(passage.quote)
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
}
