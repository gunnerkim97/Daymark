import SwiftUI
import DaymarkCore

struct DiaryPaper: View {
    @EnvironmentObject private var model: Workspace
    @ObservedObject var book: DiaryNotebook
    let timeline: DiaryTimeline
    let showSourceList: () -> Void
    let compare: () -> Void
    let delete: (DiaryEntry) -> Void
    let discard: () -> Void
    @State private var prompt = 0
    @FocusState private var writing: Bool
    @FocusState private var naming: Bool

    var body: some View {
        GeometryReader { area in
            let compact = area.size.height < 410
            let conflict = book.editing && book.conflicting(in: model)
            VStack(alignment: .leading, spacing: compact ? 9 : 15) {
                header(conflict: conflict)
                if conflict || book.error != nil {
                    notice(conflict: conflict)
                }
                Divider()
                VStack(alignment: .leading, spacing: compact ? 8 : 14) {
                    ZStack(alignment: .topLeading) {
                        TextField("Give the day a title", text: bind(\.title), axis: .vertical)
                            .lineLimit(1...(compact ? 2 : 3))
                            .textFieldStyle(.plain).accessibilityLabel("Entry title")
                            .focused($naming)
                            .foregroundStyle(naming || book.draft.entry.title.isEmpty ? Color.ink : Color.clear)
                        if !naming && !book.draft.entry.title.isEmpty {
                            Text(verbatim: book.draft.entry.title).lineLimit(compact ? 2 : 3)
                                .fixedSize(horizontal: false, vertical: true)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .font(.system(size: compact ? 21 : 25, weight: .semibold, design: .serif))
                    .help(book.draft.entry.title.isEmpty ? "Entry title" : book.draft.entry.title)
                    ZStack(alignment: .topLeading) {
                        if book.draft.entry.text.isEmpty {
                            Text("What do you want to remember?").font(.system(size: 16, design: .serif))
                                .foregroundStyle(.mutedInk).allowsHitTesting(false)
                        }
                        TextEditor(text: bind(\.text))
                            .font(.system(size: 16, design: .serif)).lineSpacing(5)
                            .scrollContentBackground(.hidden).padding(.horizontal, -5)
                            .focused($writing).accessibilityLabel("Diary text")
                    }
                }.id(book.generation)
                if !compact && book.error == nil && !conflict {
                    quickPrompt
                }
                HStack(spacing: 10) {
                    if book.draft.entry.links.isEmpty {
                        Label("Drafts stay on this Mac", systemImage: "internaldrive")
                            .font(.callout).foregroundStyle(.mutedInk)
                            .help("Drafts and saved entries live in this Mac’s database. Full backups include both.")
                    } else {
                        let count = book.draft.entry.links.count
                        Button(count == 1 ? "1 linked source" : "\(count) linked sources", systemImage: "link", action: showSourceList)
                            .buttonStyle(.plain).foregroundStyle(.brand)
                    }
                    Spacer(minLength: 0)
                    if conflict {
                        Button("Compare", action: compare).buttonStyle(.borderedProminent)
                    } else {
                        Button("Save entry") { book.save(in: model) }
                            .buttonStyle(.borderedProminent).keyboardShortcut("s", modifiers: .command)
                            .disabled(!book.editing || !book.draft.entry.hasWords)
                    }
                }.lineLimit(1)
            }.padding(.horizontal, compact ? 1 : 4).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .panel(padding: compact ? 15 : 20)
        }
    }

    private func bind(_ keyPath: WritableKeyPath<DiaryEntry, String>) -> Binding<String> {
        Binding(get: { book.draft.entry[keyPath: keyPath] },
                set: { book.revise(keyPath, text: $0, in: model) })
    }

    private func header(conflict: Bool) -> some View {
        let saved = book.saved(in: model)
        let dirty = book.editing
        let title = Calendar.current.isDate(book.day, inSameDayAs: model.now)
            ? "Today" : book.day.formatted(.dateTime.weekday(.wide))
        return HStack(spacing: 9) {
            Image(systemName: "bookmark.fill")
                .font(.system(size: 17)).foregroundStyle(Color.diaryInk).accessibilityHidden(true)
            Text(title).font(.system(size: 14, weight: .medium)).lineLimit(1)
            Spacer(minLength: 0)
            if conflict {
                InfoTag("Two versions", symbol: "arrow.triangle.branch", color: .amber)
            } else if dirty {
                InfoTag(book.needsCheckpoint ? "Unsaved" : "Draft on Mac", symbol: "pencil", color: .amber)
            } else if saved != nil {
                InfoTag("Saved", symbol: "checkmark", color: .good)
            } else {
                InfoTag("New page", symbol: "book", color: .diaryInk)
            }
            if dirty || saved != nil {
                Menu {
                    if dirty {
                        Button("Discard draft…", role: .destructive, action: discard)
                    } else if let saved {
                        Button("Delete entry…", role: .destructive) { delete(saved) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 16))
                }.menuStyle(.borderlessButton).menuIndicator(.hidden)
                    .fixedSize().help("Entry actions").accessibilityLabel("Entry actions")
            }
        }
    }

    private func notice(conflict: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(conflict ? "The saved version changed. Compare the two before saving." :
                    book.error ?? "Check your draft.")
                .font(.callout).foregroundStyle(.amber).lineLimit(3)
                .help(book.error ?? "The saved version changed.")
            if book.needsCheckpoint {
                Spacer()
                Button("Keep separate draft") { book.keepSeparate(in: model) }
            }
        }
    }

    private var quickPrompt: some View {
        let all = timeline.all
        let preferred = all.first { $0.kind == .completed } ?? all.first { $0.kind == .planned }
        let automatic = preferred.map { first in [first] + all.filter { $0.id != first.id } } ?? all
        let sources = book.selected.isEmpty ? Array(automatic.prefix(10)) : book.selected
        let list = DiarySuggestion.local(dayKey: book.key, sources: sources)
        let choice = list[prompt % list.count]
        let original = choice.references.compactMap { sources.indices.contains($0 - 1) ? sources[$0 - 1] : nil }
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label("A writing prompt", systemImage: "quote.opening")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.diaryInk)
                Spacer()
                if list.count > 1 {
                    Button("Next") { prompt = (prompt + 1) % list.count }
                        .buttonStyle(.plain).font(.callout).foregroundStyle(.mutedInk)
                }
                Button("Add to draft") {
                    do {
                        try book.append(choice.words, moments: original, in: model)
                        writing = true
                    } catch { model.report(error) }
                }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(.brand)
            }
            Text(verbatim: choice.words).lineSpacing(2).lineLimit(3).help(choice.words)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.diaryInk.opacity(0.065), in: RoundedRectangle(cornerRadius: 11))
    }
}
