import SwiftUI
import DaymarkCore

struct WritingOutline: View {
    @ObservedObject var room: WritingSession
    let draft: ManuscriptDraft
    let narrow: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                Text("Outline").font(.headline)
                Spacer()
                IconButton("Add a section", "plus") { room.present(.section) }
                if narrow { IconButton("Return to editor", "xmark") { room.side = nil } }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(Array(draft.sections.enumerated()), id: \.element.id) { position, section in
                            row(section, at: position).id(section.id)
                        }
                    }
                }.onChange(of: room.sectionID, initial: true) {
                    if let id = room.sectionID { proxy.scrollTo(id) }
                }
            }
            Divider()
            Button { room.show(.read) } label: {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Text("\(draft.ready) of \(draft.sections.count) ready").font(.callout).monospacedDigit()
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.mutedInk)
                    }
                    let words = room.words(in: draft)
                    if let target = draft.target {
                        WritingProgress(completed: words, total: target, label: "Word target",
                                        value: "\(words) of \(target) words")
                        Text("\(words.formatted()) / \(target.formatted()) words")
                            .foregroundStyle(.mutedInk).font(.caption).monospacedDigit()
                    } else {
                        Text(room.wordLabel(draft)).foregroundStyle(.mutedInk).font(.caption).monospacedDigit()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Read the entire manuscript")
        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel(padding: 13)
    }

    private func row(_ section: ManuscriptSection, at position: Int) -> some View {
        let active = section.id == room.sectionID
        return Button {
            room.select(section.id)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(String(format: "%02d", position + 1))
                    .font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(active ? Color.writingInk : .mutedInk)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: section.title).font(.system(size: 13, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Color.writingInk : .ink)
                        .lineLimit(2).multilineTextAlignment(.leading)
                    Text(room.wordLabel(section)).font(.caption).foregroundStyle(.mutedInk)
                        .monospacedDigit()
                }
                Spacer(minLength: 1)
                if section.finished {
                    Image(systemName: "checkmark.circle.fill").font(.callout).foregroundStyle(.good).accessibilityLabel("Ready")
                }
            }.padding(.vertical, 10).padding(.horizontal, 9)
                .background(active ? Color.writingInk.opacity(0.105) : .clear, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(section.title)
            .accessibilityAddTraits(active ? .isSelected : [])
            .contextMenu {
                Button("Move up", systemImage: "arrow.up") { room.change { try $0.move(section.id, to: position - 1) } }
                    .disabled(position == 0)
                Button("Move down", systemImage: "arrow.down") { room.change { try $0.move(section.id, to: position + 1) } }
                    .disabled(position == draft.sections.count - 1)
                Divider()
                Button("Rename…", systemImage: "pencil") { room.select(section.id); room.present(.rename) }
                Button("Remove…", systemImage: "trash", role: .destructive) { room.remove(section) }
                    .disabled(draft.sections.count <= 1)
            }
    }
}

struct WritingPaper: View {
    @EnvironmentObject var model: Workspace
    @ObservedObject var room: WritingSession
    let draft: ManuscriptDraft
    let section: ManuscriptSection
    let narrow: Bool
    private var position: Int { (room.index ?? 0) + 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 3) {
                IconButton("Previous section", "chevron.left") { room.step(-1) }
                    .disabled(position == 1).keyboardShortcut("[", modifiers: [.command, .option])
                Text("Section \(position) of \(draft.sections.count)")
                    .font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(.mutedInk)
                IconButton("Next section", "chevron.right") { room.step(1) }
                    .disabled(position == draft.sections.count).keyboardShortcut("]", modifiers: [.command, .option])
                Spacer(minLength: 2)
                IconButton("Move section up", "arrow.up") { room.move(-1) }
                    .disabled(position == 1).keyboardShortcut(.upArrow, modifiers: [.command, .option])
                IconButton("Move section down", "arrow.down") { room.move(1) }
                    .disabled(position == draft.sections.count).keyboardShortcut(.downArrow, modifiers: [.command, .option])
                IconButton("Add section", "plus.rectangle.on.rectangle") { room.present(.section) }
                    .keyboardShortcut("n", modifiers: [.command, .option])
                Menu {
                    Button("Rename section…", systemImage: "pencil") { room.present(.rename) }
                    if model.enabled(.library) {
                        Button("Pin a passage…", systemImage: "pin") { room.present(.pin(nil)) }
                    }
                    Button("Save version…", systemImage: "clock.arrow.circlepath") { room.present(.version) }
                    Divider()
                    Button("Remove section…", systemImage: "trash", role: .destructive) { room.remove(section) }
                        .disabled(draft.sections.count <= 1)
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 28, height: 28)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Section actions")
                    .accessibilityLabel("Section actions")
            }
            Divider()
            Button { room.present(.rename) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: section.title).font(.system(size: 24, weight: .semibold, design: .serif))
                        .multilineTextAlignment(.leading).lineLimit(2)
                    Image(systemName: "pencil").foregroundStyle(.mutedInk).font(.system(size: 12))
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Rename “\(section.title)”").padding(.top, 3)
            ZStack(alignment: .topLeading) {
                WritingEditor(session: room, section: section, selection: room.selection).id(section.id)
                if section.body.isEmpty {
                    Text("Write the first line…").font(.system(size: 17, design: .serif)).foregroundStyle(.mutedInk)
                        .padding(.leading, 5).padding(.top, 6).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            Divider()
            HStack(spacing: 10) {
                Text(room.wordLabel(section)).font(.callout).monospacedDigit()
                    .foregroundStyle(.mutedInk).help("Words in this section, excluding citation and quotation markers")
                if model.enabled(.library) {
                    IconButton("Inspect the citation at the cursor", "text.magnifyingglass") {
                        guard let editor = room.editor else { return }
                        room.reveal(editor.marker(at: editor.selectedRange().location))
                    }.keyboardShortcut("g", modifiers: [.option, .command])
                }
                Spacer(minLength: 0)
                if room.failure != nil {
                    InfoTag("Unsaved", symbol: "exclamationmark.triangle", color: .coral, dense: true)
                } else {
                    Button { room.present(.version) } label: {
                        Label(room.pending == nil ? "Saved" : "Saving", systemImage: room.pending == nil ? "checkmark" : "clock")
                            .foregroundStyle(.mutedInk).font(.caption)
                    }.buttonStyle(.plain).keyboardShortcut("s", modifiers: [.option, .command])
                        .help("Autosaves on this Mac. Click to save a named version.")
                        .accessibilityLabel("Save named version")
                        .accessibilityValue(room.pending == nil ? "Autosaved" : "Saving")
                }
                Button {
                    room.change { draft in
                        try draft.change(section.id) { $0.finished.toggle() }
                    }
                } label: {
                    InfoTag(section.finished ? "Ready" : "Mark ready",
                            symbol: section.finished ? "checkmark.circle.fill" : "circle",
                            color: section.finished ? .good : .writingInk)
                }.buttonStyle(.plain).help(section.finished ? "Return section to draft" : "Mark this section ready")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).panel(padding: narrow ? 15 : 18)
    }
}
